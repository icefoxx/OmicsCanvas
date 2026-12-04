#!/usr/bin/env Rscript
# Composition enrichment dot matrix (cluster x condition, or any count table).
# Port of the project function composition.test() / fisher4table() / dotplot.local():
# each row x column cell is tested against the rest of the table, the effect
# (log2 odds ratio or Ro/e) is the dot colour and -log10 p the dot size.
# A sample-level mode tests per-sample proportions when biological replicates exist.
#
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/composition_test_dotplot/plot.R --input cells.csv --params params.json --output out_dir

suppressPackageStartupMessages({
  library(optparse)
  library(jsonlite)
  library(grid)
})

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

opt <- parse_args(OptionParser(option_list = list(
  make_option('--input', type = 'character'),
  make_option('--params', type = 'character'),
  make_option('--output', type = 'character')
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
OUT_FILES <- c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'error.json',
               'data_used.csv', 'sample_proportions.csv', 'run.log')
unlink(file.path(out, OUT_FILES), force = TRUE)

script_dir <- local({
  f <- sub('^--file=', '', grep('^--file=', commandArgs(FALSE), value = TRUE)[1])
  if (is.na(f)) getwd() else dirname(normalizePath(f))
})
repo_root <- normalizePath(file.path(script_dir, '..', '..'), mustWork = FALSE)

log_msg <- function(...) {
  line <- sprintf('[%s] %s\n', format(Sys.time(), '%F %T'), paste0(...))
  cat(line)
  cat(line, file = file.path(out, 'run.log'), append = TRUE)
}

fail <- function(message, detail = '', suggestion = 'Check the input columns and params.json.') {
  unlink(file.path(out, c('result.svg', 'result.pdf', 'result.png', 'figure.json')), force = TRUE)
  writeLines(toJSON(list(error = message, detail = as.character(detail), suggestion = suggestion),
                    auto_unbox = TRUE, pretty = TRUE), file.path(out, 'error.json'))
  log_msg('ERROR: ', message, ' ', detail)
  quit(save = 'no', status = 1)
}

# ---- parameters: always params[['key']], never params$key (partial matching) ----
params <- if (!is.null(opt$params) && file.exists(opt$params)) fromJSON(opt$params, simplifyVector = FALSE) else list()
param <- function(key, default = NULL) params[[key]] %||% default
num <- function(key, default) {
  v <- suppressWarnings(as.numeric(unlist(param(key)))[1])
  if (length(v) && is.finite(v)) v else default
}
flag <- function(key, default = FALSE) {
  v <- param(key)
  if (is.null(v)) return(default)
  if (is.logical(v)) return(isTRUE(v[[1]]))
  tolower(as.character(v[[1]])) %in% c('true', 't', 'yes', 'y', '1', 'on')
}
chr <- function(key, default = '') {
  v <- unlist(param(key))
  if (is.null(v) || !length(v) || is.na(v[1])) default else as.character(v[1])
}
or_auto <- function(v, auto) if (nzchar(v)) v else auto
chr_vec <- function(key) {
  v <- unlist(param(key), use.names = FALSE)
  if (is.null(v)) character() else trimws(as.character(v))
}
num_vec <- function(key) {
  v <- suppressWarnings(as.numeric(unlist(param(key), use.names = FALSE)))
  v[is.finite(v)]
}
choice <- function(key, options, default) {
  v <- chr(key, default)
  if (!v %in% options) {
    log_msg(sprintf('Unknown %s = "%s"; using "%s"', key, v, default))
    v <- default
  }
  v
}

read_table <- function(path) {
  if (is.null(path) || !file.exists(path)) fail('Input file not found', path %||% '', 'Pass an existing CSV/TSV with --input.')
  ext <- tolower(tools::file_ext(path))
  if (ext %in% c('tsv', 'txt')) read.delim(path, check.names = FALSE, stringsAsFactors = FALSE)
  else read.csv(path, check.names = FALSE, stringsAsFactors = FALSE)
}

SCHEMA_DEFAULT_COLUMNS <- c(row_column = 'cluster', column_column = 'condition', sample_column = 'sample', row_id_column = '')
match_column <- function(df, key, defaults = character()) {
  mapped <- chr(key, '')
  # An explicitly mapped column that does not exist is an error, not a silent fallback
  # (the schema default itself may fall back to conventional names).
  if (nzchar(mapped) && !tolower(mapped) %in% tolower(colnames(df)) && !identical(mapped, unname(SCHEMA_DEFAULT_COLUMNS[key]))) {
    fail(sprintf('Column for %s not found', key), mapped,
         sprintf('Set %s to one of: %s', key, paste(colnames(df), collapse = ', ')))
  }
  wanted <- c(mapped, defaults)
  wanted <- wanted[nzchar(wanted)]
  hit <- match(tolower(wanted), tolower(colnames(df)))
  hit <- hit[!is.na(hit)]
  if (length(hit)) colnames(df)[hit[1]] else NULL
}
find_column <- function(df, key, defaults = character()) {
  col <- match_column(df, key, defaults)
  if (is.null(col)) {
    wanted <- c(chr(key, ''), defaults)
    fail(sprintf('Column for %s not found', key), paste(wanted[nzchar(wanted)], collapse = ', '),
         sprintf('Set %s to one of: %s', key, paste(colnames(df), collapse = ', ')))
  }
  col
}

# Natural order: numeric-looking labels numerically (C2 before C10), the rest alphabetically.
natural_order <- function(x) {
  x <- unique(as.character(x))
  key_num <- suppressWarnings(as.numeric(gsub('[^0-9.]+', '', x)))
  key_chr <- gsub('[0-9.]+', '', x)
  if (all(is.finite(key_num))) x[order(key_chr, key_num, x)] else sort(x)
}
apply_order <- function(levels, wanted) unique(c(intersect(wanted, levels), levels))

ROW_DEFAULTS <- c('cluster', 'cell_type', 'celltype', 'seurat_clusters', 'annotation')
COL_DEFAULTS <- c('condition', 'group', 'treatment', 'genotype', 'orig.ident')
SAMPLE_DEFAULTS <- c('sample', 'sample_id', 'replicate', 'orig.ident')

# ---------------------------------------------------------------- data ----
build_counts <- function(df, mode) {
  info <- list(mode = mode)
  if (mode == 'cells') {
    rc <- find_column(df, 'row_column', ROW_DEFAULTS)
    cc <- find_column(df, 'column_column', setdiff(COL_DEFAULTS, rc))
    if (rc == cc) fail('row_column and column_column are the same column', rc,
                       'Choose two different categorical columns (e.g. cluster and condition).')
    sc <- match_column(df, 'sample_column', setdiff(SAMPLE_DEFAULTS, c(rc, cc)))
    keep <- !is.na(df[[rc]]) & nzchar(as.character(df[[rc]])) & !is.na(df[[cc]]) & nzchar(as.character(df[[cc]]))
    if (sum(!keep)) log_msg(sprintf('Dropped %d cells with an empty %s or %s', sum(!keep), rc, cc))
    df <- df[keep, , drop = FALSE]
    cells <- data.frame(row = as.character(df[[rc]]), col = as.character(df[[cc]]),
                        sample = if (is.null(sc)) NA_character_ else as.character(df[[sc]]),
                        stringsAsFactors = FALSE)
    info$row_column <- rc
    info$column_column <- cc
    info$sample_column <- sc
    info$cells <- cells
    info$dropped <- sum(!keep)
    info$row_levels <- natural_order(cells$row)
    info$col_levels <- natural_order(cells$col)
  } else {
    idc <- match_column(df, 'row_id_column', character())
    if (is.null(idc)) idc <- colnames(df)[1]
    value_cols <- setdiff(colnames(df), idc)
    numeric_ok <- vapply(value_cols, function(cn) {
      v <- suppressWarnings(as.numeric(df[[cn]]))
      mean(is.finite(v) | is.na(df[[cn]])) > 0.95
    }, logical(1))
    if (any(!numeric_ok)) log_msg('Ignored non-numeric columns: ', paste(value_cols[!numeric_ok], collapse = ', '))
    value_cols <- value_cols[numeric_ok]
    if (length(value_cols) < 2) fail('Count matrix needs at least two numeric columns',
                                     sprintf('Numeric columns found: %s', paste(value_cols, collapse = ', ')),
                                     'Use one row per cluster and one numeric count column per condition/sample, or set input_mode to cells.')
    m <- as.matrix(sapply(value_cols, function(cn) suppressWarnings(as.numeric(df[[cn]]))))
    if (is.null(dim(m))) m <- matrix(m, nrow = 1)
    m[is.na(m)] <- 0
    if (any(m < 0)) fail('Negative counts in the matrix', paste(value_cols[colSums(m < 0) > 0], collapse = ', '),
                         'The test needs non-negative cell counts.')
    if (any(abs(m - round(m)) > 1e-8)) {
      log_msg('Non-integer values were rounded to whole counts (the test needs counts, not proportions)')
      m <- round(m)
    }
    ids <- as.character(df[[idc]])
    if (anyDuplicated(ids)) fail('Duplicated row ids in the count matrix', paste(unique(ids[duplicated(ids)]), collapse = ', '),
                                 'Aggregate duplicated rows or choose another row_id_column.')
    dimnames(m) <- list(ids, value_cols)
    info$row_column <- idc
    info$matrix <- m
    info$dropped <- 0
    info$row_levels <- ids
    info$col_levels <- value_cols
  }
  info
}

filter_levels <- function(levels, include, exclude, what) {
  if (length(include)) {
    miss <- setdiff(include, levels)
    if (length(miss)) log_msg(sprintf('%s not found: %s', what, paste(miss, collapse = ', ')))
    levels <- levels[levels %in% include]
  }
  if (length(exclude)) levels <- levels[!levels %in% exclude]
  levels
}

# ---------------------------------------------------------------- tests ----
# One 2x2 Fisher test per cell: this row in this column vs the rest of the table
# (same layout as fisher4table in the project code).
fisher_table <- function(ct) {
  N <- sum(ct)
  rs <- rowSums(ct)
  cs <- colSums(ct)
  res <- expand.grid(row = rownames(ct), column = colnames(ct), stringsAsFactors = FALSE)
  res$count <- ct[cbind(res$row, res$column)]
  res$row_total <- unname(rs[res$row])
  res$column_total <- unname(cs[res$column])
  stats <- t(mapply(function(a, r, cc) {
    b <- r - a
    c2 <- cc - a
    d <- N - r - cc + a
    ft <- stats::fisher.test(matrix(c(a, b, c2, d), 2))
    haldane <- ((a + 0.5) * (d + 0.5)) / ((b + 0.5) * (c2 + 0.5))
    c(pvalue = ft$p.value, odds_ratio = unname(ft$estimate), odds_ratio_haldane = haldane)
  }, res$count, res$row_total, res$column_total))
  res$pvalue <- stats[, 'pvalue']
  res$odds_ratio <- stats[, 'odds_ratio']
  bad <- !is.finite(res$odds_ratio) | res$odds_ratio <= 0
  res$odds_ratio_used <- ifelse(bad, stats[, 'odds_ratio_haldane'], res$odds_ratio)
  res$roe <- res$count / (res$row_total * res$column_total / N)
  attr(res, 'haldane') <- sum(bad)
  res
}

# Sample-level test: per-sample proportions of each row, samples of this column vs
# samples of all other columns.
sample_table <- function(cells, row_levels, col_levels, method) {
  cells <- cells[!is.na(cells$sample) & nzchar(cells$sample), , drop = FALSE]
  samp_cond <- unique(cells[, c('sample', 'col')])
  dup <- samp_cond$sample[duplicated(samp_cond$sample)]
  if (length(dup)) fail('A sample belongs to more than one column level', paste(unique(dup), collapse = ', '),
                        'In sample-level tests each sample must sit in exactly one condition (column_column).')
  samples <- samp_cond$sample
  sc <- unclass(table(factor(cells$sample, levels = samples), factor(cells$row, levels = row_levels)))
  totals <- rowSums(sc)
  prop <- sweep(sc, 1, pmax(totals, 1), '/')
  cond <- setNames(samp_cond$col, samp_cond$sample)
  long <- data.frame(sample = rep(samples, times = length(row_levels)),
                     column = rep(unname(cond[samples]), times = length(row_levels)),
                     row = rep(row_levels, each = length(samples)),
                     count = as.vector(sc),
                     sample_total = rep(unname(totals), times = length(row_levels)),
                     stringsAsFactors = FALSE)
  long$proportion <- long$count / pmax(long$sample_total, 1)
  res <- expand.grid(row = row_levels, column = col_levels, stringsAsFactors = FALSE)
  eps <- 0.5 / max(1, stats::median(totals))
  out_rows <- lapply(seq_len(nrow(res)), function(i) {
    r <- res$row[i]
    cl <- res$column[i]
    s_in <- samples[cond[samples] == cl]
    s_out <- samples[cond[samples] != cl]
    p_in <- prop[s_in, r]
    p_out <- prop[s_out, r]
    m_in <- mean(p_in)
    m_out <- mean(p_out)
    m_all <- mean(prop[, r])
    pv <- NA_real_
    if (length(s_in) >= 2 && length(s_out) >= 2) {
      pv <- tryCatch({
        if (method == 'sample_wilcox') {
          suppressWarnings(stats::wilcox.test(p_in, p_out, exact = FALSE)$p.value)
        } else if (method == 'sample_logit_t') {
          lg <- function(s) stats::qlogis((sc[s, r] + 0.5) / (totals[s] + 1))
          stats::t.test(lg(s_in), lg(s_out))$p.value
        } else {
          stats::t.test(p_in, p_out)$p.value
        }
      }, error = function(e) NA_real_)
    }
    pin <- min(max(m_in, eps), 1 - eps)
    pout <- min(max(m_out, eps), 1 - eps)
    data.frame(mean_prop_in = m_in, mean_prop_rest = m_out, n_samples_in = length(s_in),
               n_samples_rest = length(s_out), pvalue = pv,
               odds_ratio_used = (pin / (1 - pin)) / (pout / (1 - pout)),
               roe = if (m_all > 0) m_in / m_all else NA_real_)
  })
  res <- cbind(res, do.call(rbind, out_rows))
  attr(res, 'samples') <- long
  attr(res, 'n_samples') <- table(cond)
  res
}

stars_for <- function(p, thr) {
  thr <- sort(thr)[1:3]
  out <- rep('', length(p))
  out[!is.na(p) & p < thr[3]] <- '*'
  out[!is.na(p) & p < thr[2]] <- '**'
  out[!is.na(p) & p < thr[1]] <- '***'
  out
}

contrast_text <- function(fill) {
  rgb <- grDevices::col2rgb(fill) / 255
  lum <- 0.2126 * rgb[1, ] + 0.7152 * rgb[2, ] + 0.0722 * rgb[3, ]
  ifelse(lum < 0.45, 'white', 'black')
}

main <- function() {
  if (!requireNamespace('ComplexHeatmap', quietly = TRUE) || !requireNamespace('circlize', quietly = TRUE)) {
    fail('ComplexHeatmap and circlize are required', '', 'Install the Bioconductor package ComplexHeatmap and the CRAN package circlize.')
  }
  df <- read_table(opt$input)
  if (!nrow(df)) fail('Input table is empty', opt$input)

  mode <- choice('input_mode', c('auto', 'cells', 'matrix'), 'auto')
  if (mode == 'auto') {
    has_cells <- !is.null(match_column(df, 'row_column', ROW_DEFAULTS)) &&
      !is.null(match_column(df, 'column_column', COL_DEFAULTS))
    numeric_cols <- sum(vapply(df[-1], function(v) is.numeric(v), logical(1)))
    mode <- if (has_cells) 'cells' else if (numeric_cols >= 2 && numeric_cols == ncol(df) - 1) 'matrix' else 'cells'
    log_msg('input_mode auto -> ', mode)
  }
  info <- build_counts(df, mode)

  stat_method <- choice('stat_method', c('fisher', 'sample_t', 'sample_wilcox', 'sample_logit_t'), 'fisher')
  if (stat_method != 'fisher') {
    if (mode != 'cells') {
      fail('Sample-level tests need a per-cell table', sprintf('stat_method = %s with a count matrix', stat_method),
           'Use input_mode = cells with a sample_column, or stat_method = fisher for a count matrix.')
    }
    if (is.null(info$sample_column)) {
      fail('Column for sample_column not found', chr('sample_column', ''),
           sprintf('Sample-level tests need a replicate column. Set sample_column to one of: %s', paste(colnames(df), collapse = ', ')))
    }
  }

  row_levels <- filter_levels(info$row_levels, chr_vec('rows_include'), chr_vec('rows_exclude'), 'rows_include')
  col_levels <- filter_levels(info$col_levels, chr_vec('columns_include'), chr_vec('columns_exclude'), 'columns_include')
  cells <- NULL
  if (mode == 'cells') {
    cells <- info$cells[info$cells$row %in% row_levels & info$cells$col %in% col_levels, , drop = FALSE]
    ct <- unclass(table(factor(cells$row, levels = row_levels), factor(cells$col, levels = col_levels)))
  } else {
    ct <- info$matrix[row_levels, col_levels, drop = FALSE]
  }
  min_row_sum <- num('min_row_sum', 0)
  small <- rowSums(ct) < min_row_sum | rowSums(ct) == 0
  if (any(small)) log_msg(sprintf('Removed %d rows with fewer than %g cells (min_row_sum): %s', sum(small), min_row_sum,
                                  paste(rownames(ct)[small], collapse = ', ')))
  ct <- ct[!small, , drop = FALSE]
  empty_cols <- colSums(ct) == 0
  if (any(empty_cols)) {
    log_msg('Removed empty columns: ', paste(colnames(ct)[empty_cols], collapse = ', '))
    ct <- ct[, !empty_cols, drop = FALSE]
  }
  if (nrow(ct) < 2 || ncol(ct) < 2) {
    fail('Need at least 2 rows and 2 columns after filtering', sprintf('%d rows x %d columns remain', nrow(ct), ncol(ct)),
         'Relax rows_include/columns_include/min_row_sum.')
  }
  row_levels <- rownames(ct)
  col_levels <- colnames(ct)
  if (!is.null(cells)) cells <- cells[cells$row %in% row_levels & cells$col %in% col_levels, , drop = FALSE]

  # ---- test ----
  if (stat_method == 'fisher') {
    res <- fisher_table(ct)
    if (attr(res, 'haldane')) log_msg(sprintf('%d cells had an odds ratio of 0 or Inf (zero count); Haldane-corrected (+0.5) odds ratio used for colour',
                                              attr(res, 'haldane')))
  } else {
    res <- sample_table(cells, row_levels, col_levels, stat_method)
    ns <- attr(res, 'n_samples')
    log_msg('Samples per column: ', paste(names(ns), ns, sep = '=', collapse = ', '))
    if (any(ns < 2)) log_msg('Columns with fewer than 2 samples get no p value: ', paste(names(ns)[ns < 2], collapse = ', '))
    res$count <- ct[cbind(res$row, res$column)]
    res$row_total <- unname(rowSums(ct)[res$row])
    res$column_total <- unname(colSums(ct)[res$column])
    write.csv(attr(res, 'samples'), file.path(out, 'sample_proportions.csv'), row.names = FALSE)
  }
  p_adjust <- choice('p_adjust', c('BH', 'bonferroni', 'holm', 'BY', 'none'), 'BH')
  res$padj <- if (p_adjust == 'none') res$pvalue else stats::p.adjust(res$pvalue, method = p_adjust)
  res$pct_row <- 100 * res$count / pmax(res$row_total, 1)
  res$pct_column <- 100 * res$count / pmax(res$column_total, 1)

  effect_metric <- choice('effect_metric', c('log2_or', 'roe', 'log2_roe'), 'log2_or')
  res$effect <- switch(effect_metric,
                       log2_or = log2(res$odds_ratio_used),
                       roe = res$roe,
                       log2_roe = log2(pmax(res$roe, 1e-3)))
  p_source <- choice('p_source', c('padj', 'pvalue'), 'padj')
  p_use <- if (p_source == 'padj') res$padj else res$pvalue
  thr <- num_vec('star_thresholds')
  if (length(thr) < 3) thr <- c(0.001, 0.01, 0.05)
  res$stars <- stars_for(p_use, thr)
  write.csv(res, file.path(out, 'data_used.csv'), row.names = FALSE)

  # ---- matrices ----
  to_mat <- function(v) {
    m <- matrix(NA, length(row_levels), length(col_levels), dimnames = list(row_levels, col_levels))
    m[cbind(res$row, res$column)] <- v
    m
  }
  E <- to_mat(res$effect)
  P <- to_mat(p_use)
  S <- to_mat(res$stars)
  cell_text <- choice('cell_text', c('none', 'count', 'percent_row', 'percent_column', 'effect'), 'none')
  TX <- switch(cell_text,
               none = NULL,
               count = to_mat(format(res$count, big.mark = ',', trim = TRUE)),
               percent_row = to_mat(sprintf('%.1f', res$pct_row)),
               percent_column = to_mat(sprintf('%.1f', res$pct_column)),
               effect = to_mat(ifelse(is.finite(res$effect), sprintf('%.2f', res$effect), 'NA')))
  RT <- rowSums(ct)
  CT <- colSums(ct)

  # ---- ordering ----
  r_ord <- apply_order(row_levels, chr_vec('row_order'))
  c_ord <- apply_order(col_levels, chr_vec('column_order'))
  E <- E[r_ord, c_ord, drop = FALSE]
  P <- P[r_ord, c_ord, drop = FALSE]
  S <- S[r_ord, c_ord, drop = FALSE]
  if (!is.null(TX)) TX <- TX[r_ord, c_ord, drop = FALSE]
  RT <- RT[r_ord]
  CT <- CT[c_ord]
  if (flag('transpose', FALSE)) {
    E <- t(E)
    P <- t(P)
    S <- t(S)
    if (!is.null(TX)) TX <- t(TX)
    tmp <- RT
    RT <- CT
    CT <- tmp
  }
  cluster_method <- choice('cluster_method', c('complete', 'average', 'ward.D2', 'single', 'mcquitty'), 'complete')
  clust <- function(m) {
    m[!is.finite(m)] <- 0
    stats::hclust(stats::dist(m), method = cluster_method)
  }
  cl_rows <- if (flag('cluster_rows', FALSE) && nrow(E) > 2) clust(E) else FALSE
  cl_cols <- if (flag('cluster_columns', FALSE) && ncol(E) > 2) clust(t(E)) else FALSE

  # ---- colours ----
  centre <- if (effect_metric == 'roe') 1 else 0
  lim <- num_vec('effect_limits')
  fin <- E[is.finite(E)]
  if (length(lim) >= 2 && lim[2] > lim[1]) {
    lim <- lim[1:2]
    if (centre <= lim[1] || centre >= lim[2]) centre <- mean(lim)
  } else if (effect_metric == 'roe') {
    lim <- c(0, max(2, ceiling(stats::quantile(fin, 0.98, names = FALSE) * 2) / 2))
  } else {
    a <- max(1, ceiling(stats::quantile(abs(fin), 0.98, names = FALSE) * 2) / 2)
    lim <- c(-a, a)
  }
  cols <- unlist(param('heatmap_colors', list('#00CCDD', '#FFEBCD', '#880000')))
  if (length(cols) < 2) cols <- c('#00CCDD', '#FFEBCD', '#880000')
  breaks <- if (length(cols) == 3) c(lim[1], centre, lim[2]) else seq(lim[1], lim[2], length.out = length(cols))
  col_fun <- circlize::colorRamp2(breaks, cols)
  na_color <- '#BDBDBD'  # effects are always finite (Haldane fallback); kept for safety

  # ---- sizes ----
  size_by <- choice('size_by', c('significance', 'none'), 'significance')
  p_cap <- num('p_cap', 10)
  SV <- pmin(-log10(pmax(P, 1e-300)), p_cap)
  SV[is.na(SV)] <- 0
  smax <- max(c(SV, -log10(0.05)), na.rm = TRUE)
  dot_scale <- min(max(num('dot_scale', 0.9), 0.1), 1)
  dot_min <- min(max(num('dot_min_fraction', 0.15), 0), 0.9)
  radius_frac <- function(s) if (size_by == 'none') rep(1, length(s)) else dot_min + (1 - dot_min) * sqrt(pmin(s, smax) / smax)
  nonsig_alpha <- min(max(num('nonsig_alpha', 1), 0), 1)
  sig_cut <- num('significance_cutoff', 0.05)

  stars_show <- flag('stars_show', FALSE)
  star_size <- num('star_size', 9)
  text_size <- num('cell_text_size', 7)
  grid_show <- flag('grid_show', TRUE)
  grid_color <- chr('grid_color', '#E0E0E0')
  font_family <- chr('font_family', 'sans')
  p_label <- if (p_source == 'padj' && p_adjust != 'none') sprintf('adj. p (%s)', p_adjust) else 'p'

  method_label <- switch(stat_method, fisher = 'per-cell Fisher', sample_t = 'sample t-test',
                         sample_wilcox = 'sample Wilcoxon', sample_logit_t = 'sample logit t-test')
  eff_auto <- switch(effect_metric,
                     log2_or = if (stat_method == 'fisher') 'log2 odds ratio' else 'log2 OR of\nmean proportion',
                     roe = 'Ro/e', log2_roe = 'log2 Ro/e')
  legend_title <- or_auto(chr('legend_title', ''), eff_auto)
  legend_title_size <- num('legend_title_size', 9)
  legend_text_size <- num('legend_text_size', 8)
  legend_show <- flag('legend_show', TRUE)
  legend_position <- choice('legend_position', c('right', 'bottom'), 'right')
  legend_dir <- if (legend_position == 'bottom') 'horizontal' else 'vertical'
  title <- chr('title', '')
  rot <- num('x_axis_text_angle', 45)
  bar_color <- chr('bar_color', '#9E9E9E')
  row_bar <- flag('row_totals_show', TRUE)
  col_bar <- flag('column_totals_show', TRUE)
  bar_mm <- num('bar_size', 14)
  lgd_gp <- function() list(title_gp = gpar(fontsize = legend_title_size, fontface = 'bold', fontfamily = font_family),
                            labels_gp = gpar(fontsize = legend_text_size, fontfamily = font_family))

  build <- function(cell_mm) {
    rmax <- dot_scale * cell_mm / 2
    layer_fun <- function(j, i, x, y, w, h, fill) {
      e <- ComplexHeatmap::pindex(E, i, j)
      p <- ComplexHeatmap::pindex(P, i, j)
      s <- ComplexHeatmap::pindex(SV, i, j)
      fills <- ifelse(is.finite(e), col_fun(pmin(pmax(e, lim[1]), lim[2])), na_color)
      faded <- is.na(p) | p >= sig_cut
      fills_drawn <- ifelse(faded, grDevices::adjustcolor(fills, alpha.f = nonsig_alpha), fills)
      if (grid_show) grid.rect(x = x, y = y, width = w, height = h, gp = gpar(col = grid_color, fill = NA, lwd = 0.6))
      r <- radius_frac(s) * rmax
      grid.circle(x = x, y = y, r = unit(r, 'mm'), gp = gpar(fill = fills_drawn, col = NA))
      big <- r > 0.32 * cell_mm & !(faded & nonsig_alpha < 0.6)
      tcol <- ifelse(big, contrast_text(fills), 'black')
      st <- if (stars_show) ComplexHeatmap::pindex(S, i, j) else rep('', length(i))
      if (!is.null(TX)) {
        txt <- ComplexHeatmap::pindex(TX, i, j)
        dy <- ifelse(nzchar(st), 0.16 * cell_mm, 0)
        grid.text(txt, x = x, y = y + unit(dy, 'mm'), gp = gpar(fontsize = text_size, col = tcol, fontfamily = font_family))
        if (stars_show) grid.text(st, x = x, y = y - unit(0.2 * cell_mm, 'mm'),
                                  gp = gpar(fontsize = star_size, col = tcol, fontfamily = font_family, fontface = 'bold'))
      } else if (stars_show) {
        grid.text(st, x = x, y = y - unit(0.06 * cell_mm, 'mm'),
                  gp = gpar(fontsize = star_size, col = tcol, fontfamily = font_family, fontface = 'bold'))
      }
    }
    axis_gp <- gpar(fontsize = max(legend_text_size - 1, 5), fontfamily = font_family)
    top <- if (col_bar) ComplexHeatmap::HeatmapAnnotation(
      Cells = ComplexHeatmap::anno_barplot(CT, gp = gpar(fill = bar_color, col = NA), border = FALSE,
                                           height = unit(bar_mm, 'mm'), axis_param = list(gp = axis_gp)),
      annotation_name_gp = gpar(fontsize = legend_text_size, fontfamily = font_family),
      annotation_name_side = 'right', annotation_name_rot = 0) else NULL
    right <- if (row_bar) ComplexHeatmap::rowAnnotation(
      Cells = ComplexHeatmap::anno_barplot(RT, gp = gpar(fill = bar_color, col = NA), border = FALSE,
                                           width = unit(bar_mm, 'mm'), axis_param = list(gp = axis_gp, labels_rot = 90)),
      annotation_name_gp = gpar(fontsize = legend_text_size, fontfamily = font_family),
      show_annotation_name = !col_bar, annotation_name_side = 'top', annotation_name_rot = 0) else NULL
    # Row and column labels as text annotations with widths measured on the open
    # device: Heatmap()'s own label width can be measured with other font metrics,
    # which lets long names run into the dendrogram.
    rn_gp <- gpar(fontsize = num('row_name_size', 9), fontfamily = font_family)
    cn_gp <- gpar(fontsize = num('column_name_size', 9), fontfamily = font_family)
    rn_w <- convertWidth(ComplexHeatmap::max_text_width(rownames(E), gp = rn_gp), 'mm', valueOnly = TRUE) + 1.5
    cn_w <- convertWidth(ComplexHeatmap::max_text_width(colnames(E), gp = cn_gp), 'mm', valueOnly = TRUE)
    cn_h1 <- convertHeight(ComplexHeatmap::max_text_height(colnames(E), gp = cn_gp), 'mm', valueOnly = TRUE)
    cn_h <- cn_w * abs(sin(rot / 180 * pi)) + cn_h1 * abs(cos(rot / 180 * pi)) + 1.5
    left <- ComplexHeatmap::rowAnnotation(
      row_names = ComplexHeatmap::anno_text(rownames(E), just = 'right', location = unit(1, 'npc'), gp = rn_gp,
                                            width = unit(rn_w, 'mm')),
      show_annotation_name = FALSE)
    bottom <- ComplexHeatmap::HeatmapAnnotation(
      column_names = if (rot == 0) {
        ComplexHeatmap::anno_text(colnames(E), rot = 0, just = 'top', location = unit(1, 'npc') - unit(1, 'mm'),
                                  gp = cn_gp, height = unit(cn_h, 'mm'))
      } else {
        ComplexHeatmap::anno_text(colnames(E), rot = rot, just = 'right', location = unit(1, 'npc') - unit(1, 'mm'),
                                  gp = cn_gp, height = unit(cn_h, 'mm'))
      },
      show_annotation_name = FALSE)
    ht <- ComplexHeatmap::Heatmap(
      E, name = 'effect', col = col_fun, rect_gp = gpar(type = 'none'), layer_fun = layer_fun,
      na_col = na_color,
      cluster_rows = cl_rows, cluster_columns = cl_cols,
      show_row_dend = !isFALSE(cl_rows), show_column_dend = !isFALSE(cl_cols),
      row_dend_width = unit(10, 'mm'), column_dend_height = unit(10, 'mm'),
      show_row_names = FALSE, show_column_names = FALSE,
      left_annotation = left, bottom_annotation = bottom,
      border = if (flag('panel_border_show', TRUE)) chr('panel_border_color', 'black') else FALSE,
      width = unit(ncol(E) * cell_mm, 'mm'), height = unit(nrow(E) * cell_mm, 'mm'),
      top_annotation = top, right_annotation = right,
      show_heatmap_legend = FALSE)
    lgd <- list()
    if (legend_show) {
      at <- pretty(lim, n = 4)
      at <- at[at >= lim[1] - 1e-9 & at <= lim[2] + 1e-9]
      for (v in c(centre, lim)) {
        if (v >= lim[1] && v <= lim[2] && !any(abs(at - v) < 0.12 * diff(lim))) at <- sort(c(at, v))
      }
      lgd[[length(lgd) + 1]] <- do.call(ComplexHeatmap::Legend, c(list(
        col_fun = col_fun, title = legend_title, at = at, direction = legend_dir),
        if (legend_dir == 'vertical') list(legend_height = unit(26, 'mm')) else list(legend_width = unit(26, 'mm')),
        lgd_gp()))
      if (size_by == 'significance') {
        sb <- pretty(c(0, smax), n = 3)
        sb <- sb[sb > 0 & sb <= smax]
        if (!length(sb)) sb <- round(smax, 1)
        key_mm <- max(2 * rmax + 1, 4)
        cap_note <- if (max(SV) >= p_cap) sprintf('\n(capped at %g)', p_cap) else ''
        lgd[[length(lgd) + 1]] <- do.call(ComplexHeatmap::Legend, c(list(
          labels = format(sb), title = sprintf('-log10 %s%s', p_label, cap_note),
          type = 'grid', direction = legend_dir,
          graphics = lapply(sb, function(b) {
            rr <- radius_frac(b) * rmax
            function(x, y, w, h) grid.circle(x = x, y = y, r = unit(rr, 'mm'), gp = gpar(fill = 'grey35', col = NA))
          }),
          grid_height = unit(key_mm, 'mm'), grid_width = unit(key_mm, 'mm')),
          if (legend_dir == 'horizontal') list(nrow = 1) else list(),
          lgd_gp()))
      }
      if (stars_show) {
        ts <- sort(thr)[1:3]
        lgd[[length(lgd) + 1]] <- do.call(ComplexHeatmap::Legend, c(list(
          labels = c(sprintf('*** < %g', ts[1]), sprintf('**   < %g', ts[2]), sprintf('*     < %g', ts[3])),
          title = p_label, type = 'grid', direction = legend_dir,
          graphics = rep(list(function(x, y, w, h) NULL), 3),
          grid_width = unit(0.5, 'mm')),
          if (legend_dir == 'horizontal') list(nrow = 1) else list(),
          lgd_gp()))
      }
    }
    list(ht = ht, lgd = lgd)
  }

  title_gp <- gpar(fontsize = num('title_size', 12), fontface = 'bold', fontfamily = font_family)
  pad <- unit(c(4, 4, 4, 4), 'mm')
  draw_it <- function(obj) {
    ttl <- if (nzchar(title)) title else character(0)
    if (length(obj$lgd)) {
      packed <- ComplexHeatmap::packLegend(list = obj$lgd, direction = legend_dir, gap = unit(4, 'mm'))
      ComplexHeatmap::draw(obj$ht, annotation_legend_list = list(packed), annotation_legend_side = legend_position,
                           column_title = ttl, column_title_gp = title_gp, padding = pad, legend_gap = unit(4, 'mm'),
                           newpage = FALSE)
    } else {
      ComplexHeatmap::draw(obj$ht, column_title = ttl, column_title_gp = title_gp, padding = pad, newpage = FALSE)
    }
  }
  # Heatmap() measures label widths on the open device, so build inside each device.
  measure <- function(cell_mm) {
    ragg::agg_capture(width = 20, height = 20, units = 'in', res = 72)
    on.exit(grDevices::dev.off())
    grid.newpage()
    d <- draw_it(build(cell_mm))
    c(convertWidth(ComplexHeatmap:::width(d), 'mm', valueOnly = TRUE),
      convertHeight(ComplexHeatmap:::height(d), 'mm', valueOnly = TRUE))
  }

  # ---- fit the cell size to the canvas (cells stay square, nothing is clipped) ----
  width <- num('width', 5.5)
  height <- num('height', 5.5)
  dpi <- num('dpi', 300)
  W <- width * 25.4
  H <- height * 25.4
  cell_req <- num('cell_size', 0)
  c0 <- if (cell_req > 0) cell_req else 8
  sz <- measure(c0)
  fit <- min((W - (sz[1] - ncol(E) * c0)) / ncol(E), (H - (sz[2] - nrow(E) * c0)) / nrow(E))
  cell_mm <- if (cell_req > 0) min(cell_req, fit) else min(fit, 25)
  if (cell_req > 0 && fit < cell_req) log_msg(sprintf('cell_size %g mm does not fit the canvas; reduced to %.1f mm', cell_req, fit))
  min_cell <- if (cell_req > 0) min(2.5, cell_req) else 2.5
  for (k in 1:4) {
    if (cell_mm < min_cell) break
    sz <- measure(cell_mm)
    if (sz[1] <= W + 0.5 && sz[2] <= H + 0.5) break
    shrink <- min((W - (sz[1] - ncol(E) * cell_mm)) / (ncol(E) * cell_mm),
                  (H - (sz[2] - nrow(E) * cell_mm)) / (nrow(E) * cell_mm), 0.98)
    cell_mm <- cell_mm * shrink
  }
  if (cell_mm < min_cell - 1e-6) fail('The matrix does not fit the canvas', sprintf('%d x %d cells would be %.1f mm each', nrow(E), ncol(E), cell_mm),
                          'Increase width/height, filter rows/columns, turn off the marginal bars, or shorten labels.')
  log_msg(sprintf('Cell size %.1f mm; layout %.0f x %.0f mm on a %.0f x %.0f mm canvas', cell_mm, sz[1], sz[2], W, H))

  grDevices::svg(file.path(out, 'result.svg'), width = width, height = height, family = font_family)
  grid.newpage()
  draw_it(build(cell_mm))
  grDevices::dev.off()
  grDevices::cairo_pdf(file.path(out, 'result.pdf'), width = width, height = height, family = font_family)
  grid.newpage()
  draw_it(build(cell_mm))
  grDevices::dev.off()
  ragg::agg_png(file.path(out, 'result.png'), width = width, height = height, units = 'in', res = dpi, background = 'white')
  grid.newpage()
  draw_it(build(cell_mm))
  grDevices::dev.off()

  n_sig <- sum(!is.na(p_use) & p_use < sig_cut)
  figure <- list(
    plugin = 'composition_test_dotplot',
    version = '1.0.0',
    data = list(rows = nrow(E), columns = ncol(E), cells = sum(ct), dropped_rows = info$dropped,
                input_mode = mode,
                mapping = list(row = info$row_column, column = info$column_column %||% NA, sample = info$sample_column %||% NA)),
    statistics = list(method = stat_method, comparison = 'each column vs all other columns',
                      p_adjust = p_adjust, p_source = p_source, effect = effect_metric,
                      min_row_sum = min_row_sum, significance_cutoff = sig_cut, n_significant = n_sig,
                      star_thresholds = sort(thr)[1:3]),
    colour = list(limits = lim, centre = centre, colors = cols),
    layers = c('dot', if (!is.null(TX)) 'cell_text', if (stars_show) 'stars',
               if (col_bar) 'column_totals', if (row_bar) 'row_totals'),
    export = list(width = width, height = height, dpi = dpi, cell_mm = round(cell_mm, 2),
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv',
                            if (stat_method != 'fisher') 'sample_proportions.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', na = 'null', digits = NA), file.path(out, 'figure.json'))
  log_msg(sprintf('Done: %d x %d matrix, %s, %d cells with %s < %g', nrow(E), ncol(E), method_label, n_sig, p_label, sig_cut))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
