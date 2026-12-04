# Shared data preparation and curve fitting for the pseudotime gene plugins
# (pseudotime_gene_heatmap, pseudotime_curve_plot). Sourced by both plot.R files after
# they define the parameter helpers (chr, chr_vec, num, flag, fail, log_msg, find_column).
#
# Port of fitPseudotimeGenes(): each gene is fitted against pseudotime on each lineage
# (mgcv GAM y ~ s(t, k = spline_df), REML; or loess) and predicted on an even grid of
# n_bins points between the first and last cell of the lineage.

pt_num_col <- function(x) suppressWarnings(as.numeric(as.character(x)))

# ---- input shape -------------------------------------------------------------------

pt_input_mode <- function(df) {
  mode <- chr('input_mode', 'auto')
  if (mode != 'auto') return(mode)
  has <- function(key, defaults) !is.null(find_column(df, key, defaults, required = FALSE))
  if (has('fit_column', c('fit', 'fitted')) && has('feature_column', c('gene', 'feature')) &&
      !has('value_column', c('expression', 'value'))) return('fitted')
  if (has('feature_column', c('gene', 'feature')) && has('value_column', c('expression', 'value'))) return('long')
  'wide'
}

# Rows of df repeated once per lineage the cell belongs to; adds .lineage and .pt.
pt_stack_lineages <- function(df) {
  pt_cols <- chr_vec('pseudotime_columns')
  if (length(pt_cols)) {
    missing <- setdiff(pt_cols, colnames(df))
    if (length(missing)) fail('Pseudotime column not found', paste(missing, collapse = ', '),
                              sprintf('Set pseudotime_columns to columns of the input: %s', paste(colnames(df), collapse = ', ')))
    parts <- lapply(pt_cols, function(col) {
      t <- pt_num_col(df[[col]])
      keep <- is.finite(t)
      if (!any(keep)) return(NULL)
      d <- df[keep, , drop = FALSE]
      d$.pt <- t[keep]
      d$.lineage <- col
      d
    })
    out <- do.call(rbind, parts)
    if (is.null(out) || !nrow(out)) fail('No cell has a finite pseudotime', paste(pt_cols, collapse = ', '),
                                         'Check that pseudotime_columns are numeric.')
    attr(out, 'mapping') <- list(pseudotime = pt_cols, lineage = 'pseudotime_columns')
    return(out)
  }
  pt_col <- find_column(df, 'pseudotime_column', c('pseudotime', 'time'))
  lin_col <- find_column(df, 'lineage_column', c('lineage'), required = FALSE)
  t <- pt_num_col(df[[pt_col]])
  keep <- is.finite(t)
  if (sum(!keep)) log_msg(sprintf('Dropped %d rows without a finite pseudotime (%s)', sum(!keep), pt_col))
  out <- df[keep, , drop = FALSE]
  if (!nrow(out)) fail('No row has a finite pseudotime', pt_col, 'pseudotime_column must be numeric.')
  out$.pt <- t[keep]
  out$.lineage <- if (is.null(lin_col)) pt_col else as.character(out[[lin_col]])
  attr(out, 'mapping') <- list(pseudotime = pt_col, lineage = lin_col %||% NA)
  out
}

pt_lineage_levels <- function(present) {
  want <- chr_vec('lineages_include')
  if (!length(want)) return(unique(present))
  missing <- setdiff(want, present)
  if (length(missing)) log_msg('lineages_include not found and ignored: ', paste(missing, collapse = ', '))
  lv <- intersect(want, present)
  if (!length(lv)) fail('No lineage left after lineages_include', paste(want, collapse = ', '),
                        sprintf('Use lineage names from the data: %s', paste(unique(present), collapse = ', ')))
  lv
}

