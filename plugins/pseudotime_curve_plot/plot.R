#!/usr/bin/env Rscript
# Pseudotime Curve Plot — fitted expression curves of genes along pseudotime, per lineage,
# with optional cells, confidence bands, and facets by gene, lineage or gene module.
# Port of pseudotimeCurvePlot() (fitting: fitPseudotimeGenes()).
# Contract: docs/standards/01_plugin_contract.md.
#
#   Rscript plugins/pseudotime_curve_plot/plot.R --input cells.csv --params params.json --output out_dir \
#       [--fit fitted_curves.csv]
#
# Data preparation and fitting are shared with pseudotime_gene_heatmap
# (R/runtime/pseudotime_fit.R), so both plugins fit identically.

suppressPackageStartupMessages({
  library(optparse)
  library(jsonlite)
  library(ggplot2)
})

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

opt <- parse_args(OptionParser(option_list = list(
  make_option('--input', type = 'character'),
  make_option('--params', type = 'character'),
  make_option('--output', type = 'character'),
  make_option('--fit', type = 'character')
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
result_files <- c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'error.json', 'data_used.csv',
                  'points_used.csv', 'pseudotime_gene_stats.csv')
unlink(file.path(out, result_files), force = TRUE)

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
  writeLines(toJSON(list(error = message, detail = as.character(detail), suggestion = suggestion),
                    auto_unbox = TRUE, pretty = TRUE), file.path(out, 'error.json'))
  unlink(file.path(out, setdiff(result_files, 'error.json')), force = TRUE)
  log_msg('ERROR: ', message, ' ', detail)
  quit(save = 'no', status = 1)
}

# ---- parameters: always params[['key']] ----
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
  v <- trimws(as.character(unlist(param(key), use.names = FALSE)))
  v[nzchar(v)]
}

