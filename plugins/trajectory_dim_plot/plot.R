#!/usr/bin/env Rscript
# Trajectory Embedding — cells on an embedding coloured by group or pseudotime, with
# lineage curves, a principal graph, a weighted group graph, velocity arrows, group
# outlines and root/terminal markers. Table-based port of trajDimPlot() and its layers
# (lineageLayers, slingshotCurveLayers, pagaLayers, velocityLayers, visGraph,
# addGroupOutline) from the SCA trajectory plotting code.
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/trajectory_dim_plot/plot.R --input cells.csv [--curves curves.csv]
#     [--group_edges edges.csv] [--group_nodes nodes.csv] [--velocity velocity.csv]
#     [--graph graph.csv] --params params.json --output out_dir

suppressPackageStartupMessages({
  library(optparse)
  library(jsonlite)
  library(ggplot2)
})

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

opt <- parse_args(OptionParser(option_list = list(
  make_option('--input', type = 'character'),
  make_option('--curves', type = 'character'),
  make_option('--group_edges', type = 'character'),
  make_option('--group_nodes', type = 'character'),
  make_option('--velocity', type = 'character'),
  make_option('--graph', type = 'character'),
  make_option('--params', type = 'character'),
  make_option('--output', type = 'character')
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
owned_outputs <- c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'data_used.csv',
                   'curves_used.csv', 'group_edges_used.csv', 'velocity_used.csv', 'outlines_used.csv')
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
num_vec <- function(key, default) {
  v <- suppressWarnings(as.numeric(unlist(param(key))))
  v <- v[is.finite(v)]
  if (length(v) >= length(default)) v[seq_along(default)] else default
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

main <- function() {
  cells <- read_table(opt$input)
  id_col <- find_column(cells, 'id_column', c('cell', 'cell_id', 'barcode'), required = FALSE)
  x_col <- find_column(cells, 'x_column', c('UMAP_1', 'umap_1', 'dim1', 'x'))
  y_col <- find_column(cells, 'y_column', c('UMAP_2', 'umap_2', 'dim2', 'y'))
  group_col <- find_column(cells, 'group_column', c('group', 'cell_type', 'cluster'), required = FALSE)
  color_by <- chr('color_by', 'group')
  if (!color_by %in% c('group', 'pseudotime')) color_by <- 'group'
  value_col <- find_column(cells, 'value_column', c('pseudotime'), required = color_by == 'pseudotime')
  if (color_by == 'group' && is.null(group_col)) {
    fail('Column for group_column not found', 'color_by = group needs a group column.',
         sprintf('Set group_column to one of: %s, or set color_by to pseudotime.', paste(colnames(cells), collapse = ', ')))
  }

  d <- data.frame(
    id = if (is.null(id_col)) sprintf('row_%d', seq_len(nrow(cells))) else as.character(cells[[id_col]]),
    x = suppressWarnings(as.numeric(cells[[x_col]])),
    y = suppressWarnings(as.numeric(cells[[y_col]])),
    group = if (is.null(group_col)) 'All cells' else as.character(cells[[group_col]]),
    value = if (is.null(value_col)) NA_real_ else suppressWarnings(as.numeric(cells[[value_col]])),
    stringsAsFactors = FALSE
  )
  lineage_cols <- chr_vec('lineage_columns')
  lineage_cols <- lineage_cols[nzchar(lineage_cols)]
  missing_lin <- setdiff(lineage_cols, colnames(cells))
  if (length(missing_lin)) {
    fail('Lineage column not found', paste(missing_lin, collapse = ', '),
         sprintf('lineage_columns must name pseudotime columns of the cell table: %s', paste(colnames(cells), collapse = ', ')))
  }
  lineage_values <- lapply(stats::setNames(lineage_cols, lineage_cols), function(cl) suppressWarnings(as.numeric(cells[[cl]])))

  ok <- is.finite(d$x) & is.finite(d$y)
  dropped <- sum(!ok)
  if (dropped) log_msg(sprintf('Dropped %d cells with non-numeric %s/%s', dropped, x_col, y_col))
  d$group[is.na(d$group) | !nzchar(d$group)] <- NA
  include <- chr_vec('groups_include')
  exclude <- chr_vec('groups_exclude')
  if (length(include)) ok <- ok & d$group %in% include
  if (length(exclude)) ok <- ok & !d$group %in% exclude
  if (length(include) || length(exclude)) log_msg(sprintf('Group filters keep %d of %d cells', sum(ok), nrow(d)))
  d <- d[ok, , drop = FALSE]
  lineage_values <- lapply(lineage_values, function(v) v[ok])
  if (!nrow(d)) fail('No cells to plot', 'No rows left after removing non-numeric coordinates and group filters.',
                     'Check x_column, y_column, groups_include and groups_exclude.')
  obs <- unique(d$group[!is.na(d$group)])
  levels_use <- c(intersect(chr_vec('group_order'), obs), setdiff(sort(obs), chr_vec('group_order')))
  group_cols <- traj_discrete_colors(levels_use, chr('palette', 'Paired'), param('group_colors'), repo_root, log_msg)
  na_color <- chr('na_color', '#D9D9D9')

  # ---- pseudotime colour ----
  scale_mode <- chr('pseudotime_scale', 'none')
  if (color_by == 'pseudotime') {
    v <- d$value
    v[!is.finite(v)] <- NA
    n_na <- sum(is.na(v))
    if (n_na == nrow(d)) fail('No numeric pseudotime values', sprintf('Column %s has no finite values.', value_col),
                              'Set value_column to a numeric pseudotime column.')
    if (n_na) log_msg(sprintf('%d cells without pseudotime are drawn in na_color', n_na))
    if (scale_mode == 'minmax') {
      rng <- range(v, na.rm = TRUE)
      v <- if (diff(rng) > 0) (v - rng[1]) / diff(rng) else v * 0
    }
    d$value <- v
  }
  d$group_f <- factor(d$group, levels = levels_use)
  write.csv(d[, c('id', 'x', 'y', 'group', 'value')], file.path(out, 'data_used.csv'), row.names = FALSE)

  pt_size <- num('point_size', 0.8)
  pt_alpha <- num('point_alpha', 0.8)
  layers <- character()
  span_xy <- max(diff(range(d$x)), diff(range(d$y)))
  p <- ggplot()
  if (color_by == 'pseudotime') {
    na_cells <- d[is.na(d$value), , drop = FALSE]
    on_cells <- d[!is.na(d$value), , drop = FALSE]
    on_cells <- on_cells[order(on_cells$value), , drop = FALSE]
    if (nrow(na_cells)) {
      p <- p + geom_point(data = na_cells, aes(x = .data$x, y = .data$y), colour = na_color,
                          size = pt_size, alpha = pt_alpha, stroke = 0)
    }
    legend_name <- or_auto(chr('legend_title'), if (scale_mode == 'minmax') paste0(value_col, '\n(scaled 0-1)') else value_col)
    p <- p + geom_point(data = on_cells, aes(x = .data$x, y = .data$y, colour = .data$value),
                        size = pt_size, alpha = pt_alpha, stroke = 0) +
      scale_colour_gradientn(colours = traj_continuous_colors(chr('pseudotime_palette', 'Spectral'), repo_root),
                             name = legend_name,
                             guide = guide_colourbar(order = 1, barheight = grid::unit(28, 'mm'), title.position = 'top'))
    layers <- c(layers, 'point_pseudotime')
  } else {
    legend_name <- or_auto(chr('legend_title'), group_col %||% 'Group')
    p <- p + geom_point(data = d, aes(x = .data$x, y = .data$y, colour = .data$group_f),
                        size = pt_size, alpha = pt_alpha, stroke = 0) +
      scale_colour_manual(values = group_cols, name = legend_name, na.value = na_color, drop = TRUE,
                          guide = guide_legend(order = 1, override.aes = list(size = 3, alpha = 1),
                                              nrow = if (chr('legend_position', 'right') %in% c('top', 'bottom')) ceiling(length(levels_use) / 4) else NULL))
    layers <- c(layers, 'point_group')
  }

  # ---- group outlines (addGroupOutline) ----
  if (flag('outline_show', FALSE) && !is.null(group_col)) {
    bw <- num('outline_bandwidth', 0)
    ol <- traj_outline_data(d$x, d$y, d$group, levels_use, level = num('outline_level', 0.85),
                            bw = if (bw > 0) bw else NULL)
    if (nrow(ol)) {
      dark <- traj_darken(group_cols, num('outline_darken', 0.65))
      p <- p + geom_path(data = ol, aes(x = .data$x, y = .data$y, group = .data$piece),
                         colour = unname(dark[ol$group]), linewidth = num('outline_line_width', 0.7))
      write.csv(ol, file.path(out, 'outlines_used.csv'), row.names = FALSE)
      layers <- c(layers, 'group_outline')
      log_msg(sprintf('Outlines: %d groups at level %.2f', length(unique(ol$group)), num('outline_level', 0.85)))
    }
  }

  # ---- principal graph segments (visGraph) ----
  graph <- optional_table(opt$graph, 'graph')
  if (!is.null(graph)) {
    gcols <- vapply(c('x', 'y', 'xend', 'yend'), function(k) find_column(graph, '', k, what = 'graph'), character(1))
    g <- data.frame(x = as.numeric(graph[[gcols[1]]]), y = as.numeric(graph[[gcols[2]]]),
                    xend = as.numeric(graph[[gcols[3]]]), yend = as.numeric(graph[[gcols[4]]]))
    g <- g[stats::complete.cases(g), , drop = FALSE]
    p <- p + geom_segment(data = g, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend),
                          colour = chr('graph_color', '#000000'), alpha = num('graph_alpha', 0.8),
                          linewidth = num('graph_line_width', 0.6), lineend = 'round')
    layers <- c(layers, 'graph_edges')
    log_msg(sprintf('Graph: %d edges', nrow(g)))
  }

  # ---- velocity arrows (velocityLayers) ----
  vel_tab <- optional_table(opt$velocity, 'velocity')
  n_arrows <- 0
  if (!is.null(vel_tab)) {
    mode <- chr('velocity_mode', 'grid')
    vx_col <- find_column(vel_tab, 'vx_column', c('vx', 'velocity_1', 'velocity_x', 'dx'), what = 'velocity')
    vy_col <- find_column(vel_tab, 'vy_column', c('vy', 'velocity_2', 'velocity_y', 'dy'), what = 'velocity')
    vscale <- num('velocity_scale', 1)
    if (mode == 'supplied') {
      px <- find_column(vel_tab, '', c('x', x_col), what = 'velocity')
      py <- find_column(vel_tab, '', c('y', y_col), what = 'velocity')
      vv <- data.frame(x = as.numeric(vel_tab[[px]]), y = as.numeric(vel_tab[[py]]),
                       vx = as.numeric(vel_tab[[vx_col]]), vy = as.numeric(vel_tab[[vy_col]]))
      vv <- vv[stats::complete.cases(vv), , drop = FALSE]
      s <- vscale * 0.9 * span_xy / sqrt(max(nrow(vv), 1)) / max(sqrt(vv$vx^2 + vv$vy^2), 1e-8)
    } else {
      vid <- find_column(vel_tab, 'id_column', c('cell', 'cell_id', 'barcode'), what = 'velocity')
      hit <- match(d$id, as.character(vel_tab[[vid]]))
      keep <- !is.na(hit)
      if (!any(keep)) fail('Velocity table shares no cells with the cell table',
                           sprintf('Ids in %s do not match the cell ids.', vid), 'Use the same cell ids in both tables.')
      xy <- cbind(d$x[keep], d$y[keep])
      v <- cbind(as.numeric(vel_tab[[vx_col]][hit[keep]]), as.numeric(vel_tab[[vy_col]][hit[keep]]))
      v[!is.finite(v)] <- 0
      log_msg(sprintf('Velocity: %d of %d cells matched', sum(keep), nrow(d)))
      if (mode == 'cell') {
        # Evenly spaced subset (deterministic) of the cells, ordered as in the input.
        n_pick <- min(round(num('velocity_n_cells', 500)), nrow(xy))
        pick <- unique(round(seq(1, nrow(xy), length.out = n_pick)))
        s <- vscale * 0.03 * span_xy / max(sqrt(rowSums(v^2)), 1e-8)
        vv <- data.frame(x = xy[pick, 1], y = xy[pick, 2], vx = v[pick, 1], vy = v[pick, 2])
      } else {
        n_grid <- max(5, round(num('velocity_grid_n', 25)))
        vv <- traj_velocity_grid(xy, v, n_grid = n_grid, min_mass = num('velocity_min_mass', 1))[, c('x', 'y', 'vx', 'vy')]
        s <- vscale * 0.9 * span_xy / n_grid / max(sqrt(vv$vx^2 + vv$vy^2), 1e-8)
      }
    }
    seg <- data.frame(x = vv$x, y = vv$y, xend = vv$x + vv$vx * s, yend = vv$y + vv$vy * s)
    seg <- seg[(seg$xend - seg$x)^2 + (seg$yend - seg$y)^2 > 0, , drop = FALSE]
    p <- p + geom_segment(data = seg, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend),
                          colour = chr('velocity_color', '#000000'), linewidth = num('velocity_line_width', 0.4),
                          alpha = num('velocity_alpha', 1),
                          arrow = grid::arrow(length = grid::unit(num('velocity_arrow_length_mm', 1.5), 'mm'), type = 'closed'))
    n_arrows <- nrow(seg)
    write.csv(seg, file.path(out, 'velocity_used.csv'), row.names = FALSE)
    layers <- c(layers, paste0('velocity_', mode))
    log_msg(sprintf('Velocity (%s): %d arrows', mode, n_arrows))
  }

  # ---- group graph (pagaLayers) ----
  edges_tab <- optional_table(opt$group_edges, 'group_edges')
  edges_drawn <- 0
  if (!is.null(edges_tab)) {
    if (is.null(group_col)) fail('group_edges needs a group column', '', 'Set group_column to the column whose levels appear in from/to.')
    from_col <- find_column(edges_tab, '', c('from', 'source'), what = 'group_edges')
    to_col <- find_column(edges_tab, '', c('to', 'target'), what = 'group_edges')
    w_col <- find_column(edges_tab, '', c('weight', 'connectivity', 'value'), what = 'group_edges')
    edges <- data.frame(from = as.character(edges_tab[[from_col]]), to = as.character(edges_tab[[to_col]]),
                        weight = suppressWarnings(as.numeric(edges_tab[[w_col]])), stringsAsFactors = FALSE)
    nodes <- traj_group_medians(d$x, d$y, d$group, levels_use)
    nodes_tab <- optional_table(opt$group_nodes, 'group_nodes')
    if (!is.null(nodes_tab)) {
      ng <- find_column(nodes_tab, '', c('group', 'node', 'name'), what = 'group_nodes')
      nx <- find_column(nodes_tab, '', c('x'), what = 'group_nodes')
      ny <- find_column(nodes_tab, '', c('y'), what = 'group_nodes')
      hit <- match(nodes$group, as.character(nodes_tab[[ng]]))
      nodes$x[!is.na(hit)] <- as.numeric(nodes_tab[[nx]][hit[!is.na(hit)]])
      nodes$y[!is.na(hit)] <- as.numeric(nodes_tab[[ny]][hit[!is.na(hit)]])
      log_msg(sprintf('group_nodes: positions of %d groups taken from the node table', sum(!is.na(hit))))
    }
    unknown <- setdiff(unique(c(edges$from, edges$to)), nodes$group)
    if (length(unknown)) log_msg(sprintf('group_edges: %d node names are not groups in the plot and are ignored: %s',
                                         length(unknown), paste(utils::head(unknown, 8), collapse = ', ')))
    directed <- flag('group_graph_directed', FALSE)
    threshold <- num('group_graph_threshold', 0.01)
    e <- traj_group_edges(edges, nodes, threshold = threshold, directed = directed)
    log_msg(sprintf('Group graph: %d of %d edges above %.3g (%s)', nrow(e), nrow(edges), threshold,
                    if (directed) 'directed' else 'undirected'))
    if (nrow(e)) {
      if (directed) {
        # Shorten towards the target node and offset reciprocal edges so both arrows are visible.
        len <- sqrt((e$xend - e$x)^2 + (e$yend - e$y)^2)
        len[len == 0] <- 1
        ux <- (e$xend - e$x) / len
        uy <- (e$yend - e$y) / len
        gap <- pmin(0.035 * span_xy, len * 0.3)
        off <- 0.012 * span_xy
        e$x <- e$x + ux * gap * 0.6 - uy * off
        e$y <- e$y + uy * gap * 0.6 + ux * off
        e$xend <- e$xend - ux * gap - uy * off
        e$yend <- e$yend - uy * gap + ux * off
      }
      wr <- num_vec('group_graph_edge_width_range', c(0.2, 2))
      show_gl <- flag('group_graph_legend_show', TRUE)
      p <- p + geom_segment(
        data = e, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend, linewidth = .data$weight),
        colour = chr('group_graph_edge_color', '#333333'), alpha = num('group_graph_edge_alpha', 0.8), lineend = 'round',
        arrow = if (directed) grid::arrow(length = grid::unit(3, 'mm'), type = 'closed') else NULL,
        show.legend = if (show_gl) NA else FALSE) +
        scale_linewidth(name = if (directed) 'Transition' else 'Connectivity',
                        range = sort(wr), guide = guide_legend(order = 3))
      edges_drawn <- nrow(e)
      write.csv(e, file.path(out, 'group_edges_used.csv'), row.names = FALSE)
      layers <- c(layers, 'group_graph_edges')
    }
    nr <- num_vec('group_graph_node_size_range', c(2, 10))
    p <- p + geom_point(data = nodes, aes(x = .data$x, y = .data$y, size = .data$n), shape = 21,
                        colour = chr('group_graph_node_color', '#333333'), fill = chr('group_graph_node_fill', '#FFFFFF'),
                        stroke = 0.7, show.legend = if (flag('group_graph_legend_show', TRUE)) NA else FALSE) +
      scale_size(name = 'Cells', range = sort(nr), guide = guide_legend(order = 4))
    layers <- c(layers, 'group_graph_nodes')
    if (flag('group_graph_label_show', FALSE) && nrow(e)) {
      lab <- e[e$weight >= num('group_graph_label_min', 0.1), , drop = FALSE]
      if (nrow(lab)) {
        lab$mx <- (lab$x + lab$xend) / 2
        lab$my <- (lab$y + lab$yend) / 2
        p <- p + geom_label(data = lab, aes(x = .data$mx, y = .data$my, label = sprintf('%.2f', .data$weight)),
                            size = num('group_graph_label_size', 2.8), label.padding = grid::unit(0.1, 'lines'),
                            linewidth = 0.15, fill = 'white', alpha = 0.9)
        layers <- c(layers, 'group_graph_labels')
      }
    }
  }

  # ---- lineage curves: supplied coordinates and/or loess through pseudotime ----
  curves <- NULL
  curve_tab <- optional_table(opt$curves, 'curves')
  if (!is.null(curve_tab)) {
    lc <- find_column(curve_tab, '', c('lineage', 'curve'), what = 'curves')
    oc <- find_column(curve_tab, '', c('order', 'step'), required = FALSE, what = 'curves')
    cx <- find_column(curve_tab, '', c('x', x_col), what = 'curves')
    cy <- find_column(curve_tab, '', c('y', y_col), what = 'curves')
    curves <- data.frame(lineage = as.character(curve_tab[[lc]]),
                         order = if (is.null(oc)) seq_len(nrow(curve_tab)) else as.numeric(curve_tab[[oc]]),
                         x = as.numeric(curve_tab[[cx]]), y = as.numeric(curve_tab[[cy]]), stringsAsFactors = FALSE)
    curves <- curves[stats::complete.cases(curves), , drop = FALSE]
    curves <- curves[order(match(curves$lineage, unique(curves$lineage)), curves$order), , drop = FALSE]
    # Repeated points at the ends would turn the arrow heads.
    curves <- do.call(rbind, lapply(split(curves, factor(curves$lineage, levels = unique(curves$lineage))), function(z) {
      z[c(TRUE, sqrt(diff(z$x)^2 + diff(z$y)^2) > 1e-6 * span_xy), , drop = FALSE]
    }))
    curves$source <- 'supplied'
  }
  loess_curves <- NULL
  if (length(lineage_values)) {
    trim <- sort(num_vec('trim', c(0.01, 0.99)))
    loess_curves <- traj_loess_curves(d$x, d$y, lineage_values, span = num('span', 0.75), trim = trim)
    if (is.null(loess_curves)) log_msg('Lineage columns have fewer than 10 cells with pseudotime; no loess curve drawn')
  }
  all_curves <- rbind(curves, if (!is.null(loess_curves)) transform(loess_curves[, c('lineage', 'order', 'x', 'y')], source = 'loess'))
  if (!is.null(all_curves) && nrow(all_curves)) {
    lin_levels <- unique(all_curves$lineage)
    all_curves$lineage <- factor(all_curves$lineage, levels = lin_levels)
    if (!is.null(loess_curves)) loess_curves$lineage <- factor(loess_curves$lineage, levels = lin_levels)
    single <- chr('lineage_color_mode', 'lineage') == 'single'
    lin_cols <- if (single) stats::setNames(rep(chr('lineage_color', '#000000'), length(lin_levels)), lin_levels)
                else traj_discrete_colors(lin_levels, chr('lineage_palette', 'Dark2'), NULL, repo_root, log_msg)
    arrow_obj <- if (flag('lineage_arrow', TRUE)) grid::arrow(length = grid::unit(num('lineage_arrow_length_mm', 2.5), 'mm'), type = 'closed') else NULL
    lw <- num('lineage_line_width', 1)
    p <- p + ggnewscale::new_scale_colour()
    if (flag('whiskers', FALSE) && !is.null(loess_curves)) {
      p <- p + geom_segment(data = loess_curves, aes(x = .data$x, y = .data$y, xend = .data$raw_x, yend = .data$raw_y,
                                                     colour = .data$lineage),
                            linewidth = num('whiskers_linewidth', 0.5), alpha = num('whiskers_alpha', 0.5), show.legend = FALSE)
      layers <- c(layers, 'lineage_whiskers')
    }
    p <- p + geom_path(data = all_curves, aes(x = .data$x, y = .data$y, group = .data$lineage),
                       colour = chr('line_bg', '#FFFFFF'), linewidth = lw + num('line_bg_stroke', 0.5), arrow = arrow_obj,
                       lineend = 'round', linejoin = 'round') +
      geom_path(data = all_curves, aes(x = .data$x, y = .data$y, group = .data$lineage, colour = .data$lineage),
                linewidth = lw, arrow = arrow_obj, lineend = 'round', linejoin = 'round', show.legend = if (single) FALSE else NA) +
      scale_colour_manual(values = lin_cols, name = 'Lineage',
                          guide = if (single) 'none' else guide_legend(order = 2, override.aes = list(linewidth = 1.2)))
    write.csv(all_curves, file.path(out, 'curves_used.csv'), row.names = FALSE)
    layers <- c(layers, 'lineage_curves')
    log_msg(sprintf('Lineage curves: %s', paste(lin_levels, collapse = ', ')))
  }

  # ---- root / terminal markers at group medians ----
  roots <- intersect(chr_vec('root_groups'), levels_use)
  terms <- intersect(chr_vec('terminal_groups'), levels_use)
  bad_marks <- setdiff(c(chr_vec('root_groups'), chr_vec('terminal_groups')), levels_use)
  if (length(bad_marks)) log_msg(sprintf('Marker groups not in the plot: %s', paste(bad_marks, collapse = ', ')))
  centres <- traj_group_medians(d$x, d$y, d$group, levels_use)
  if (length(roots) || length(terms)) {
    mk <- rbind(
      if (length(roots)) data.frame(centres[match(roots, centres$group), c('group', 'x', 'y')], role = 'Root'),
      if (length(terms)) data.frame(centres[match(terms, centres$group), c('group', 'x', 'y')], role = 'Terminal')
    )
    mk$role <- factor(mk$role, levels = c('Root', 'Terminal'))
    fills <- c(Root = chr('root_color', '#D7301F'), Terminal = chr('terminal_color', '#252525'))
    p <- p + geom_point(data = mk, aes(x = .data$x, y = .data$y, shape = .data$role), fill = unname(fills[as.character(mk$role)]),
                        colour = 'white', size = num('marker_size', 4.5), stroke = 1) +
      scale_shape_manual(values = c(Root = 23, Terminal = 24), name = 'State', drop = TRUE,
                         guide = guide_legend(order = 5, override.aes = list(fill = unname(fills[levels(droplevels(mk$role))]))))
    layers <- c(layers, 'state_markers')
  }

  # ---- group names (addGroupOutline label) ----
  if (flag('label_show', FALSE) && !is.null(group_col)) {
    lab <- centres
    marked <- lab$group %in% c(roots, terms)
    lab$y[marked] <- lab$y[marked] + 0.045 * span_xy
    dark <- traj_darken(group_cols, num('outline_darken', 0.65))
    p <- p + ggrepel::geom_text_repel(data = lab, aes(x = .data$x, y = .data$y, label = .data$group),
                                      colour = unname(dark[lab$group]), bg.color = 'white', bg.r = 0.18,
                                      fontface = 'bold', size = num('label_size', 3.4), force = 0.3,
                                      min.segment.length = Inf, max.overlaps = 50, seed = 1)
    layers <- c(layers, 'group_labels')
  }

  # ---- theme ----
  ar <- num('aspect_ratio', 1)
  pos <- chr('legend_position', 'right')
  p <- p +
    scale_x_continuous(expand = expansion(mult = 0.04)) +
    scale_y_continuous(expand = expansion(mult = 0.04)) +
    labs(title = chr('title', ''), subtitle = chr('subtitle', ''),
         x = or_auto(chr('xlab'), x_col), y = or_auto(chr('ylab'), y_col)) +
    theme_classic(base_size = num('base_size', 11), base_family = chr('font_family', 'sans')) +
    theme(legend.position = if (flag('legend_show', TRUE)) pos else 'none',
          legend.box = 'vertical',
          legend.box.just = 'left',
          plot.title = element_text(face = 'bold', hjust = 0),
          aspect.ratio = if (ar > 0) ar else NULL)
  if (pos %in% c('top', 'bottom') && color_by == 'pseudotime') {
    p <- p + guides(colour = guide_colourbar(order = 1, barwidth = grid::unit(35, 'mm'), barheight = grid::unit(3.5, 'mm'),
                                             title.position = 'top'))
  }
  source(file.path(repo_root, 'R', 'runtime', 'omicscanvas_theme.R'), local = TRUE)
  p <- omicscanvas_apply_theme(p, params, only = c('title_size', 'axis_label_size', 'legend_text_size', 'legend_title_size',
                                                   'panel_border_show', 'grid_show'))

  width <- num('width', 6.5)
  height <- num('height', 5.5)
  dpi <- num('dpi', 300)
  ggsave(file.path(out, 'result.svg'), p, width = width, height = height, device = svglite::svglite)
  ggsave(file.path(out, 'result.pdf'), p, width = width, height = height, device = grDevices::cairo_pdf)
  ggsave(file.path(out, 'result.png'), p, width = width, height = height, dpi = dpi, device = ragg::agg_png, bg = 'white')

  figure <- list(
    plugin = 'trajectory_dim_plot',
    version = '1.0.0',
    data = list(rows = nrow(d), dropped_rows = dropped,
                mapping = list(id = id_col %||% NA, x = x_col, y = y_col, group = group_col %||% NA,
                               value = value_col %||% NA, lineage_columns = lineage_cols),
                groups = levels_use),
    color_by = color_by,
    pseudotime_scale = if (color_by == 'pseudotime') scale_mode else NA,
    group_colors = as.list(group_cols),
    lineages = if (!is.null(all_curves)) levels(all_curves$lineage) else list(),
    group_graph = list(edges = edges_drawn, threshold = num('group_graph_threshold', 0.01),
                       directed = flag('group_graph_directed', FALSE)),
    velocity = list(mode = if (is.null(vel_tab)) NA else chr('velocity_mode', 'grid'), arrows = n_arrows),
    outline_level = if (flag('outline_show', FALSE)) num('outline_level', 0.85) else NA,
    markers = list(root = roots, terminal = terms),
    layers = layers,
    export = list(width = width, height = height, dpi = dpi,
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', na = 'null'), file.path(out, 'figure.json'))
  log_msg(sprintf('Done: %d cells, %d groups, layers: %s', nrow(d), length(levels_use), paste(layers, collapse = ', ')))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