# Per-cell input -> list(long = lineage/pseudotime/gene/value [+ extra columns],
#                        cells = one row per cell and lineage, genes, lineages, mapping)
pt_read_cells <- function(df, mode, extra_cols = character()) {
  extra_cols <- unique(extra_cols[nzchar(extra_cols)])
  missing <- setdiff(extra_cols, colnames(df))
  if (length(missing)) fail('Annotation column not found', paste(missing, collapse = ', '),
                            sprintf('Use columns of the input: %s', paste(colnames(df), collapse = ', ')))
  st <- pt_stack_lineages(df)
  mapping <- attr(st, 'mapping')
  lineages <- pt_lineage_levels(unique(st$.lineage))
  st <- st[st$.lineage %in% lineages, , drop = FALSE]
  id_col <- find_column(df, 'id_column', c('cell', 'cell_id', 'barcode'), required = FALSE)
  if (mode == 'long') {
    gene_col <- find_column(df, 'feature_column', c('gene', 'feature'))
    val_col <- find_column(df, 'value_column', c('expression', 'value'))
    long <- data.frame(lineage = st$.lineage, pseudotime = st$.pt, gene = as.character(st[[gene_col]]),
                       value = pt_num_col(st[[val_col]]), stringsAsFactors = FALSE)
    for (cc in extra_cols) long[[cc]] <- as.character(st[[cc]])
    bad <- !is.finite(long$value)
    if (any(bad)) log_msg(sprintf('Dropped %d rows with a non-numeric %s', sum(bad), val_col))
    long <- long[!bad, , drop = FALSE]
    key <- if (!is.null(id_col)) paste(st[[id_col]][!bad], long$lineage) else NULL
    first_gene <- long$gene == long$gene[1]
    cells <- if (is.null(key)) long[first_gene, , drop = FALSE] else long[!duplicated(key), , drop = FALSE]
    cells <- cells[, c('lineage', 'pseudotime', extra_cols), drop = FALSE]
    genes <- unique(long$gene)
    mapping <- c(mapping, list(gene = gene_col, value = val_col))
  } else {
    used <- c(id_col, chr_vec('pseudotime_columns'), mapping$pseudotime, mapping$lineage, extra_cols,
              chr('group_column', ''), '.pt', '.lineage')
    feats <- chr_vec('feature_columns')
    if (length(feats)) {
      missing <- setdiff(feats, colnames(df))
      if (length(missing)) fail('Feature column not found', paste(missing, collapse = ', '),
                                'Set feature_columns to gene columns of the input.')
    } else {
      cand <- setdiff(colnames(df), used)
      # Gene columns are fully numeric; columns with missing values (e.g. the pseudotime of
      # another lineage) are not treated as genes.
      is_num <- vapply(cand, function(cc) all(is.finite(pt_num_col(df[[cc]]))), logical(1))
      has_na <- vapply(cand, function(cc) { v <- pt_num_col(df[[cc]]); any(is.finite(v)) && !all(is.finite(v)) }, logical(1))
      feats <- cand[is_num]
      if (any(has_na)) log_msg('Numeric columns with missing values not used as genes: ', paste(cand[has_na], collapse = ', '))
      log_msg(sprintf('feature_columns empty: using %d numeric columns as genes', length(feats)))
    }
    if (!length(feats)) fail('No gene columns found', 'The wide input needs numeric gene columns.',
                             'Set feature_columns, or input_mode = long with feature_column and value_column.')
    mat <- vapply(feats, function(cc) pt_num_col(st[[cc]]), numeric(nrow(st)))
    if (is.null(dim(mat))) mat <- matrix(mat, nrow = nrow(st), dimnames = list(NULL, feats))
    long <- data.frame(lineage = rep(st$.lineage, length(feats)), pseudotime = rep(st$.pt, length(feats)),
                       gene = rep(feats, each = nrow(st)), value = as.vector(mat), stringsAsFactors = FALSE)
    for (cc in extra_cols) long[[cc]] <- rep(as.character(st[[cc]]), length(feats))
    bad <- !is.finite(long$value)
    if (any(bad)) log_msg(sprintf('Dropped %d non-numeric expression values', sum(bad)))
    long <- long[!bad, , drop = FALSE]
    cells <- data.frame(lineage = st$.lineage, pseudotime = st$.pt, stringsAsFactors = FALSE)
    for (cc in extra_cols) cells[[cc]] <- as.character(st[[cc]])
    genes <- feats
  }
  genes <- pt_filter_genes(genes)
  long <- long[long$gene %in% genes, , drop = FALSE]
  if (!nrow(long)) fail('No expression values left', 'After lineage and gene filtering nothing remains.',
                        'Check features_include / features_exclude and lineages_include.')
  list(long = long, cells = cells, genes = genes, lineages = lineages, mapping = mapping)
}

# features_exclude always; features_include only restricts when given.
pt_filter_genes <- function(genes) {
  ex <- chr_vec('features_exclude')
  if (length(ex)) genes <- setdiff(genes, ex)
  genes
}