read_table <- function(path, what = 'Input') {
  if (is.null(path) || !file.exists(path)) fail(paste(what, 'file not found'), path %||% '')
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

shared_helper <- file.path(repo_root, 'R', 'runtime', 'pseudotime_fit.R')
if (!file.exists(shared_helper)) {
  fail('Shared pseudotime helper not found', 'R/runtime/pseudotime_fit.R',
       'Install the pseudotime_gene_heatmap plugin next to this one; both share the fitting code.')
}
source(shared_helper, local = TRUE)

main <- function() {
  pt_load_palettes()
  df <- read_table(opt$input)
  mode <- pt_input_mode(df)
  if (!mode %in% c('wide', 'long', 'fitted')) fail('Unknown input_mode', mode, 'Use auto, wide, long or fitted.')
  log_msg('Input mode: ', mode, ' (', nrow(df), ' rows)')
  facet_by <- chr('facet_by', 'gene')
  if (!facet_by %in% c('gene', 'lineage', 'module')) fail('Unknown facet_by', facet_by, 'Use gene, lineage or module.')
  group_col <- NULL
  long <- NULL
  fit_source <- 'plugin'
  if (mode == 'fitted') {
    fitted <- pt_read_fitted(df)
    curves <- pt_resample(fitted$curves, max(10, round(num('n_bins', 100))))
    stats <- fitted$stats
    lineages <- fitted$lineages
    mapping <- fitted$mapping
    fit_source <- 'input table'
  } else {
    group_col <- find_column(df, 'group_column', character(), required = FALSE)
    if (nzchar(chr('group_column', '')) && is.null(group_col)) {
      fail('Column for group_column not found', chr('group_column', ''),
           sprintf('Set group_column to one of: %s', paste(colnames(df), collapse = ', ')))
    }
    cd <- pt_read_cells(df, mode, group_col %||% character())
    long <- cd$long
    lineages <- cd$lineages
    mapping <- c(cd$mapping, list(group = group_col %||% NA))
    if (!is.null(opt$fit) && nzchar(opt$fit)) {
      fitted <- pt_read_fitted(read_table(opt$fit, 'Fitted curve'))
      lineages <- intersect(lineages, fitted$lineages)
      if (!length(lineages)) fail('No lineage is shared by the cell table and the fitted table',
                                  paste(fitted$lineages, collapse = ', '),
                                  'Use the same lineage names (or pseudotime column names) in both tables.')
      curves <- pt_resample(fitted$curves[fitted$curves$lineage %in% lineages, ], max(10, round(num('n_bins', 100))))
      stats <- fitted$stats[fitted$stats$lineage %in% lineages, ]
      fit_source <- 'fit table'
    } else {
      want <- chr_vec('features_include')
      # Fit only the requested genes when a list is given (fast); otherwise all to rank them.
      genes_fit <- if (length(want)) intersect(want, cd$genes) else cd$genes
      if (!length(genes_fit)) fail('None of features_include is in the input', paste(want, collapse = ', '),
                                   'Use gene names from the input columns or the gene column.')
      fit <- pt_fit(long, genes_fit, lineages)
      curves <- fit$curves
      stats <- fit$stats
      lineages <- intersect(lineages, unique(curves$lineage))
    }
  }

  # ---- genes ----
  top_n <- max(1, round(num('top_n', 6)))
  padj_cutoff <- num('padj_cutoff', 0.05)
  genes <- pt_select_genes(stats, lineages, top_n, padj_cutoff)
  if (!length(chr_vec('features_include'))) {
    score <- pt_gene_score(stats[stats$gene %in% genes, ])
    genes <- utils::head(genes[order(-score[genes])], top_n)
  }
  if (!length(genes)) fail('No gene to draw', 'No gene passes padj_cutoff on every lineage, or features_include is empty.',
                           'Raise padj_cutoff or list genes in features_include.')
  log_msg(sprintf('Drawing %d gene(s) on %d lineage(s): %s', length(genes), length(lineages), paste(genes, collapse = ', ')))

  # ---- curves and bands ----
  lines <- curves[curves$gene %in% genes & curves$lineage %in% lineages, , drop = FALSE]
  nonneg <- all(lines$fit >= 0) && (is.null(long) || all(long$value >= 0))
  level <- min(0.999, max(0.5, num('confidence_level', 0.95)))
  z <- stats::qnorm(1 - (1 - level) / 2)
  lines$lower <- lines$fit - z * lines$se
  lines$upper <- lines$fit + z * lines$se
  if (nonneg) lines$lower <- pmax(lines$lower, 0)
  lines$gene <- factor(lines$gene, levels = genes)
  lines$lineage <- factor(lines$lineage, levels = lineages)

  # ---- module mode: scaled curves clustered into modules ----
  module_info <- NULL
  if (facet_by == 'module') {
    wide <- do.call(cbind, lapply(lineages, function(l) {
      d <- pt_resample(curves[curves$lineage == l & curves$gene %in% genes, ], 100)
      m <- matrix(NA_real_, length(genes), 100, dimnames = list(genes, NULL))
      m[cbind(match(d$gene, genes), d$bin)] <- d$fit
      m
    }))
    wide[!is.finite(wide)] <- 0
    if (length(genes) < 3) fail('facet_by = module needs at least 3 genes', paste(genes, collapse = ', '),
                                'Raise top_n or list more genes in features_include.')
    sc <- pt_scale_rows(wide, 'zscore')
    mods <- pt_modules(sc, 'kmeans', num('n_modules', 4))
    module <- mods$module
    mu <- tapply(lines$fit, list(lines$gene), mean)
    sdv <- tapply(lines$fit, list(lines$gene), stats::sd)
    g <- as.character(lines$gene)
    lines$fit <- (lines$fit - mu[g]) / ifelse(sdv[g] > 0, sdv[g], 1)
    n_per <- table(module)
    lab <- paste0(names(n_per), ' (', as.integer(n_per), ' genes)')
    lines$facet <- factor(lab[match(as.character(module[g]), names(n_per))], levels = lab)
    module_info <- data.frame(gene = names(module), module = as.character(module), stringsAsFactors = FALSE)
  } else if (facet_by == 'gene') {
    lines$facet <- lines$gene
  } else {
    lines$facet <- lines$lineage
  }
  colour_by <- if (facet_by == 'lineage') 'gene' else 'lineage'
  line_levels <- levels(lines[[colour_by]])
  line_cols <- pt_palette(line_levels, chr('line_palette', 'Dark2'), param('line_colors', list()))

  # ---- cells ----
  pts <- NULL
  if (flag('point_show', TRUE) && !is.null(long) && facet_by != 'module') {
    pts <- long[long$gene %in% genes & long$lineage %in% lineages, , drop = FALSE]
    cap_q <- num('value_cap_quantile', 0.995)
    if (cap_q < 1 && nrow(pts)) {
      cap <- stats::quantile(pts$value, cap_q, na.rm = TRUE)
      n_cap <- sum(pts$value > cap)
      pts$value <- pmin(pts$value, cap)
      if (n_cap) log_msg(sprintf('Capped %d cell values above the %.3f quantile (%.3g)', n_cap, cap_q, cap))
    }
    pts$gene <- factor(pts$gene, levels = genes)
    pts$lineage <- factor(pts$lineage, levels = lineages)
    pts$facet <- if (facet_by == 'gene') pts$gene else pts$lineage
  } else if (flag('point_show', TRUE)) {
    log_msg(if (is.null(long)) 'point_show: a fitted table has no cells; no points drawn'
            else 'point_show: cells are not drawn with facet_by = module (curves are z-scored)')
  }

  # ---- plot ----
  base <- num('base_size', 11)
  p <- ggplot()
  legend_order <- 1
  if (!is.null(pts) && nrow(pts)) {
    if (!is.null(group_col)) {
      gv <- pts[[group_col]]
      ok <- !is.na(gv) & nzchar(gv)
      med <- tapply(pts$pseudotime[ok], gv[ok], stats::median)
      glv <- names(sort(med))
      pts$group <- factor(gv, levels = glv)
      gcols <- pt_palette(glv, chr('palette', 'Spectral'), param('group_colors', list()))
      p <- p + geom_point(data = pts, aes(x = .data$pseudotime, y = .data$value, fill = .data$group),
                          shape = 21, colour = 'transparent', stroke = 0, size = num('point_size', 0.6), alpha = num('point_alpha', 0.6)) +
        scale_fill_manual(name = group_col, values = gcols, na.value = 'grey80',
                          guide = guide_legend(order = 1, override.aes = list(size = 3, alpha = 1))) +
        ggnewscale::new_scale_fill()
      legend_order <- 2
    } else {
      p <- p + geom_point(data = pts, aes(x = .data$pseudotime, y = .data$value),
                          colour = chr('point_color', '#BFBFBF'), size = num('point_size', 0.6),
                          alpha = num('point_alpha', 0.6), stroke = 0)
    }
  }
  has_se <- any(is.finite(lines$se))
  band <- flag('band_show', TRUE) && has_se && facet_by != 'module'
  if (flag('band_show', TRUE) && !has_se) log_msg('band_show: no standard errors available; no band drawn')
  if (band) {
    p <- p + geom_ribbon(data = lines, aes(x = .data$pseudotime, ymin = .data$lower, ymax = .data$upper,
                                           fill = .data[[colour_by]], group = interaction(.data$gene, .data$lineage)),
                         alpha = num('band_alpha', 0.25), colour = NA) +
      scale_fill_manual(values = line_cols, guide = 'none')
  }
  lw <- num('line_width', 0.8)
  if (facet_by == 'module') {
    mean_lines <- stats::aggregate(fit ~ facet + lineage + bin, data = transform(lines, bin = ave(pseudotime, gene, lineage, FUN = seq_along)), FUN = mean)
    mean_t <- stats::aggregate(pseudotime ~ facet + lineage + bin, data = transform(lines, bin = ave(pseudotime, gene, lineage, FUN = seq_along)), FUN = mean)
    mean_lines$pseudotime <- mean_t$pseudotime[match(paste(mean_lines$facet, mean_lines$lineage, mean_lines$bin),
                                                     paste(mean_t$facet, mean_t$lineage, mean_t$bin))]
    p <- p + geom_line(data = lines, aes(x = .data$pseudotime, y = .data$fit, colour = .data$lineage,
                                         group = interaction(.data$gene, .data$lineage)),
                       linewidth = lw * 0.5, alpha = num('module_line_alpha', 0.3)) +
      geom_line(data = mean_lines, aes(x = .data$pseudotime, y = .data$fit, group = .data$lineage),
                colour = 'white', linewidth = lw * 2.4) +
      geom_line(data = mean_lines, aes(x = .data$pseudotime, y = .data$fit, colour = .data$lineage), linewidth = lw * 1.6)
  } else {
    p <- p + geom_line(data = lines, aes(x = .data$pseudotime, y = .data$fit, group = interaction(.data$gene, .data$lineage)),
                       colour = 'white', linewidth = lw + 0.5) +
      geom_line(data = lines, aes(x = .data$pseudotime, y = .data$fit, colour = .data[[colour_by]],
                                  group = interaction(.data$gene, .data$lineage)), linewidth = lw)
  }
  line_title <- or_auto(chr('legend_title', ''), if (colour_by == 'gene') 'Gene' else 'Lineage')
  p <- p + scale_colour_manual(name = line_title, values = line_cols,
                               guide = guide_legend(order = legend_order, override.aes = list(linewidth = 1.2, alpha = 1)))
  ncol <- round(num('facet_ncol', 0))
  scales <- chr('facet_scales', 'free')
  if (facet_by == 'module' && scales %in% c('free', 'free_y')) scales <- if (scales == 'free') 'free_x' else 'fixed'
  p <- p + facet_wrap(~facet, ncol = if (ncol > 0) ncol else NULL, scales = scales) +
    scale_x_continuous(breaks = scales::breaks_pretty(n = 4))
  ylab_auto <- if (facet_by == 'module') 'Scaled expression (z-score)' else 'Expression'
  p <- p + labs(title = chr('title', ''), subtitle = chr('subtitle', ''), x = or_auto(chr('xlab', ''), 'Pseudotime'),
                y = or_auto(chr('ylab', ''), ylab_auto)) +
    theme_classic(base_size = base, base_family = chr('font_family', 'sans')) +
    theme(strip.background = element_rect(fill = '#F2F2F2', colour = NA),
          strip.text = element_text(face = if (facet_by == 'gene') 'italic' else 'bold', size = num('facet_text_x_size', 10)),
          plot.title = element_text(size = num('title_size', 13)),
          axis.title = element_text(size = num('axis_label_size', 11)),
          legend.title = element_text(size = num('legend_title_size', 11)),
          legend.text = element_text(size = num('legend_text_size', 9)),
          legend.position = if (flag('legend_show', TRUE)) chr('legend_position', 'right') else 'none',
          legend.key.height = unit(0.9, 'lines'),
          plot.title.position = 'plot')
  if (flag('panel_border_show', TRUE)) {
    p <- p + theme(panel.border = element_rect(colour = '#333333', fill = NA, linewidth = 0.5),
                   axis.line = element_blank())
  }
  if (colour_by == 'gene') p <- p + theme(legend.text = element_text(face = 'italic', size = num('legend_text_size', 9)))
  source(file.path(repo_root, 'R', 'runtime', 'omicscanvas_theme.R'), local = TRUE)
  p <- omicscanvas_apply_theme(p, params, only = c('grid_show'))

  width <- num('width', 8); height <- num('height', 5.5); dpi <- num('dpi', 300)
  ggsave(file.path(out, 'result.svg'), p, width = width, height = height)
  ggsave(file.path(out, 'result.pdf'), p, width = width, height = height, device = grDevices::cairo_pdf)
  ggsave(file.path(out, 'result.png'), p, width = width, height = height, dpi = dpi, device = ragg::agg_png, bg = 'white')

  used <- lines
  used$facet <- as.character(used$facet)
  if (!is.null(module_info)) used$module <- module_info$module[match(as.character(used$gene), module_info$gene)]
  write.csv(used, file.path(out, 'data_used.csv'), row.names = FALSE)
  if (!is.null(pts)) write.csv(pts[, setdiff(colnames(pts), 'facet')], file.path(out, 'points_used.csv'), row.names = FALSE)
  write.csv(stats, file.path(out, 'pseudotime_gene_stats.csv'), row.names = FALSE)

  figure <- list(
    plugin = 'pseudotime_curve_plot',
    version = '1.0.0',
    data = list(rows = nrow(df), input_mode = mode, genes = genes, lineages = lineages, mapping = mapping,
                cells_drawn = if (is.null(pts)) 0 else nrow(pts)),
    statistics = list(fit_source = fit_source, fit_method = if (fit_source == 'plugin') chr('fit_method', 'gam') else NA,
                      n_bins = num('n_bins', 100), spline_df = num('spline_df', 5), loess_span = num('loess_span', 0.75),
                      padj_cutoff = padj_cutoff, padj_method = 'BH within lineage', confidence_level = level,
                      band = if (band) 'fit +/- z * se (pointwise)' else NA,
                      modules = if (is.null(module_info)) NA else as.list(table(module_info$module))),
    facet_by = facet_by, colour_by = colour_by,
    layers = c(if (!is.null(pts)) 'cells', if (band) 'confidence_band', 'fitted_curve', if (facet_by == 'module') 'module_mean'),
    export = list(width = width, height = height, dpi = dpi,
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv',
                            if (!is.null(pts)) 'points_used.csv', 'pseudotime_gene_stats.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', na = 'null', digits = NA), file.path(out, 'figure.json'))
  log_msg(sprintf('Done: %d gene(s), %d lineage(s), facet_by = %s', length(genes), length(lineages), facet_by))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
