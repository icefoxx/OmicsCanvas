#!/usr/bin/env Rscript
# Metacell QC Plot: distributions of metacell size, purity, compactness and separation by group,
# with QC thresholds and the fraction of metacells failing each threshold.
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/metacell_qc_plot/plot.R --input metacells.csv --params params.json --output out_dir
#
# input_mode = metacells  one row per metacell with QC metric columns
# input_mode = cells      one row per cell (embedding, metacell id, cell type); metrics are computed

suppressPackageStartupMessages({
  library(optparse)
  library(jsonlite)
  library(ggplot2)
})

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

opt <- parse_args(OptionParser(option_list = list(
  make_option('--input', type = 'character'),
  make_option('--params', type = 'character'),
  make_option('--output', type = 'character')
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
unlink(file.path(out, c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'error.json',
                        'data_used.csv', 'qc_summary.csv')), force = TRUE)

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
choice <- function(key, options, default) {
  v <- chr(key, default)
  if (v %in% options) v else {
    log_msg(sprintf('%s = "%s" is not one of %s; using "%s"', key, v, paste(options, collapse = ', '), default))
    default
  }
}

read_table <- function(path) {
  if (is.null(path) || !nzchar(path) || !file.exists(path)) fail('Input file not found', path %||% '')
  ext <- tolower(tools::file_ext(path))
  if (ext %in% c('tsv', 'txt')) read.delim(path, check.names = FALSE, stringsAsFactors = FALSE)
  else read.csv(path, check.names = FALSE, stringsAsFactors = FALSE)
}

find_column <- function(df, key, defaults = character(), required = TRUE) {
  wanted <- c(chr(key, ''), defaults)
  wanted <- wanted[nzchar(wanted)]
  hit <- match(tolower(wanted), tolower(colnames(df)))
  hit <- hit[!is.na(hit)]
  if (length(hit)) return(colnames(df)[hit[1]])
  if (required) fail(sprintf('Column for %s not found', key), paste(wanted, collapse = ', '),
                     sprintf('Set %s to one of: %s', key, paste(colnames(df), collapse = ', ')))
  NULL
}

majority <- function(v, f) {
  tab <- table(f, v)
  colnames(tab)[apply(tab, 1, which.max)]
}

# ---- metrics from a cell table ----
metrics_from_cells <- function(df) {
  mc_col <- find_column(df, 'metacell_column', c('metacell', 'metacell_id', 'SuperCell_id', 'SEACells_id', 'Metacell_id'))
  dims <- chr_vec('feature_columns')
  if (length(dims)) {
    miss <- setdiff(dims, colnames(df))
    if (length(miss)) fail('feature_columns not found', paste(miss, collapse = ', '),
                           sprintf('Use embedding columns such as: %s', paste(colnames(df), collapse = ', ')))
  } else {
    pairs <- list(c('UMAP_1', 'UMAP_2'), c('umap_1', 'umap_2'), c('dim1', 'dim2'), c('x', 'y'))
    hit <- Filter(function(p) all(p %in% colnames(df)), pairs)
    if (!length(hit)) fail('No embedding columns for compactness and separation', '',
                           'Set feature_columns to the embedding or PCA columns of the cells.')
    dims <- hit[[1]]
  }
  emb <- as.matrix(as.data.frame(lapply(df[dims], function(v) suppressWarnings(as.numeric(v)))))
  ok <- stats::complete.cases(emb) & !is.na(df[[mc_col]]) & nzchar(as.character(df[[mc_col]]))
  if (sum(!ok)) log_msg(sprintf('Dropped %d cells without metacell id or numeric %s', sum(!ok), paste(dims, collapse = '/')))
  df <- df[ok, , drop = FALSE]
  emb <- emb[ok, , drop = FALSE]
  if (!nrow(df)) fail('No usable cells', '', 'Cells need a metacell id and numeric embedding columns.')
  ids <- unique(as.character(df[[mc_col]]))
  f <- factor(as.character(df[[mc_col]]), levels = ids)
  size <- as.numeric(table(f))
  cent <- do.call(cbind, lapply(seq_len(ncol(emb)), function(j) as.numeric(tapply(emb[, j], f, mean))))
  d_cell <- sqrt(rowSums((emb - cent[as.integer(f), , drop = FALSE])^2))
  m <- data.frame(metacell = ids, size = size, compactness = as.numeric(tapply(d_cell, f, mean)), stringsAsFactors = FALSE)
  ann_col <- find_column(df, 'annotation_column', c('cell_type', 'celltype', 'cluster'), required = FALSE)
  if (!is.null(ann_col)) {
    tab <- table(f, as.character(df[[ann_col]]))
    m$purity <- as.numeric(apply(tab, 1, max) / rowSums(tab))
    m[[ann_col]] <- colnames(tab)[apply(tab, 1, which.max)]
  } else {
    log_msg('No annotation_column: purity is not computed')
  }
  for (k in setdiff(colnames(df), c(mc_col, dims, ann_col))) {
    v <- df[[k]]
    if (!is.numeric(v) && length(unique(v)) < nrow(df)) m[[k]] <- majority(as.character(v), f)
  }
  # Separation: distance to the nearest other centroid within the same x group (e.g. sample).
  grp_col <- find_column(df, 'group_column', c('sample', 'orig.ident', 'condition', 'group'), required = FALSE)
  block <- if (is.null(grp_col)) rep('all', length(ids)) else m[[grp_col]]
  dist_all <- as.matrix(stats::dist(cent))
  diag(dist_all) <- Inf
  m$separation <- vapply(seq_along(ids), function(i) {
    same <- which(block == block[i])
    v <- dist_all[i, same]
    if (all(!is.finite(v))) NA_real_ else min(v)
  }, numeric(1))
  log_msg(sprintf('Computed size, %scompactness and separation for %d metacells from %d cells (dims: %s)',
                  if (is.null(ann_col)) '' else 'purity, ', nrow(m), nrow(df), paste(dims, collapse = ', ')))
  list(table = m, dims = dims, annotation = ann_col)
}

main <- function() {
  df <- read_table(opt$input)
  mode <- choice('input_mode', c('auto', 'metacells', 'cells'), 'auto')
  if (mode == 'auto') {
    mc_guess <- find_column(df, 'metacell_column', c('metacell', 'metacell_id', 'SuperCell_id', 'SEACells_id', 'Metacell_id'),
                            required = FALSE)
    mode <- if (!is.null(mc_guess) && anyDuplicated(df[[mc_guess]])) 'cells' else 'metacells'
    log_msg('input_mode auto -> ', mode)
  }
  dims <- NULL
  if (mode == 'cells') {
    res <- metrics_from_cells(df)
    df <- res$table
    dims <- res$dims
  }

  roles <- list(
    size = list(key = 'size_column', defaults = c('size', 'n_cells', 'SuperCell_size', 'SEACells_size', 'Metacell_size'),
                label = 'Cells per metacell', threshold = 'size_threshold', direction = 'min'),
    purity = list(key = 'purity_column', defaults = c('purity', 'SuperCell_purity', 'SEACells_purity', 'Metacell_purity'),
                  label = 'Purity', threshold = 'purity_threshold', direction = 'min'),
    compactness = list(key = 'compactness_column', defaults = c('compactness'), label = 'Compactness\n(lower = tighter)',
                       threshold = 'compactness_threshold', direction = 'max'),
    separation = list(key = 'separation_column', defaults = c('separation'), label = 'Separation\n(higher = more distinct)',
                      threshold = 'separation_threshold', direction = 'min')
  )
  thr_default <- c(size = 0, purity = 0.8, compactness = 0, separation = 0)
  metrics <- list()
  for (r in names(roles)) {
    col <- if (mode == 'cells') (if (r %in% colnames(df)) r else NULL) else find_column(df, roles[[r]]$key, roles[[r]]$defaults, required = FALSE)
    if (!is.null(col)) {
      metrics[[length(metrics) + 1]] <- list(column = col, label = roles[[r]]$label,
                                             threshold = num(roles[[r]]$threshold, thr_default[[r]]),
                                             direction = roles[[r]]$direction)
    }
  }
  for (col in chr_vec('value_columns')) {
    if (!col %in% colnames(df)) fail('value_columns entry not found', col,
                                     sprintf('Use numeric columns such as: %s', paste(colnames(df), collapse = ', ')))
    if (!col %in% vapply(metrics, `[[`, '', 'column')) metrics[[length(metrics) + 1]] <- list(column = col, label = col, threshold = 0, direction = 'min')
  }
  metrics_keep <- chr_vec('metrics_show')
  if (length(metrics_keep)) {
    metrics <- Filter(function(m) m$column %in% metrics_keep || m$label %in% metrics_keep ||
                        any(startsWith(tolower(gsub("\n", " ", m$label)), tolower(metrics_keep))), metrics)
  }
  if (!length(metrics)) fail('No QC metric columns found', paste(colnames(df), collapse = ', '),
                             'Map size_column / purity_column / compactness_column / separation_column, or list value_columns.')

  group_col <- find_column(df, 'group_column', c('sample', 'orig.ident', 'condition', 'group'), required = FALSE)
  split_col <- find_column(df, 'split_column', character(), required = FALSE)
  grp <- if (is.null(group_col)) rep('All metacells', nrow(df)) else as.character(df[[group_col]])
  spl <- if (is.null(split_col)) rep('', nrow(df)) else as.character(df[[split_col]])
  include <- chr_vec('groups_include'); exclude <- chr_vec('groups_exclude')
  keep <- rep(TRUE, nrow(df))
  if (length(include)) keep <- keep & grp %in% include
  if (length(exclude)) keep <- keep & !grp %in% exclude
  if (!any(keep)) fail('No metacells left after group filtering', '', 'Check groups_include / groups_exclude.')
  df <- df[keep, , drop = FALSE]; grp <- grp[keep]; spl <- spl[keep]
  levels_use <- unique(c(intersect(chr_vec('group_order'), grp), sort(unique(grp))))

  long <- do.call(rbind, lapply(metrics, function(m) {
    v <- suppressWarnings(as.numeric(df[[m$column]]))
    data.frame(group = grp, split = spl, metric = m$label, value = v, stringsAsFactors = FALSE)
  }))
  dropped <- sum(!is.finite(long$value))
  if (dropped) log_msg(sprintf('Dropped %d non-numeric metric values', dropped))
  long <- long[is.finite(long$value), , drop = FALSE]
  if (!nrow(long)) fail('No numeric metric values', '', 'QC metric columns must be numeric.')
  metric_levels <- vapply(metrics, `[[`, '', 'label')
  long$metric <- factor(long$metric, levels = metric_levels)
  long$group <- factor(long$group, levels = levels_use)
  split_levels <- unique(spl)
  long$split <- factor(long$split, levels = sort(split_levels))
  write.csv(long, file.path(out, 'data_used.csv'), row.names = FALSE)

  # ---- thresholds and fraction failing per group/metric ----
  thr <- do.call(rbind, lapply(metrics, function(m) {
    if (!is.finite(m$threshold) || m$threshold <= 0) return(NULL)
    data.frame(metric = m$label, threshold = m$threshold, direction = m$direction, stringsAsFactors = FALSE)
  }))
  summ <- NULL
  if (!is.null(thr) && nrow(thr)) {
    thr$metric <- factor(thr$metric, levels = metric_levels)
    summ <- do.call(rbind, lapply(seq_len(nrow(thr)), function(i) {
      d <- long[long$metric == thr$metric[i], , drop = FALSE]
      fail_v <- if (thr$direction[i] == 'min') d$value < thr$threshold[i] else d$value > thr$threshold[i]
      a <- stats::aggregate(list(fail = fail_v), list(group = d$group, split = d$split), mean)
      a$n <- stats::aggregate(list(n = fail_v), list(group = d$group, split = d$split), length)$n
      a$metric <- thr$metric[i]
      a$threshold <- thr$threshold[i]
      a$direction <- thr$direction[i]
      a
    }))
    write.csv(summ, file.path(out, 'qc_summary.csv'), row.names = FALSE)
  }

  plot_type <- choice('plot_type', c('box', 'violin', 'histogram'), 'box')
  color_by <- choice('color_by', c('none', 'group', 'split'), if (is.null(split_col)) 'none' else 'split')
  if (color_by == 'split' && is.null(split_col)) color_by <- 'none'
  fill_var <- switch(color_by, none = NULL, group = 'group', split = 'split')
  fill_levels <- if (is.null(fill_var)) character() else levels(long[[fill_var]])
  pal <- chr('palette', 'Set 2')
  cols <- tryCatch(grDevices::hcl.colors(max(3, length(fill_levels)), pal),
                   error = function(e) grDevices::hcl.colors(max(3, length(fill_levels)), 'Set 2'))[seq_along(fill_levels)]
  names(cols) <- fill_levels
  custom <- unlist(param('group_colors', list()))
  hit <- intersect(names(custom), fill_levels)
  if (length(hit)) cols[hit] <- custom[hit]
  box_fill <- chr('box_fill', '#E5E5E5')
  thr_col <- chr('threshold_color', '#D7263D')
  base_size <- num('base_size', 11)
  dodge_w <- 0.8
  strip_wrap <- max(8, round(num('width', 9) / min(length(metrics), num('facet_ncol', 4)) * 72 / (base_size * 0.9 * 0.75)) - 4)

  if (plot_type == 'histogram') {
    bins <- max(5, round(num('bins', 20)))
    p <- ggplot(long, aes(x = .data$value))
    if (is.null(fill_var)) {
      p <- p + geom_histogram(bins = bins, fill = box_fill, colour = '#4D4D4D', linewidth = 0.25)
    } else {
      p <- p + geom_histogram(aes(fill = .data[[fill_var]]), bins = bins, colour = 'white', linewidth = 0.15,
                              position = 'stack')
    }
    p <- p + facet_wrap(~metric, scales = 'free', labeller = label_wrap_gen(width = strip_wrap), ncol = max(1, round(num('facet_ncol', 4)))) +
      labs(x = NULL, y = 'Metacells')
    if (!is.null(thr)) p <- p + geom_vline(data = thr, aes(xintercept = .data$threshold), colour = thr_col,
                                           linetype = 'dashed', linewidth = 0.5)
  } else {
    xpos <- if (is.null(split_col)) NULL else 'split'
    p <- ggplot(long, aes(x = .data$group, y = .data$value))
    dodge <- position_dodge(width = dodge_w, preserve = 'single')
    fill_aes <- if (is.null(fill_var)) NULL else aes(fill = .data[[fill_var]])
    grp_aes <- if (is.null(xpos)) aes(group = .data$group) else aes(group = interaction(.data$group, .data$split))
    if (plot_type == 'violin') {
      vargs <- list(mapping = utils::modifyList(grp_aes, fill_aes %||% aes()), position = dodge, width = dodge_w * 0.95,
                    linewidth = 0.3, scale = 'width', trim = TRUE, colour = '#4D4D4D')
      if (is.null(fill_var)) vargs$fill <- box_fill
      p <- p + do.call(geom_violin, vargs)
      p <- p + geom_boxplot(mapping = grp_aes, position = dodge, width = 0.12, outlier.shape = NA, fill = 'white',
                            linewidth = 0.25, colour = '#333333')
    } else {
      bargs <- list(mapping = utils::modifyList(grp_aes, fill_aes %||% aes()), position = dodge, width = dodge_w * 0.75,
                    outlier.shape = NA, linewidth = 0.3, colour = '#333333')
      if (is.null(fill_var)) bargs$fill <- box_fill
      p <- p + do.call(geom_boxplot, bargs)
    }
    if (flag('points_show', TRUE)) {
      # Deterministic jitter: spread points evenly by rank inside each box (no RNG).
      long$jit <- stats::ave(seq_len(nrow(long)), long$metric, long$group, long$split,
                             FUN = function(i) ((seq_along(i) * 0.618034) %% 1) - 0.5)
      nsplit <- if (is.null(xpos)) 1 else length(levels(long$split))
      slot_w <- dodge_w / nsplit
      off <- if (is.null(xpos)) 0 else (as.integer(long$split) - (nsplit + 1) / 2) * slot_w
      long$xj <- as.integer(long$group) + off + long$jit * slot_w * 0.5
      p <- p + geom_point(data = long, aes(x = .data$xj, y = .data$value), inherit.aes = FALSE,
                          size = num('point_size', 0.8), alpha = num('point_alpha', 0.6), colour = '#333333', stroke = 0)
    }
    if (!is.null(thr)) p <- p + geom_hline(data = thr, aes(yintercept = .data$threshold), colour = thr_col,
                                           linetype = 'dashed', linewidth = 0.5)
    if (!is.null(summ) && flag('threshold_fraction_show', TRUE)) {
      top <- stats::aggregate(list(top = long$value), list(metric = long$metric), max)
      rng <- stats::aggregate(list(r = long$value), list(metric = long$metric), function(v) diff(range(v)))
      lab <- merge(summ, merge(top, rng), by = 'metric')
      lab$y <- lab$top + pmax(lab$r, 1e-9) * 0.1
      nsplit <- if (is.null(xpos)) 1 else length(levels(long$split))
      lab$x <- as.integer(factor(lab$group, levels = levels_use)) +
        if (is.null(xpos)) 0 else (as.integer(factor(lab$split, levels = levels(long$split))) - (nsplit + 1) / 2) * dodge_w / nsplit
      lab$label <- sprintf('%.0f%%', 100 * lab$fail)
      # Many boxes per panel: turn the labels upright so they do not run into each other.
      upright <- length(levels_use) * nsplit > 6
      p <- p + geom_text(data = lab, aes(x = .data$x, y = .data$y, label = .data$label), inherit.aes = FALSE,
                         size = num('label_size', 2.6), colour = thr_col, angle = if (upright) 90 else 0,
                         hjust = if (upright) 0 else 0.5, vjust = if (upright) 0.5 else 0)
      p <- p + scale_y_continuous(expand = expansion(mult = c(0.05, if (upright) 0.2 else 0.12)))
    }
    p <- p + facet_wrap(~metric, scales = 'free_y', labeller = label_wrap_gen(width = strip_wrap), ncol = max(1, round(num('facet_ncol', 4)))) +
      labs(x = or_auto(chr('xlab'), ''), y = NULL)
  }
  if (!is.null(fill_var)) {
    p <- p + scale_fill_manual(values = cols, name = or_auto(chr('legend_title'), if (fill_var == 'split') split_col else group_col %||% ''))
  }
  n_metacells <- nrow(df)
  sub_auto <- if (!is.null(summ) && plot_type == 'histogram') {
    paste0(n_metacells, ' metacells; dashed line = threshold')
  } else if (!is.null(summ) && flag('threshold_fraction_show', TRUE)) {
    paste0(n_metacells, ' metacells; dashed line = threshold, % = metacells failing it',
           if (!is.null(dims)) paste0('; distances in ', paste(dims, collapse = '/')) else '')
  } else paste0(n_metacells, ' metacells')
  title_txt <- chr('title', '')
  sub_txt <- or_auto(chr('subtitle'), sub_auto)
  angle <- num('x_axis_text_angle', 45)
  p <- p + labs(title = if (nzchar(title_txt)) title_txt else NULL, subtitle = sub_txt) +
    { if (nzchar(chr('ylab'))) labs(y = chr('ylab')) else NULL } +
    theme_classic(base_size = base_size, base_family = chr('font_family', 'sans')) +
    theme(strip.background = element_blank(), strip.text = element_text(face = 'bold', size = base_size * 0.9),
          plot.subtitle = element_text(size = base_size * 0.8, colour = '#4D4D4D'),
          plot.title.position = 'plot',
          legend.position = if (flag('legend_show', TRUE)) choice('legend_position', c('right', 'bottom', 'top', 'left'), 'right') else 'none',
          legend.text = element_text(size = num('legend_text_size', 9)),
          axis.text.x = if (plot_type == 'histogram') element_text() else
            element_text(angle = angle, hjust = if (angle > 0) 1 else 0.5, vjust = if (angle > 0) 1 else 0.5))

  source(file.path(repo_root, 'R', 'runtime', 'omicscanvas_theme.R'), local = TRUE)
  p <- omicscanvas_apply_theme(p, params, only = c('title_size', 'axis_label_size', 'panel_border_show', 'grid_show'))

  width <- num('width', 9)
  height <- num('height', 4.2)
  dpi <- num('dpi', 300)
  ggsave(file.path(out, 'result.svg'), p, width = width, height = height)
  ggsave(file.path(out, 'result.pdf'), p, width = width, height = height, device = grDevices::cairo_pdf)
  ggsave(file.path(out, 'result.png'), p, width = width, height = height, dpi = dpi, device = ragg::agg_png)

  figure <- list(
    plugin = 'metacell_qc_plot',
    version = '1.0.0',
    data = list(rows = n_metacells, dropped_values = dropped, input_mode = mode,
                mapping = list(group = group_col %||% NA, split = split_col %||% NA,
                               metrics = vapply(metrics, `[[`, '', 'column')),
                groups = levels_use, embedding_dims = dims),
    thresholds = if (is.null(thr)) list() else lapply(seq_len(nrow(thr)), function(i)
      list(metric = as.character(thr$metric[i]), value = thr$threshold[i], fails_when = if (thr$direction[i] == 'min') 'below' else 'above')),
    definitions = list(compactness = 'mean distance of member cells to the metacell centroid',
                       separation = 'distance to the nearest other metacell centroid in the same group'),
    layers = c(plot_type, if (plot_type != 'histogram' && flag('points_show', TRUE)) 'points', if (!is.null(thr)) 'thresholds'),
    export = list(width = width, height = height, dpi = dpi,
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv', if (!is.null(summ)) 'qc_summary.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', na = 'null'), file.path(out, 'figure.json'))
  log_msg(sprintf('Done: %d metacells, %d metrics, %s', n_metacells, length(metrics), plot_type))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