# Pre-fitted curve table -> list(curves, stats, lineages)
pt_read_fitted <- function(df) {
  gene_col <- find_column(df, 'feature_column', c('gene', 'feature'))
  fit_col <- find_column(df, 'fit_column', c('fit', 'fitted'))
  se_col <- find_column(df, 'se_column', c('se', 'se_fit'), required = FALSE)
  if (length(chr_vec('pseudotime_columns'))) {
    log_msg('pseudotime_columns is ignored for a fitted curve table; using pseudotime_column and lineage_column')
  }
  pt_col <- find_column(df, 'pseudotime_column', c('pseudotime', 'time'))
  lin_col <- find_column(df, 'lineage_column', c('lineage'), required = FALSE)
  curves <- data.frame(gene = as.character(df[[gene_col]]),
                       lineage = if (is.null(lin_col)) pt_col else as.character(df[[lin_col]]),
                       pseudotime = pt_num_col(df[[pt_col]]), fit = pt_num_col(df[[fit_col]]),
                       se = if (is.null(se_col)) NA_real_ else pt_num_col(df[[se_col]]), stringsAsFactors = FALSE)
  bad <- !is.finite(curves$pseudotime) | !is.finite(curves$fit)
  if (any(bad)) log_msg(sprintf('Dropped %d fitted rows with a non-numeric pseudotime or fit', sum(bad)))
  curves <- curves[!bad, , drop = FALSE]
  lineages <- pt_lineage_levels(unique(curves$lineage))
  curves <- curves[curves$lineage %in% lineages & curves$gene %in% pt_filter_genes(unique(curves$gene)), , drop = FALSE]
  if (!nrow(curves)) fail('No fitted values left', 'The fitted table is empty after filtering.',
                          'Check feature_column, fit_column, pseudotime_column and the gene/lineage filters.')
  curves <- curves[order(curves$lineage, curves$gene, curves$pseudotime), , drop = FALSE]
  key <- paste(curves$gene, curves$lineage, sep = '\r')
  pcol <- find_column(df, 'padj_column_auto', c('p_val_adj', 'padj', 'fdr'), required = FALSE)
  dcol <- find_column(df, 'dev_column_auto', c('dev_expl', 'dev.expl', 'deviance_explained'), required = FALSE)
  src <- df[!bad, , drop = FALSE]
  src_key <- paste(as.character(src[[gene_col]]), if (is.null(lin_col)) pt_col else as.character(src[[lin_col]]), sep = '\r')
  first <- !duplicated(key)
  stats <- data.frame(gene = curves$gene[first], lineage = curves$lineage[first], stringsAsFactors = FALSE)
  m <- match(paste(stats$gene, stats$lineage, sep = '\r'), src_key)
  stats$p_val <- NA_real_
  stats$p_val_adj <- if (is.null(pcol)) NA_real_ else pt_num_col(src[[pcol]][m])
  stats$dev_expl <- if (is.null(dcol)) NA_real_ else pt_num_col(src[[dcol]][m])
  stats <- pt_add_shape_stats(stats, curves)
  list(curves = curves, stats = stats, lineages = lineages,
       mapping = list(gene = gene_col, fit = fit_col, se = se_col %||% NA, pseudotime = pt_col, lineage = lin_col %||% NA))
}

pt_add_shape_stats <- function(stats, curves) {
  sp <- split(curves, paste(curves$gene, curves$lineage, sep = '\r'))
  k <- paste(stats$gene, stats$lineage, sep = '\r')
  stats$peak_time <- vapply(k, function(z) { d <- sp[[z]]; d$pseudotime[which.max(d$fit)] }, numeric(1))
  stats$trough_time <- vapply(k, function(z) { d <- sp[[z]]; d$pseudotime[which.min(d$fit)] }, numeric(1))
  stats$amplitude <- vapply(k, function(z) diff(range(sp[[z]]$fit)), numeric(1))
  stats$direction <- ifelse(stats$peak_time >= stats$trough_time, 'up', 'down')
  rownames(stats) <- NULL
  stats
}

# ---- fitting -----------------------------------------------------------------------

