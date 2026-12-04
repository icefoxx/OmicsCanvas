#!/usr/bin/env Rscript
# Pseudotime Gene Heatmap — genes x pseudotime bins of fitted expression, split into gene
# modules, one panel per lineage, with cell-group bars, marked genes, callouts and module terms.
# Port of pseudotimeHeatmap() / drawPseudotimeHeatmap() (fitting: fitPseudotimeGenes()).
# Contract: docs/standards/01_plugin_contract.md.
#
#   Rscript plugins/pseudotime_gene_heatmap/plot.R --input cells.csv --params params.json --output out_dir \
#       [--fit fitted_curves.csv] [--gene_sets gene_sets.csv]

suppressPackageStartupMessages({
  library(optparse)
  library(jsonlite)
  library(grid)
})

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

opt <- parse_args(OptionParser(option_list = list(
  make_option('--input', type = 'character'),
  make_option('--params', type = 'character'),
  make_option('--output', type = 'character'),
  make_option('--fit', type = 'character'),
  make_option('--gene_sets', type = 'character')
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
result_files <- c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'error.json', 'data_used.csv',
                  'pseudotime_gene_modules.csv', 'pseudotime_gene_stats.csv', 'pseudotime_curves.csv',
                  'module_enrichment.csv')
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

source(file.path(repo_root, 'R', 'runtime', 'pseudotime_fit.R'), local = TRUE)

# ---- module term enrichment (one-sided hypergeometric test, BH within module) ----
module_enrichment <- function(modules, sets, universe) {
  res <- lapply(levels(modules), function(m) {
    genes <- names(modules)[modules == m]
    hits <- vapply(sets, function(s) sum(genes %in% s), numeric(1))
    size <- vapply(sets, function(s) sum(universe %in% s), numeric(1))
    pv <- stats::phyper(hits - 1, size, length(universe) - size, length(genes), lower.tail = FALSE)
    tab <- data.frame(module = m, term = names(sets), overlap = hits, set_size = size, module_size = length(genes),
                      p_val = pv, p_val_adj = stats::p.adjust(pv, 'BH'), stringsAsFactors = FALSE)
    tab <- tab[tab$overlap > 0, , drop = FALSE]
    tab[order(tab$p_val), , drop = FALSE]
  })
  res <- do.call(rbind, res)
  rownames(res) <- NULL
  res
}

read_gene_sets <- function(path) {
  gs <- read_table(path, 'Gene set')
  hit <- function(cands) { h <- match(cands, tolower(colnames(gs))); h <- h[!is.na(h)]; if (length(h)) colnames(gs)[h[1]] else NULL }
  term_col <- hit(c('term', 'gene_set', 'pathway', 'set'))
  gene_col <- hit(c('gene', 'feature', 'symbol'))
  if (is.null(term_col) || is.null(gene_col)) {
    fail('Gene set table needs term and gene columns', paste(colnames(gs), collapse = ', '),
         'Give the gene set table two columns named term and gene (one row per gene and set).')
  }
  split(as.character(gs[[gene_col]]), as.character(gs[[term_col]]))
}

# Legend breaks inside the range, with the (rounded) ends added so the bar spans the data.
nice_breaks <- function(r) {
  span <- diff(r)
  b <- pretty(r, 4)
  b <- b[b >= r[1] - 1e-9 & b <= r[2] + 1e-9]
  lo <- floor(r[1] * 10) / 10
  hi <- ceiling(r[2] * 10) / 10
  if (!length(b)) return(c(lo, hi))
  # An end far from the nearest break is added; a close one replaces that break.
  if (b[1] - r[1] > 0.3 * span) b <- c(lo, b) else if (b[1] - r[1] > 0.02 * span) b[1] <- lo
  n <- length(b)
  if (r[2] - b[n] > 0.3 * span) b <- c(b, hi) else if (r[2] - b[n] > 0.02 * span) b[n] <- hi
  unique(b)
}

# Width of text in inches at a font size (for the term column).
strwidth_in <- function(txt, size, family) {
  if (!length(txt)) return(0)
  # Measure on an off-screen device so no Rplots.pdf is written.
  if (grDevices::dev.cur() == 1) {
    grDevices::pdf(NULL)
    on.exit(grDevices::dev.off(), add = TRUE)
  }
  vapply(txt, function(z) convertWidth(grobWidth(textGrob(z, gp = gpar(fontsize = size, fontfamily = family))),
                                       'in', valueOnly = TRUE), numeric(1))
}

main <- function() {
  if (!requireNamespace('ComplexHeatmap', quietly = TRUE) || !requireNamespace('circlize', quietly = TRUE)) {
    fail('R packages ComplexHeatmap and circlize are required', '', 'Install ComplexHeatmap (Bioconductor) and circlize.')
  }
  pt_load_palettes()
  df <- read_table(opt$input)
  mode <- pt_input_mode(df)
  if (!mode %in% c('wide', 'long', 'fitted')) fail('Unknown input_mode', mode, 'Use auto, wide, long or fitted.')
  log_msg('Input mode: ', mode, ' (', nrow(df), ' rows)')
  ann_cols <- chr_vec('annotation_columns')
  n_bins <- max(10, round(num('n_bins', 100)))
  cells <- NULL
  fit_source <- 'plugin'
  if (mode == 'fitted') {
    if (length(ann_cols)) log_msg('annotation_columns need a per-cell table; a fitted table has no cells, bars skipped')
    ann_cols <- character()
    fitted <- pt_read_fitted(df)
    curves <- pt_resample(fitted$curves, n_bins)
    stats <- fitted$stats
    lineages <- fitted$lineages
    fit_source <- 'input table'
    mapping <- fitted$mapping
  } else {
    cd <- pt_read_cells(df, mode, ann_cols)
    cells <- cd$cells
    lineages <- cd$lineages
    mapping <- cd$mapping
    if (!is.null(opt$fit) && nzchar(opt$fit)) {
      fitted <- pt_read_fitted(read_table(opt$fit, 'Fitted curve'))
      lineages <- intersect(lineages, fitted$lineages)
      if (!length(lineages)) fail('No lineage is shared by the cell table and the fitted table',
                                  paste(fitted$lineages, collapse = ', '),
                                  'Use the same lineage names (or pseudotime column names) in both tables.')
      curves <- pt_resample(fitted$curves[fitted$curves$lineage %in% lineages, ], n_bins)
      stats <- fitted$stats[fitted$stats$lineage %in% lineages, ]
      fit_source <- 'fit table'
    } else {
      fit <- pt_fit(cd$long, cd$genes, lineages)
      curves <- fit$curves
      stats <- fit$stats
      lineages <- intersect(lineages, unique(curves$lineage))
    }
  }

  # ---- gene selection ----
  top_n <- max(2, round(num('top_n', 200)))
  padj_cutoff <- num('padj_cutoff', 0.05)
  genes <- pt_select_genes(stats, lineages, top_n, padj_cutoff)
  if (length(genes) < 2) {
    fail('Fewer than 2 genes pass on all lineages', sprintf('%d gene(s) selected', length(genes)),
         'Raise padj_cutoff or top_n, list genes in features_include, or fit fewer lineages.')
  }
  log_msg(sprintf('Selected %d genes (top_n = %d, padj_cutoff = %s)', length(genes), top_n, padj_cutoff))

  # ---- matrix: genes x (lineage bins), flipped lineages run late to early ----
  flip <- intersect(chr_vec('lineages_flip'), lineages)
  panels <- list(); grids <- list()
  for (lin in lineages) {
    d <- curves[curves$lineage == lin & curves$gene %in% genes, , drop = FALSE]
    m <- matrix(NA_real_, length(genes), n_bins, dimnames = list(genes, paste0(lin, '_bin', seq_len(n_bins))))
    m[cbind(match(d$gene, genes), d$bin)] <- d$fit
    grid_t <- tapply(d$pseudotime, d$bin, `[`, 1)[as.character(seq_len(n_bins))]
    if (lin %in% flip) {
      m <- m[, rev(seq_len(ncol(m))), drop = FALSE]
      grid_t <- rev(grid_t)
    }
    panels[[lin]] <- m
    grids[[lin]] <- as.numeric(grid_t)
  }
  raw <- do.call(cbind, panels)
  scale_method <- chr('scale_method', 'zscore')
  scaled <- pt_scale_rows(raw, scale_method)
  mods <- pt_modules(scaled, chr('module_method', 'kmeans'), num('n_modules', 6))
  module <- mods$module
  row_order <- order(module, mods$peak)

  # ---- colours ----
  heat_cols <- unlist(param('heatmap_colors', list('#2166AC', '#F7F7F7', '#B2182B')))
  if (length(heat_cols) < 2) heat_cols <- c('#2166AC', '#F7F7F7', '#B2182B')
  lim <- suppressWarnings(as.numeric(unlist(param('value_limits', list()))))
  if (length(lim) != 2 || any(!is.finite(lim)) || lim[1] >= lim[2]) {
    lim <- switch(scale_method, zscore = c(-2, 2), minmax = c(0, 1),
                  as.numeric(stats::quantile(scaled, c(0.01, 0.99), na.rm = TRUE)))
    if (lim[1] >= lim[2]) lim <- range(scaled) + c(-1e-6, 1e-6)
  }
  col_fun <- circlize::colorRamp2(seq(lim[1], lim[2], length.out = length(heat_cols)), heat_cols)
  pt_cols <- unlist(param('pseudotime_colors', list('#F6E8C3', '#01665E')))
  if (length(pt_cols) < 2) pt_cols <- c('#F6E8C3', '#01665E')
  all_t <- unlist(grids)
  pt_fun <- circlize::colorRamp2(seq(min(all_t), max(all_t), length.out = length(pt_cols)), pt_cols)
  ann_custom <- param('annotation_colors', list())
  ann_keys <- list()
  for (a in ann_cols) {
    vals <- cells[[a]]
    # Groups ordered by their median pseudotime, so the legend reads along the trajectory.
    ok <- !is.na(vals) & nzchar(vals)
    med <- tapply(cells$pseudotime[ok], vals[ok], stats::median)
    lv <- names(sort(med))
    custom <- if (is.list(ann_custom[[a]])) ann_custom[[a]] else ann_custom[vapply(ann_custom, function(v) !is.list(v), logical(1))]
    ann_keys[[a]] <- pt_palette(lv, chr('annotation_palette', 'Spectral'), custom)
  }

  # ---- fonts and sizes ----
  base <- num('base_size', 10)
  ff <- chr('font_family', 'sans')
  legend_show <- flag('legend_show', TRUE)
  legend_pos <- chr('legend_position', 'right')
  lgd_title_gp <- gpar(fontsize = num('legend_title_size', 9), fontface = 'bold')
  lgd_label_gp <- gpar(fontsize = num('legend_text_size', 8))
  value_title <- or_auto(chr('legend_title', ''), switch(scale_method, zscore = 'Z-score', minmax = 'Scaled\n(0-1)', 'Fitted\nexpression'))
  dir_legend <- if (legend_pos %in% c('top', 'bottom')) 'horizontal' else 'vertical'
  at_lim <- nice_breaks(lim)

  # ---- one heatmap per lineage ----
  ht_list <- NULL
  bar_used <- list()
  for (li in seq_along(lineages)) {
    lin <- lineages[li]
    tgrid <- grids[[lin]]
    anno <- list(Pseudotime = tgrid)
    anno_cols <- list(Pseudotime = pt_fun)
    if (length(ann_cols)) {
      cl <- cells[cells$lineage == lin, , drop = FALSE]
      brk <- seq(min(tgrid), max(tgrid), length.out = n_bins + 1)
      cell_bin <- findInterval(cl$pseudotime, brk, rightmost.closed = TRUE, all.inside = TRUE)
      bin_of_col <- findInterval(tgrid, brk, rightmost.closed = TRUE, all.inside = TRUE)
      for (a in ann_cols) {
        # Most frequent group among the cells of each pseudotime bin; empty bins take a neighbour.
        top <- tapply(cl[[a]], cell_bin, function(v) { v <- v[!is.na(v)]; if (!length(v)) NA else names(which.max(table(v))) })
        fill <- as.character(top[as.character(bin_of_col)])
        ok <- which(!is.na(fill))
        if (length(ok)) fill <- fill[ok[pmax(findInterval(seq_along(fill), ok), 1)]]
        anno[[a]] <- fill
        anno_cols[[a]] <- ann_keys[[a]]
        bar_used[[a]] <- unique(c(bar_used[[a]], fill))
      }
    }
    show_ann_legend <- legend_show & (li == 1)
    at_t <- nice_breaks(range(all_t))
    lgd_params <- list(Pseudotime = list(title = 'Pseudotime', direction = dir_legend, title_gp = lgd_title_gp,
                                         labels_gp = lgd_label_gp, at = at_t))
    for (a in ann_cols) {
      # Legend lists every group that appears in a bar of any lineage.
      used_lv <- names(ann_keys[[a]])[names(ann_keys[[a]]) %in% unlist(lapply(lineages, function(l) {
        cl <- cells[cells$lineage == l, , drop = FALSE]; unique(cl[[a]])
      }))]
      lgd_params[[a]] <- list(title = a, title_gp = lgd_title_gp, labels_gp = lgd_label_gp, at = used_lv,
                              nrow = if (dir_legend == 'horizontal') min(3, length(used_lv)) else NULL)
    }
    top_anno <- do.call(ComplexHeatmap::HeatmapAnnotation, c(anno, list(
      col = anno_cols, annotation_name_side = 'left', show_annotation_name = li == 1,
      annotation_name_gp = gpar(fontsize = base - 2), simple_anno_size = unit(num('annotation_height', 3), 'mm'),
      show_legend = rep(show_ann_legend, length(anno)), annotation_legend_param = lgd_params, gap = unit(1, 'mm')
    )))
    title <- if (lin %in% flip) paste0(lin, ' (late to early)') else lin
    ht <- ComplexHeatmap::Heatmap(
      scaled[, (li - 1) * n_bins + seq_len(n_bins), drop = FALSE],
      name = if (li == 1) value_title else paste0(value_title, ' ', lin),
      col = col_fun, cluster_rows = FALSE, cluster_columns = FALSE, row_order = row_order,
      row_split = module, row_gap = unit(1, 'mm'), cluster_row_slices = FALSE,
      show_row_names = flag('row_names_show', FALSE) && li == length(lineages),
      row_names_gp = gpar(fontsize = num('row_name_size', 6), fontface = 'italic'),
      show_column_names = FALSE, show_heatmap_legend = legend_show && li == 1,
      heatmap_legend_param = list(title = value_title, direction = dir_legend, title_gp = lgd_title_gp,
                                  labels_gp = lgd_label_gp, at = at_lim),
      column_title = title, column_title_gp = gpar(fontsize = base, fontface = 'bold'),
      row_title_gp = gpar(fontsize = base - 1, fontface = 'bold'), row_title_rot = 0,
      show_row_dend = FALSE, top_annotation = top_anno, use_raster = FALSE, border = FALSE
    )
    ht_list <- if (is.null(ht_list)) ht else ComplexHeatmap::add_heatmap(ht_list, ht, direction = 'horizontal')
  }

  # ---- marked genes (tick columns) ----
  marks <- param('feature_marks', list())
  marks_drawn <- character()
  for (mk in names(marks)) {
    set <- as.character(unlist(marks[[mk]]))
    if (!any(genes %in% set)) { log_msg('feature_marks ', mk, ': no selected gene is marked, column skipped'); next }
    flagv <- ifelse(genes %in% set, 'yes', 'no')
    ra <- ComplexHeatmap::rowAnnotation(
      mark = flagv, col = list(mark = c(yes = chr('mark_color', '#222222'), no = '#FFFFFF')), show_legend = FALSE,
      annotation_label = mk, annotation_name_gp = gpar(fontsize = base - 2), annotation_name_rot = 90,
      simple_anno_size = unit(2.5, 'mm'), gp = gpar(col = NA)
    )
    ht_list <- ComplexHeatmap::add_heatmap(ht_list, ra, direction = 'horizontal')
    marks_drawn <- c(marks_drawn, mk)
  }

  # ---- callout labels ----
  score <- pt_gene_score(stats[stats$gene %in% genes & stats$lineage %in% lineages, ])
  labels <- character()
  if (flag('label_show', TRUE) && flag('row_names_show', FALSE)) {
    log_msg('row_names_show prints every gene name; gene callouts (label_show) are not drawn')
  }
  if (flag('label_show', TRUE) && !flag('row_names_show', FALSE)) {
    labels <- chr_vec('selected_labels')
    if (!length(labels)) {
      n_lab <- max(0, round(num('label_top_n', 3)))
      labels <- unlist(lapply(split(names(module), module), function(g) utils::head(g[order(-score[g])], n_lab)), use.names = FALSE)
    }
    missing <- setdiff(labels, genes)
    if (length(missing)) log_msg('selected_labels not in the heatmap: ', paste(missing, collapse = ', '))
    labels <- intersect(labels, genes)
    if (length(labels)) {
      ra <- ComplexHeatmap::rowAnnotation(Genes = ComplexHeatmap::anno_mark(
        at = match(labels, genes), labels = labels, side = 'right',
        labels_gp = gpar(fontsize = num('label_size', 7), fontface = 'italic'),
        link_gp = gpar(lwd = 0.5, col = '#555555'), padding = unit(0.6, 'mm')), show_annotation_name = FALSE)
      ht_list <- ComplexHeatmap::add_heatmap(ht_list, ra, direction = 'horizontal')
    }
  }

  # ---- module terms ----
  enrich <- NULL
  terms_txt <- NULL
  if (!is.null(opt$gene_sets) && nzchar(opt$gene_sets)) {
    sets <- read_gene_sets(opt$gene_sets)
    universe <- unique(stats$gene)
    enrich <- module_enrichment(module, sets, universe)
    write.csv(enrich, file.path(out, 'module_enrichment.csv'), row.names = FALSE)
    n_terms <- max(1, round(num('terms_top_n', 3)))
    cut <- num('terms_padj_cutoff', 0.05)
    wrap <- max(10, round(num('terms_wrap_width', 34)))
    terms_txt <- vapply(levels(module), function(m) {
      t <- enrich[enrich$module == m & enrich$p_val_adj < cut, , drop = FALSE]
      t <- utils::head(t$term, n_terms)
      if (!length(t)) '' else paste(vapply(t, function(z) paste(strwrap(z, wrap), collapse = '\n'), ''), collapse = '\n')
    }, character(1))
    if (any(nzchar(terms_txt))) {
      tsize <- num('terms_size', 7)
      width_in <- max(strwidth_in(unlist(strsplit(terms_txt[nzchar(terms_txt)], '\n')), tsize, ff)) + 0.1
      ra <- ComplexHeatmap::rowAnnotation(Terms = ComplexHeatmap::anno_block(
        gp = gpar(fill = NA, col = NA), labels = terms_txt, labels_rot = 0, labels_just = 'left',
        labels_offset = unit(1, 'mm'), labels_gp = gpar(fontsize = tsize, col = '#333333'),
        width = unit(width_in, 'in')), show_annotation_name = FALSE)
      ht_list <- ComplexHeatmap::add_heatmap(ht_list, ra, direction = 'horizontal')
    } else {
      log_msg('No module term passes terms_padj_cutoff; no term column drawn')
    }
  }

  # ---- draw ----
  width <- num('width', 10); height <- num('height', 8); dpi <- num('dpi', 300)
  main_title <- chr('title', '')
  # ComplexHeatmap slightly underestimates legend label widths on the ragg/svglite devices;
  # reserve a little room so the longest label is never cut at the canvas edge.
  lgd_text <- c(unlist(lapply(ann_cols, function(a) names(ann_keys[[a]]))), ann_cols, 'Pseudotime',
                unlist(strsplit(value_title, '\n')))
  pad_right <- if (legend_show && legend_pos == 'right') {
    1 + 25.4 * 0.15 * max(strwidth_in(lgd_text, max(num('legend_text_size', 8), num('legend_title_size', 9)), ff))
  } else 0
  paint <- function() {
    grid.newpage()
    pushViewport(viewport(gp = gpar(fontfamily = ff)))
    ComplexHeatmap::draw(
      ht_list, newpage = FALSE, merge_legend = TRUE, heatmap_legend_side = legend_pos,
      annotation_legend_side = legend_pos, show_heatmap_legend = legend_show, show_annotation_legend = legend_show,
      column_title = if (nzchar(main_title)) main_title else character(0),
      column_title_gp = gpar(fontsize = num('title_size', 13), fontface = 'bold'),
      ht_gap = unit(num('panel_gap', 2), 'mm'), legend_gap = unit(8, 'mm'), padding = unit(c(3, 3, 3, 3 + pad_right), 'mm')
    )
    popViewport()
  }
  svglite::svglite(file.path(out, 'result.svg'), width = width, height = height)
  paint(); invisible(grDevices::dev.off())
  grDevices::cairo_pdf(file.path(out, 'result.pdf'), width = width, height = height, family = ff)
  paint(); invisible(grDevices::dev.off())
  ragg::agg_png(file.path(out, 'result.png'), width = width, height = height, units = 'in', res = dpi, background = 'white')
  paint(); invisible(grDevices::dev.off())

  # ---- tables ----
  ord_genes <- genes[row_order]
  used <- do.call(rbind, lapply(seq_along(lineages), function(li) {
    cols <- (li - 1) * n_bins + seq_len(n_bins)
    data.frame(gene = rep(genes, n_bins), module = rep(as.character(module), n_bins), lineage = lineages[li],
               column = rep(seq_len(n_bins), each = length(genes)),
               pseudotime = rep(grids[[lineages[li]]], each = length(genes)),
               fit = as.vector(raw[, cols]), value_scaled = as.vector(scaled[, cols]), stringsAsFactors = FALSE)
  }))
  used <- used[order(match(used$gene, ord_genes), match(used$lineage, lineages), used$column), ]
  write.csv(used, file.path(out, 'data_used.csv'), row.names = FALSE)
  peak_lin <- rep(lineages, each = n_bins)[mods$peak]
  peak_t <- unlist(grids, use.names = FALSE)[mods$peak]
  mod_tab <- data.frame(gene = genes, module = as.character(module), peak_lineage = peak_lin, peak_time = peak_t,
                        score = as.numeric(score[genes]), labelled = genes %in% labels, stringsAsFactors = FALSE)
  for (mk in names(marks)) mod_tab[[paste0('mark_', mk)]] <- genes %in% as.character(unlist(marks[[mk]]))
  mod_tab <- mod_tab[row_order, ]
  write.csv(mod_tab, file.path(out, 'pseudotime_gene_modules.csv'), row.names = FALSE)
  write.csv(stats, file.path(out, 'pseudotime_gene_stats.csv'), row.names = FALSE)
  write.csv(merge(curves, stats[, c('gene', 'lineage', 'p_val_adj', 'dev_expl')], by = c('gene', 'lineage'), sort = FALSE),
            file.path(out, 'pseudotime_curves.csv'), row.names = FALSE)

  figure <- list(
    plugin = 'pseudotime_gene_heatmap',
    version = '1.0.0',
    data = list(rows = nrow(df), input_mode = mode, genes = length(genes), lineages = lineages,
                mapping = mapping, annotation_columns = ann_cols),
    statistics = list(fit_source = fit_source, fit_method = if (fit_source == 'plugin') chr('fit_method', 'gam') else NA,
                      n_bins = n_bins, spline_df = num('spline_df', 5), loess_span = num('loess_span', 0.75),
                      padj_cutoff = padj_cutoff, padj_method = 'BH within lineage', top_n = top_n,
                      scale_method = scale_method, value_limits = lim, module_method = chr('module_method', 'kmeans'),
                      modules = as.list(table(module)),
                      enrichment = if (is.null(enrich)) NA else 'one-sided hypergeometric, BH within module'),
    layers = c('heatmap', 'pseudotime_bar', if (length(ann_cols)) 'group_bars', if (length(marks_drawn)) 'feature_marks',
               if (length(labels)) 'gene_callouts', if (!is.null(terms_txt) && any(nzchar(terms_txt))) 'module_terms'),
    flipped_lineages = flip,
    export = list(width = width, height = height, dpi = dpi,
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv', 'pseudotime_gene_modules.csv',
                            'pseudotime_gene_stats.csv', 'pseudotime_curves.csv', if (!is.null(enrich)) 'module_enrichment.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', na = 'null', digits = NA), file.path(out, 'figure.json'))
  log_msg(sprintf('Done: %d genes in %d modules, %d lineage panel(s)', length(genes), nlevels(module), length(lineages)))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
