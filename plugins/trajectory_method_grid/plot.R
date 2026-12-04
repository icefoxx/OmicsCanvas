#!/usr/bin/env Rscript
# Trajectory Method Grid — embeddings in a grid: one row per trajectory method, a group
# reference column with each method's path, then one pseudotime panel per chosen root.
# Table-based port of trajMethodGrid() (with groupOutlineData/addGroupOutline and the
# curve/graph/group-graph path layers) from the SCA trajectory plotting code.
# Shared layer helpers: R/runtime/trajectory_layers.R.
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/trajectory_method_grid/plot.R --input long.csv [--curves curves.csv]
#     [--graph graph.csv] [--group_edges edges.csv] --params params.json --output out_dir

suppressPackageStartupMessages({
  library(optparse)
  library(jsonlite)
  library(ggplot2)
})

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

opt <- parse_args(OptionParser(option_list = list(
  make_option('--input', type = 'character'),
  make_option('--curves', type = 'character'),
  make_option('--graph', type = 'character'),
  make_option('--group_edges', type = 'character'),
  make_option('--params', type = 'character'),
  make_option('--output', type = 'character')
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
owned_outputs <- c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'data_used.csv', 'panel_medians.csv')
unlink(file.path(out, c(owned_outputs, 'error.json')), force = TRUE)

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
  unlink(file.path(out, owned_outputs), force = TRUE)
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

read_table <- function(path, what = 'input') {
  if (is.null(path) || !file.exists(path)) fail(sprintf('%s file not found', what), path %||% '')
  ext <- tolower(tools::file_ext(path))
  if (ext %in% c('tsv', 'txt')) read.delim(path, check.names = FALSE, stringsAsFactors = FALSE)
  else read.csv(path, check.names = FALSE, stringsAsFactors = FALSE)
}
optional_table <- function(path, what) {
  if (is.null(path) || !nzchar(path)) return(NULL)
  read_table(path, what)
}

find_column <- function(df, key, defaults = character(), required = TRUE, what = 'input') {
  wanted <- c(if (nzchar(key)) chr(key, '') else character(), defaults)
  wanted <- wanted[nzchar(wanted)]
  hit <- match(tolower(wanted), tolower(colnames(df)))
  hit <- hit[!is.na(hit)]
  if (length(hit)) return(colnames(df)[hit[1]])
  if (required) fail(sprintf('Column for %s not found in the %s table', if (nzchar(key)) key else paste(defaults, collapse = '/'), what),
                     sprintf('Looked for: %s', paste(wanted, collapse = ', ')),
                     sprintf('%s one of: %s', if (nzchar(key)) paste('Set', key, 'to') else 'Name a column', paste(colnames(df), collapse = ', ')))
  NULL
}

helper <- file.path(repo_root, 'R', 'runtime', 'trajectory_layers.R')
if (!file.exists(helper)) fail('Helper trajectory_layers.R not found', helper, 'Restore R/runtime/trajectory_layers.R.')
source(helper, local = TRUE)

ordered_levels <- function(values, order_key) {
  wanted <- chr_vec(order_key)
  c(intersect(wanted, values), setdiff(values, wanted))
}

# Rows of an optional per-method table that belong to method m and root r
# (a missing or empty root column means "all roots").
rows_for <- function(tab, m, r = NULL) {
  if (is.null(tab)) return(NULL)
  keep <- tab$method == m
  if (!is.null(r) && 'root' %in% colnames(tab)) keep <- keep & (is.na(tab$root) | tab$root == '' | tab$root == r)
  tab[keep, , drop = FALSE]
}

main <- function() {
  raw <- read_table(opt$input)
  method_col <- find_column(raw, 'method_column', c('method'))
  root_col <- find_column(raw, 'root_column', c('root', 'start'))
  id_col <- find_column(raw, 'id_column', c('cell', 'cell_id', 'barcode'))
  x_col <- find_column(raw, 'x_column', c('UMAP_1', 'umap_1', 'dim1', 'x'))
  y_col <- find_column(raw, 'y_column', c('UMAP_2', 'umap_2', 'dim2', 'y'))
  value_col <- find_column(raw, 'value_column', c('pseudotime'))
  group_col <- find_column(raw, 'group_column', c('group', 'cell_type', 'cluster'), required = FALSE)

  d <- data.frame(method = as.character(raw[[method_col]]), root = as.character(raw[[root_col]]),
                  id = as.character(raw[[id_col]]),
                  x = suppressWarnings(as.numeric(raw[[x_col]])), y = suppressWarnings(as.numeric(raw[[y_col]])),
                  value = suppressWarnings(as.numeric(raw[[value_col]])),
                  group = if (is.null(group_col)) NA_character_ else as.character(raw[[group_col]]),
                  stringsAsFactors = FALSE)
  bad_xy <- !is.finite(d$x) | !is.finite(d$y)
  if (any(bad_xy)) log_msg(sprintf('Dropped %d rows with non-numeric %s/%s', sum(bad_xy), x_col, y_col))
  d <- d[!bad_xy, , drop = FALSE]
  d$value[!is.finite(d$value)] <- NA
  inc <- chr_vec('methods_include')
  if (length(inc)) {
    miss <- setdiff(inc, unique(d$method))
    if (length(miss)) log_msg(sprintf('methods_include not in the table: %s', paste(miss, collapse = ', ')))
    d <- d[d$method %in% inc, , drop = FALSE]
  }
  if (!nrow(d)) fail('No rows to plot', 'No rows left after removing non-numeric coordinates and methods_include.',
                     sprintf('Methods in the table: %s', paste(unique(as.character(raw[[method_col]])), collapse = ', ')))
  methods <- ordered_levels(unique(d$method), 'method_order')
  roots <- ordered_levels(unique(d$root), 'root_order')

  # Reference cells: one row per cell (first occurrence); all methods share one embedding.
  ref <- d[!duplicated(d$id), c('id', 'x', 'y', 'group'), drop = FALSE]
  has_group <- !is.null(group_col)
  group_levels <- if (has_group) ordered_levels(sort(unique(ref$group[!is.na(ref$group)])), 'group_order') else character()
  group_cols <- traj_discrete_colors(group_levels, chr('palette', 'Paired'), param('group_colors'), repo_root, log_msg)
  dark <- traj_darken(group_cols, num('outline_darken', 0.65))
  span_xy <- max(diff(range(ref$x)), diff(range(ref$y)))
  outline_show <- flag('outline_show', TRUE) && has_group
  outline_level <- num('outline_level', 0.85)
  outlines <- if (outline_show) traj_outline_data(ref$x, ref$y, ref$group, group_levels, level = outline_level) else NULL
  centres <- if (has_group) traj_group_medians(ref$x, ref$y, ref$group, group_levels) else NULL
  label_show <- flag('label_show', TRUE) && has_group
  xlim <- range(c(ref$x, outlines$x))
  ylim <- range(c(ref$y, outlines$y))

  # ---- optional per-method path tables ----
  curves <- optional_table(opt$curves, 'curves')
  if (!is.null(curves)) {
    cm <- find_column(curves, '', c('method'), what = 'curves')
    cr <- find_column(curves, '', c('root'), required = FALSE, what = 'curves')
    cl <- find_column(curves, '', c('lineage', 'curve'), what = 'curves')
    co <- find_column(curves, '', c('order', 'step'), required = FALSE, what = 'curves')
    cx <- find_column(curves, '', c('x', x_col), what = 'curves')
    cy <- find_column(curves, '', c('y', y_col), what = 'curves')
    curves <- data.frame(method = as.character(curves[[cm]]), root = if (is.null(cr)) '' else as.character(curves[[cr]]),
                         lineage = as.character(curves[[cl]]),
                         order = if (is.null(co)) seq_len(nrow(curves)) else as.numeric(curves[[co]]),
                         x = as.numeric(curves[[cx]]), y = as.numeric(curves[[cy]]), stringsAsFactors = FALSE)
    curves <- curves[is.finite(curves$x) & is.finite(curves$y), , drop = FALSE]
    curves <- curves[order(curves$method, curves$root, curves$lineage, curves$order), , drop = FALSE]
    curves$key <- paste(curves$method, curves$root, curves$lineage, sep = '\r')
    log_msg(sprintf('Curves: %d lineages', length(unique(curves$key))))
  }
  graph <- optional_table(opt$graph, 'graph')
  if (!is.null(graph)) {
    gm <- find_column(graph, '', c('method'), what = 'graph')
    gr <- find_column(graph, '', c('root'), required = FALSE, what = 'graph')
    gc <- vapply(c('x', 'y', 'xend', 'yend'), function(k) find_column(graph, '', k, what = 'graph'), character(1))
    graph <- data.frame(method = as.character(graph[[gm]]), root = if (is.null(gr)) '' else as.character(graph[[gr]]),
                        x = as.numeric(graph[[gc[1]]]), y = as.numeric(graph[[gc[2]]]),
                        xend = as.numeric(graph[[gc[3]]]), yend = as.numeric(graph[[gc[4]]]), stringsAsFactors = FALSE)
    graph <- graph[stats::complete.cases(graph[, c('x', 'y', 'xend', 'yend')]), , drop = FALSE]
  }
  gedges <- optional_table(opt$group_edges, 'group_edges')
  if (!is.null(gedges)) {
    if (!has_group) fail('group_edges needs a group column', '', 'Set group_column to the column whose levels appear in from/to.')
    em <- find_column(gedges, '', c('method'), what = 'group_edges')
    ef <- find_column(gedges, '', c('from', 'source'), what = 'group_edges')
    et <- find_column(gedges, '', c('to', 'target'), what = 'group_edges')
    ew <- find_column(gedges, '', c('weight', 'connectivity', 'value'), what = 'group_edges')
    gedges <- data.frame(method = as.character(gedges[[em]]), from = as.character(gedges[[ef]]),
                         to = as.character(gedges[[et]]), weight = suppressWarnings(as.numeric(gedges[[ew]])),
                         stringsAsFactors = FALSE)
  }

  # ---- pseudotime scaling ----
  scale_mode <- chr('pseudotime_scale', 'panel')
  minmax <- function(v) {
    r <- range(v, na.rm = TRUE)
    if (!all(is.finite(r)) || diff(r) == 0) return(v * 0)
    (v - r[1]) / diff(r)
  }
  d$scaled <- d$value
  if (scale_mode == 'panel') {
    for (k in split(seq_len(nrow(d)), paste(d$method, d$root, sep = '\r'))) d$scaled[k] <- minmax(d$value[k])
  } else if (scale_mode == 'method') {
    for (k in split(seq_len(nrow(d)), d$method)) d$scaled[k] <- minmax(d$value[k])
  }
  limits <- if (scale_mode == 'none') range(d$scaled, na.rm = TRUE) else c(0, 1)
  if (!all(is.finite(limits))) fail('No numeric pseudotime values', sprintf('Column %s has no finite values.', value_col),
                                    'Set value_column to the numeric pseudotime column.')
  write.csv(d, file.path(out, 'data_used.csv'), row.names = FALSE)
  pt_cols <- traj_continuous_colors(chr('pseudotime_palette', 'Spectral'), repo_root)

  # ---- shared panel pieces ----
  base_size <- num('base_size', 11)
  family <- chr('font_family', 'sans')
  pt_size <- num('point_size', 0.6)
  pt_alpha <- num('point_alpha', 0.85)
  na_color <- chr('na_color', '#D9D9D9')
  curve_lw <- num('curve_line_width', 0.9)
  curve_col <- chr('curve_color', '#000000')
  xlab <- or_auto(chr('xlab'), x_col)
  ylab <- or_auto(chr('ylab'), y_col)
  panel_theme <- theme_classic(base_size = base_size, base_family = family) +
    theme(legend.position = 'none',
          plot.title = element_text(size = base_size, face = 'bold', hjust = 0),
          plot.subtitle = element_text(size = base_size - 2, hjust = 0, lineheight = 0.95),
          axis.title = element_text(size = base_size - 2), axis.text = element_text(size = base_size - 3))
  add_outlines <- function(p) {
    if (!outline_show || is.null(outlines) || !nrow(outlines)) return(p)
    p + geom_path(data = outlines, aes(x = .data$x, y = .data$y, group = .data$piece),
                  colour = unname(dark[outlines$group]), linewidth = num('outline_line_width', 0.6))
  }
  add_labels <- function(p) {
    if (!label_show) return(p)
    p + ggrepel::geom_text_repel(data = centres, aes(x = .data$x, y = .data$y, label = .data$group),
                                 colour = unname(dark[centres$group]), bg.color = 'white', bg.r = 0.18,
                                 fontface = 'bold', size = num('label_size', 3), force = 0.3,
                                 min.segment.length = Inf, max.overlaps = 50, seed = 1)
  }
  add_paths <- function(p, m, r, arrows) {
    g <- rows_for(graph, m, r)
    if (!is.null(g) && nrow(g)) {
      p <- p + geom_segment(data = g, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend),
                            colour = chr('line_bg', '#FFFFFF'), linewidth = curve_lw + num('line_bg_stroke', 0.9), lineend = 'round') +
        geom_segment(data = g, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend),
                     colour = curve_col, linewidth = curve_lw, lineend = 'round')
    }
    cv <- rows_for(curves, m, r)
    if (!is.null(cv) && nrow(cv)) {
      arrow_obj <- if (arrows && flag('lineage_arrow', TRUE)) grid::arrow(length = grid::unit(num('lineage_arrow_length_mm', 2.5), 'mm'), type = 'closed') else NULL
      p <- p + geom_path(data = cv, aes(x = .data$x, y = .data$y, group = .data$key),
                         colour = chr('line_bg', '#FFFFFF'), linewidth = curve_lw + num('line_bg_stroke', 0.9),
                         lineend = 'round', linejoin = 'round') +
        geom_path(data = cv, aes(x = .data$x, y = .data$y, group = .data$key), colour = curve_col, linewidth = curve_lw,
                  arrow = arrow_obj, lineend = 'round', linejoin = 'round')
    }
    p
  }
  finish <- function(p, title, subtitle) {
    p + coord_cartesian(xlim = xlim, ylim = ylim) +
      labs(title = title, subtitle = subtitle, x = xlab, y = ylab) + panel_theme
  }
  wrap_sub <- function(txt) paste(strwrap(txt, width = max(30, round(num('subtitle_wrap', 46)))), collapse = '\n')

  ref_show <- flag('reference_column_show', TRUE)
  label_min <- num('group_graph_label_min', 0.1)
  reference_panel <- function(m) {
    p <- ggplot()
    if (has_group) {
      p <- p + geom_point(data = ref, aes(x = .data$x, y = .data$y, colour = factor(.data$group, levels = group_levels)),
                          size = pt_size, alpha = pt_alpha, stroke = 0) +
        scale_colour_manual(values = group_cols, na.value = na_color)
    } else {
      p <- p + geom_point(data = ref, aes(x = .data$x, y = .data$y), colour = 'grey55', size = pt_size, alpha = pt_alpha, stroke = 0)
    }
    p <- add_outlines(p)
    notes <- character()
    e <- rows_for(gedges, m)
    if (!is.null(e) && nrow(e)) {
      ee <- traj_group_edges(e, centres, threshold = num('group_graph_threshold', 0.01), directed = FALSE)
      if (nrow(ee)) {
        ee$lw <- 0.3 + 3 * ee$weight / max(ee$weight)
        lab <- ee[ee$weight > label_min, , drop = FALSE]
        p <- p + geom_segment(data = ee, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend),
                              linewidth = ee$lw, colour = chr('group_graph_edge_color', '#333333'), lineend = 'round')
        if (nrow(lab)) {
          p <- p + geom_label(data = lab, aes(x = (.data$x + .data$xend) / 2, y = (.data$y + .data$yend) / 2,
                                              label = sprintf('%.2f', .data$weight)),
                              size = num('group_graph_label_size', 2.6), label.padding = grid::unit(0.1, 'lines'),
                              linewidth = 0.15, fill = 'white', alpha = 0.9)
        }
        notes <- c(notes, sprintf('group graph; weights above %s printed', format(label_min)))
      }
    }
    has_curves <- !is.null(rows_for(curves, m)) && nrow(rows_for(curves, m))
    has_graph <- !is.null(rows_for(graph, m)) && nrow(rows_for(graph, m))
    first_root <- roots[1]
    if (has_curves) {
      n_first <- nrow(rows_for(curves, m, first_root))
      notes <- c(notes, if (n_first) sprintf('curves from root %s', first_root) else 'no curve for this root')
    }
    if (has_graph) notes <- c(notes, 'graph')
    p <- add_paths(p, m, first_root, arrows = FALSE)
    p <- add_labels(p)
    finish(p, paste(m, 'path'), wrap_sub(if (length(notes)) paste(unique(notes), collapse = '; ') else 'pseudotime only, no path'))
  }

  medians <- list()
  dropped_panels <- character()
  note_panel <- function(text) {
    ggplot() + annotate('text', x = 0, y = 0, label = text, size = base_size / 3, colour = 'grey40', family = family) +
      theme_void(base_family = family)
  }
  pseudo_panel <- function(m, r) {
    s <- d[d$method == m & d$root == r, , drop = FALSE]
    if (!nrow(s)) return(note_panel(sprintf('%s was not run\nfrom root %s', m, r)))
    s <- s[!duplicated(s$id), , drop = FALSE]
    n_na <- sum(is.na(s$scaled))
    sub <- character()
    if (has_group) {
      med <- tapply(s$scaled, factor(s$group, levels = group_levels), stats::median, na.rm = TRUE)
      medians[[length(medians) + 1]] <<- data.frame(method = m, root = r, group = names(med), median = as.numeric(med))
      lowest <- names(med)[which.min(med)]
      if (flag('drop_failed_root', TRUE) && r %in% group_levels && length(lowest) && !identical(lowest, r)) {
        log_msg(sprintf('%s, root %s: the lowest median pseudotime is in %s; panel not shown', m, r, lowest))
        dropped_panels <<- c(dropped_panels, paste(m, r, sep = ' | '))
        return(note_panel(sprintf('%s, root %s\nNot shown: the path does not\nstart at %s (lowest median: %s)', m, r, r, lowest)))
      }
      if (!r %in% group_levels) log_msg(sprintf('Root %s is not a group level; start check skipped', r))
      if (flag('median_subtitle_show', TRUE)) {
        ok <- is.finite(med)
        # Keep each 'group value' pair on one line: wrap with a placeholder for the inner space.
        pairs <- sprintf('%s\001%.2f', gsub(' ', '\001', names(med)[ok]), med[ok])
        sub <- gsub('\001', ' ', wrap_sub(paste('median:', paste(pairs, collapse = ', '))), fixed = TRUE)
      }
    }
    if (n_na) sub <- c(sub, sprintf('%d cells without pseudotime', n_na))
    on <- s[!is.na(s$scaled), , drop = FALSE]
    on <- on[order(on$scaled), , drop = FALSE]
    p <- ggplot()
    if (n_na) p <- p + geom_point(data = s[is.na(s$scaled), , drop = FALSE], aes(x = .data$x, y = .data$y),
                                  colour = na_color, size = pt_size, alpha = pt_alpha, stroke = 0)
    p <- p + geom_point(data = on, aes(x = .data$x, y = .data$y, colour = .data$scaled), size = pt_size, alpha = pt_alpha, stroke = 0) +
      scale_colour_gradientn(colours = pt_cols, limits = limits, oob = scales::squish)
    p <- add_outlines(p)
    p <- add_paths(p, m, r, arrows = TRUE)
    p <- add_labels(p)
    finish(p, sprintf('%s, root %s', m, r), if (length(sub)) paste(sub, collapse = '\n') else NULL)
  }

  panels <- list()
  for (m in methods) {
    if (ref_show) panels[[length(panels) + 1]] <- reference_panel(m)
    for (r in roots) panels[[length(panels) + 1]] <- pseudo_panel(m, r)
  }
  ncols <- length(roots) + as.integer(ref_show)

  # ---- colour bar row ----
  bar_title <- switch(scale_mode, panel = 'Pseudotime, scaled within each panel',
                      method = 'Pseudotime, scaled within each method', paste0(value_col, ' (one scale for all panels)'))
  bar_labels <- if (scale_mode == 'none') waiver() else c('0 (near the root)', '0.5', '1 (far from the root)')
  bar_breaks <- if (scale_mode == 'none') waiver() else c(0, 0.5, 1)
  bar_df <- data.frame(x = seq(limits[1], limits[2], length.out = 101))
  bar <- ggplot(bar_df, aes(x = .data$x, y = 1, fill = .data$x)) + geom_raster() +
    scale_fill_gradientn(colours = pt_cols, limits = limits, guide = 'none') +
    scale_x_continuous(expand = c(0, 0), breaks = bar_breaks, labels = bar_labels) +
    scale_y_continuous(expand = c(0, 0)) + labs(x = NULL, y = NULL, title = bar_title) +
    theme_minimal(base_size = base_size - 1, base_family = family) +
    theme(axis.text.y = element_blank(), panel.grid = element_blank(),
          axis.text.x = element_text(colour = 'black', size = base_size - 2),
          plot.title = element_text(size = base_size - 1, hjust = 0.5),
          plot.margin = margin(2, 30, 2, 30))
  bar_row <- patchwork::wrap_plots(patchwork::plot_spacer(), bar, patchwork::plot_spacer(), widths = c(1.5, 2, 1.5))

  caption <- character()
  if (flag('caption_show', TRUE)) {
    if (outline_show) caption <- c(caption, sprintf('Outlines: density contours holding %d%% of the cells of each group.', round(100 * outline_level)))
    caption <- c(caption, 'The root is chosen, not inferred.')
  }
  grid_plot <- patchwork::wrap_plots(panels, ncol = ncols)
  fig <- patchwork::wrap_plots(grid_plot, bar_row, ncol = 1, heights = c(10 * length(methods), 1)) +
    patchwork::plot_annotation(
      title = if (nzchar(chr('title', ''))) chr('title', '') else NULL,
      caption = if (length(caption)) paste(caption, collapse = ' ') else NULL,
      theme = theme(plot.title = element_text(size = num('title_size', 14), face = 'bold', family = family),
                    plot.caption = element_text(size = base_size - 2, family = family, hjust = 0)))

  # ---- size: width/height 0 (or empty) = automatic, as trajMethodGrid's fig.size ----
  auto_w <- 4 * ncols
  auto_h <- 4.5 * length(methods) + 0.8
  width <- num('width', 0)
  height <- num('height', 0)
  if (width <= 0) width <- auto_w
  if (height <= 0) height <- auto_h
  min_w <- 2.6 * ncols
  min_h <- 3 * length(methods) + 0.8
  if (width < min_w || height < min_h) {
    log_msg(sprintf('Requested %.1f x %.1f in is too small for %d x %d panels; using at least %.1f x %.1f in',
                    width, height, length(methods), ncols, min_w, min_h))
    width <- max(width, min_w)
    height <- max(height, min_h)
  }
  dpi <- num('dpi', 300)
  ggsave(file.path(out, 'result.svg'), fig, width = width, height = height, device = svglite::svglite)
  ggsave(file.path(out, 'result.pdf'), fig, width = width, height = height, device = grDevices::cairo_pdf)
  ggsave(file.path(out, 'result.png'), fig, width = width, height = height, dpi = dpi, device = ragg::agg_png, bg = 'white')
  if (length(medians)) write.csv(do.call(rbind, medians), file.path(out, 'panel_medians.csv'), row.names = FALSE)

  figure <- list(
    plugin = 'trajectory_method_grid',
    version = '1.0.0',
    data = list(rows = nrow(d), dropped_rows = sum(bad_xy), cells = nrow(ref),
                mapping = list(method = method_col, root = root_col, id = id_col, x = x_col, y = y_col,
                               value = value_col, group = group_col %||% NA)),
    methods = methods, roots = roots, groups = group_levels,
    pseudotime_scale = scale_mode, colour_limits = limits,
    reference_column = ref_show,
    drop_failed_root = flag('drop_failed_root', TRUE), panels_not_shown = dropped_panels,
    outline_level = if (outline_show) outline_level else NA,
    paths = list(curves = !is.null(curves), graph = !is.null(graph), group_edges = !is.null(gedges)),
    export = list(width = width, height = height, auto_size = c(width = auto_w, height = auto_h), dpi = dpi,
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', na = 'null'), file.path(out, 'figure.json'))
  log_msg(sprintf('Done: %d methods x %d roots, %d cells, %.1f x %.1f in', length(methods), length(roots), nrow(ref), width, height))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