pt_fit <- function(long, genes, lineages) {
  method <- chr('fit_method', 'gam')
  n_bins <- max(10, round(num('n_bins', 100)))
  k <- max(3, round(num('spline_df', 5)))
  span <- min(2, max(0.1, num('loess_span', 0.75)))
  if (method == 'gam' && !requireNamespace('mgcv', quietly = TRUE)) {
    fail('R package mgcv is missing', 'fit_method = gam needs mgcv.', 'Install mgcv or set fit_method = loess.')
  }
  clip_zero <- all(long$value >= 0)
  curves <- list(); stats <- list(); skipped <- character()
  for (lin in lineages) {
    dl <- long[long$lineage == lin, , drop = FALSE]
    if (!nrow(dl)) next
    grid <- seq(min(dl$pseudotime), max(dl$pseudotime), length.out = n_bins)
    by_gene <- split(dl, dl$gene)
    for (g in intersect(genes, names(by_gene))) {
      d <- by_gene[[g]]
      y <- d$value; x <- d$pseudotime
      n_detect <- sum(y != 0)
      if (length(unique(x)) <= k + 1 || n_detect <= k || stats::var(y) == 0) {
        skipped <- c(skipped, paste0(g, ' (', lin, ')')); next
      }
      res <- tryCatch(suppressWarnings({
        if (method == 'gam') {
          fit <- mgcv::gam(y ~ s(x, k = k), method = 'REML')
          sm <- summary(fit)
          pr <- stats::predict(fit, data.frame(x = grid), se.fit = TRUE)
          list(fit = as.numeric(pr$fit), se = as.numeric(pr$se.fit), p = sm$s.table[1, 'p-value'], dev = sm$dev.expl)
        } else {
          fit <- stats::loess(y ~ x, span = span, degree = 2)
          pr <- stats::predict(fit, data.frame(x = grid), se = TRUE)
          dev <- 1 - sum(stats::residuals(fit)^2) / sum((y - mean(y))^2)
          list(fit = as.numeric(pr$fit), se = as.numeric(pr$se.fit), p = NA_real_, dev = dev)
        }
      }), error = function(e) NULL)
      if (is.null(res) || all(!is.finite(res$fit))) { skipped <- c(skipped, paste0(g, ' (', lin, ')')); next }
      # Expression cannot be negative; the smoother can undershoot where a gene is off.
      fitv <- if (clip_zero) pmax(res$fit, 0) else res$fit
      curves[[length(curves) + 1]] <- data.frame(gene = g, lineage = lin, bin = seq_len(n_bins), pseudotime = grid,
                                                 fit = fitv, se = res$se, stringsAsFactors = FALSE)
      stats[[length(stats) + 1]] <- data.frame(gene = g, lineage = lin, n_cells = nrow(d), cells_detected = n_detect,
                                               p_val = res$p, dev_expl = res$dev, stringsAsFactors = FALSE)
    }
  }
  if (length(skipped)) log_msg(sprintf('Not fitted (too few detected cells or distinct pseudotimes for spline_df = %d): %s',
                                       k, paste(utils::head(skipped, 30), collapse = ', ')))
  if (!length(curves)) fail('No gene could be fitted', 'Every gene has too few detected cells or distinct pseudotime values.',
                            'Lower spline_df, or check that the expression columns vary along pseudotime.')
  curves <- do.call(rbind, curves)
  stats <- do.call(rbind, stats)
  stats$p_val_adj <- NA_real_
  for (lin in unique(stats$lineage)) {
    i <- stats$lineage == lin
    stats$p_val_adj[i] <- stats::p.adjust(stats$p_val[i], 'BH')
  }
  stats <- pt_add_shape_stats(stats, curves)
  log_msg(sprintf('Fitted %d gene-lineage curves with %s on %d bins (%s)', nrow(stats), method, n_bins,
                  if (method == 'gam') paste0('spline_df = ', k) else paste0('loess_span = ', span)))
  list(curves = curves, stats = stats, method = method, n_bins = n_bins)
}

# Resample fitted curves onto n_bins even points per lineage (linear interpolation).
pt_resample <- function(curves, n_bins) {
  out <- list()
  for (lin in unique(curves$lineage)) {
    dl <- curves[curves$lineage == lin, , drop = FALSE]
    grid <- seq(min(dl$pseudotime), max(dl$pseudotime), length.out = n_bins)
    for (g in unique(dl$gene)) {
      d <- dl[dl$gene == g, , drop = FALSE]
      d <- d[!duplicated(d$pseudotime), , drop = FALSE]
      if (nrow(d) < 2) next
      se <- if (all(is.na(d$se))) rep(NA_real_, n_bins) else stats::approx(d$pseudotime, d$se, grid, rule = 2)$y
      out[[length(out) + 1]] <- data.frame(gene = g, lineage = lin, bin = seq_len(n_bins), pseudotime = grid,
                                           fit = stats::approx(d$pseudotime, d$fit, grid, rule = 2)$y, se = se,
                                           stringsAsFactors = FALSE)
    }
  }
  do.call(rbind, out)
}

# ---- gene ranking and selection ------------------------------------------------------

# One score per gene: summed deviance explained over lineages, else summed amplitude.
pt_gene_score <- function(stats) {
  use_dev <- any(is.finite(stats$dev_expl))
  v <- if (use_dev) ifelse(is.finite(stats$dev_expl), stats$dev_expl, 0) else stats$amplitude
  tapply(v, stats$gene, sum)
}

pt_select_genes <- function(stats, lineages, top_n, padj_cutoff) {
  shared <- Reduce(intersect, lapply(lineages, function(l) stats$gene[stats$lineage == l]))
  want <- chr_vec('features_include')
  if (length(want)) {
    missing <- setdiff(want, shared)
    if (length(missing)) log_msg('features_include not fitted on every lineage, skipped: ', paste(missing, collapse = ', '))
    return(intersect(want, shared))
  }
  pick <- unique(unlist(lapply(lineages, function(l) {
    s <- stats[stats$lineage == l, , drop = FALSE]
    if (any(is.finite(s$p_val_adj))) s <- s[is.finite(s$p_val_adj) & s$p_val_adj < padj_cutoff, , drop = FALSE]
    score <- if (any(is.finite(s$dev_expl))) s$dev_expl else s$amplitude
    utils::head(s$gene[order(-score)], top_n)
  })))
  intersect(pick, shared)
}

# ---- modules ------------------------------------------------------------------------

pt_scale_rows <- function(m, method) {
  if (method == 'zscore') {
    s <- t(scale(t(m)))
  } else if (method == 'minmax') {
    rng <- apply(m, 1, range)
    s <- (m - rng[1, ]) / pmax(rng[2, ] - rng[1, ], 1e-12)
  } else {
    s <- m
  }
  s[!is.finite(s)] <- 0
  dimnames(s) <- dimnames(m)
  s
}

# Modules on the scaled curve matrix, numbered by the mean position of their peak so the
# heatmap reads as a cascade. Returns a factor named by gene.
pt_modules <- function(scaled, method, n_modules) {
  peak <- max.col(scaled, ties.method = 'first')
  names(peak) <- rownames(scaled)
  k <- max(1, min(round(n_modules), nrow(scaled) - 1))
  if (method == 'none' || k < 2) {
    mod <- factor(rep('All genes', nrow(scaled)))
    names(mod) <- rownames(scaled)
    return(list(module = mod, peak = peak))
  }
  cl <- if (method == 'hclust') {
    stats::cutree(stats::hclust(stats::dist(scaled), method = 'ward.D2'), k = k)
  } else {
    stats::kmeans(scaled, centers = k, nstart = 20, iter.max = 100)$cluster
  }
  ord <- names(sort(tapply(peak, cl, mean)))
  mod <- factor(paste0('M', match(cl, ord)), levels = paste0('M', seq_along(ord)))
  names(mod) <- rownames(scaled)
  list(module = mod, peak = peak)
}

# ---- palettes ------------------------------------------------------------------------

pt_load_palettes <- function() {
  helper_dir <- file.path(repo_root, 'R', 'sca')
  ok <- tryCatch({
    `%||%` <<- function(x, y) if (is.null(x) || !length(x)) y else x
    source(file.path(helper_dir, 'util.plot.R'), local = .GlobalEnv)
    source(file.path(helper_dir, 'omicscanvas_shims.R'), local = .GlobalEnv)
    omicscanvas_patch_palette(helper_dir)
    TRUE
  }, error = function(e) { log_msg('SCA palette helpers unavailable, using hcl palettes: ', conditionMessage(e)); FALSE })
  ok
}

pt_palette <- function(levels_use, palette, custom = list()) {
  levels_use <- as.character(levels_use)
  if (!length(levels_use)) return(character())
  cols <- if (exists('paletteCustomize', envir = .GlobalEnv)) {
    suppressWarnings(tryCatch(get('paletteCustomize', envir = .GlobalEnv)(levels_use, palette = palette),
                              error = function(e) NULL))
  } else NULL
  if (is.null(cols) || length(cols) != length(levels_use)) {
    cols <- grDevices::hcl.colors(max(3, length(levels_use)), 'Dark 3')[seq_along(levels_use)]
  }
  cols <- stats::setNames(as.character(cols), levels_use)
  custom <- unlist(custom)
  hit <- intersect(names(custom), levels_use)
  if (length(hit)) cols[hit] <- custom[hit]
  cols
}
