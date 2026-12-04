#!/usr/bin/env Rscript
# Module Hub Network: top hub genes of each co-expression module and the strongest
# co-expression edges between them.
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/module_network_plot/plot.R --input edges.csv [--nodes nodes.csv] \
#       --params params.json --output out_dir
#
# input  one row per gene pair: gene1, gene2, weight (adjacency or TOM), optional module
# nodes  optional, one row per gene: gene, module, kME and/or connectivity

suppressPackageStartupMessages({
  library(optparse)
  library(jsonlite)
  library(ggplot2)
})

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

opt <- parse_args(OptionParser(option_list = list(
  make_option('--input', type = 'character'),
  make_option('--nodes', type = 'character'),
  make_option('--params', type = 'character'),
  make_option('--output', type = 'character')
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
unlink(file.path(out, c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'error.json',
                        'data_used.csv', 'nodes_used.csv')), force = TRUE)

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

read_table <- function(path, what = 'Input') {
  if (is.null(path) || !nzchar(path) || !file.exists(path)) fail(paste(what, 'file not found'), path %||% '')
  ext <- tolower(tools::file_ext(path))
  if (ext %in% c('tsv', 'txt')) read.delim(path, check.names = FALSE, stringsAsFactors = FALSE)
  else read.csv(path, check.names = FALSE, stringsAsFactors = FALSE)
}

find_column <- function(df, key, defaults = character(), required = TRUE, table = 'edge') {
  wanted <- c(chr(key, ''), defaults)
  wanted <- wanted[nzchar(wanted)]
  hit <- match(tolower(wanted), tolower(colnames(df)))
  hit <- hit[!is.na(hit)]
  if (length(hit)) return(colnames(df)[hit[1]])
  if (required) fail(sprintf('Column for %s not found in the %s table', key, table), paste(wanted, collapse = ', '),
                     sprintf('Set %s to one of: %s', key, paste(colnames(df), collapse = ', ')))
  NULL
}

rescale01 <- function(v) {
  r <- range(v, na.rm = TRUE)
  if (!all(is.finite(r)) || diff(r) == 0) return(rep(0.5, length(v)))
  (v - r[1]) / diff(r)
}

# Deterministic layouts: every iterative layout starts from a circle, so no RNG is used.
layout_graph <- function(g, algo, w) {
  n <- igraph::vcount(g)
  if (n == 1) return(matrix(c(0, 0), 1))
  circ <- igraph::layout_in_circle(g)
  if (igraph::ecount(g) == 0 || algo == 'circle') return(circ)
  xy <- switch(algo,
               fr = igraph::layout_with_fr(g, coords = circ, weights = w, niter = 1000),
               kk = igraph::layout_with_kk(g, coords = circ, weights = 1.1 - rescale01(w)),
               stress = {
                 if (requireNamespace('graphlayouts', quietly = TRUE)) graphlayouts::layout_with_stress(g, weights = NA)
                 else {
                   log_msg('graphlayouts not installed; using fr')
                   igraph::layout_with_fr(g, coords = circ, weights = w, niter = 1000)
                 }
               })
  xy
}

normalise_xy <- function(xy) {
  xy <- sweep(xy, 2, colMeans(xy))
  s <- max(abs(xy))
  if (s > 0) xy / s else xy
}

main <- function() {
  e_raw <- read_table(opt$input, 'Edge table')
  src <- find_column(e_raw, 'source_column', c('gene1', 'from', 'source', 'fromNode'))
  tgt <- find_column(e_raw, 'target_column', c('gene2', 'to', 'target', 'toNode'))
  wcol <- find_column(e_raw, 'weight_column', c('weight', 'adjacency', 'TOM', 'cor'))
  emod <- find_column(e_raw, 'edge_group_column', c('module'), required = FALSE)
  edges <- data.frame(from = as.character(e_raw[[src]]), to = as.character(e_raw[[tgt]]),
                      weight = suppressWarnings(as.numeric(e_raw[[wcol]])),
                      module = if (is.null(emod)) NA_character_ else as.character(e_raw[[emod]]),
                      stringsAsFactors = FALSE)
  bad <- !is.finite(edges$weight) | is.na(edges$from) | is.na(edges$to)
  self <- edges$from == edges$to
  if (any(bad)) log_msg(sprintf('Dropped %d edges with missing genes or non-numeric weight', sum(bad)))
  if (any(self & !bad)) log_msg(sprintf('Dropped %d self loops', sum(self & !bad)))
  edges <- edges[!bad & !self, , drop = FALSE]
  if (any(edges$weight < 0)) {
    log_msg(sprintf('%d negative weights: absolute values used', sum(edges$weight < 0)))
    edges$weight <- abs(edges$weight)
  }
  if (!nrow(edges)) fail('No usable edges', '', 'The edge table needs two gene columns and a numeric weight column.')

  # ---- node table (module, kME, connectivity) ----
  genes <- unique(c(edges$from, edges$to))
  nodes <- data.frame(gene = genes, module = NA_character_, kme = NA_real_, connectivity = NA_real_, stringsAsFactors = FALSE)
  if (!is.null(opt$nodes) && nzchar(opt$nodes)) {
    n_raw <- read_table(opt$nodes, 'Node table')
    nid <- find_column(n_raw, 'node_id_column', c('gene', 'gene_name', 'feature', 'name', 'id'), table = 'node')
    nmod <- find_column(n_raw, 'group_column', c('module', 'color', 'colour'), required = FALSE, table = 'node')
    nkme <- find_column(n_raw, 'kme_column', c('kME', 'kme', 'membership', 'MM'), required = FALSE, table = 'node')
    ncon <- find_column(n_raw, 'connectivity_column', c('connectivity', 'kWithin', 'kTotal', 'kIN'), required = FALSE, table = 'node')
    idx <- match(nodes$gene, as.character(n_raw[[nid]]))
    if (!is.null(nmod)) nodes$module <- as.character(n_raw[[nmod]])[idx]
    if (!is.null(nkme)) nodes$kme <- suppressWarnings(as.numeric(n_raw[[nkme]]))[idx]
    if (!is.null(ncon)) nodes$connectivity <- suppressWarnings(as.numeric(n_raw[[ncon]]))[idx]
    if (sum(is.na(idx))) log_msg(sprintf('%d genes in the edge table are missing from the node table', sum(is.na(idx))))
  }
  if (all(is.na(nodes$module)) && !all(is.na(edges$module))) {
    # Module of a gene = most frequent module among its edges (cross-module labels ignored when possible).
    long <- rbind(data.frame(gene = edges$from, module = edges$module), data.frame(gene = edges$to, module = edges$module))
    long <- long[!is.na(long$module), , drop = FALSE]
    tab <- table(long$gene, long$module)
    nodes$module <- colnames(tab)[apply(tab, 1, which.max)][match(nodes$gene, rownames(tab))]
    log_msg('Gene modules taken from the edge table')
  }
  nodes$module[is.na(nodes$module) | !nzchar(nodes$module)] <- 'unassigned'
  # Weighted degree within the full edge table (intramodular when the modules match).
  same <- nodes$module[match(edges$from, nodes$gene)] == nodes$module[match(edges$to, nodes$gene)]
  k_in <- tapply(c(edges$weight[same], edges$weight[same]), c(edges$from[same], edges$to[same]), sum)
  nodes$k_within <- as.numeric(k_in[nodes$gene])
  nodes$k_within[is.na(nodes$k_within)] <- 0
  if (all(is.na(nodes$connectivity))) nodes$connectivity <- nodes$k_within

  if (flag('grey_drop', TRUE)) nodes <- nodes[!tolower(nodes$module) %in% c('grey', 'gray'), , drop = FALSE]
  inc <- chr_vec('groups_include'); exc <- chr_vec('groups_exclude')
  if (length(inc)) nodes <- nodes[nodes$module %in% inc, , drop = FALSE]
  if (length(exc)) nodes <- nodes[!nodes$module %in% exc, , drop = FALSE]
  if (!nrow(nodes)) fail('No genes left after module filtering', '', 'Check groups_include / groups_exclude against the module names.')

  # ---- hubs: top_n genes per module ----
  rank_by <- choice('hub_rank_by', c('kme', 'connectivity'), 'kme')
  if (rank_by == 'kme' && all(is.na(nodes$kme))) {
    log_msg('hub_rank_by = kme but no kME values; ranking by connectivity')
    rank_by <- 'connectivity'
  }
  score <- if (rank_by == 'kme') nodes$kme else nodes$connectivity
  nodes$score <- score
  top_n <- max(1, round(num('top_n', 10)))
  nodes <- nodes[order(nodes$module, -nodes$score), , drop = FALSE]
  nodes$rank <- stats::ave(seq_len(nrow(nodes)), nodes$module, FUN = seq_along)
  must <- chr_vec('selected_labels')
  hubs <- nodes[nodes$rank <= top_n | nodes$gene %in% must, , drop = FALSE]

  # ---- edges among hubs ----
  e <- edges[edges$from %in% hubs$gene & edges$to %in% hubs$gene, , drop = FALSE]
  e$module_from <- hubs$module[match(e$from, hubs$gene)]
  e$module_to <- hubs$module[match(e$to, hubs$gene)]
  e$within <- e$module_from == e$module_to
  if (!flag('cross_module_edges', FALSE)) e <- e[e$within, , drop = FALSE]
  wmin <- num('edge_weight_min', 0)
  if (wmin > 0) e <- e[e$weight >= wmin, , drop = FALSE]
  key <- paste(pmin(e$from, e$to), pmax(e$from, e$to))
  e <- e[!duplicated(key), , drop = FALSE]
  top_edges <- max(1, round(num('top_edges', 200)))
  e <- utils::head(e[order(-e$weight), , drop = FALSE], top_edges)
  if (!flag('isolated_show', TRUE)) hubs <- hubs[hubs$gene %in% c(e$from, e$to), , drop = FALSE]
  if (!nrow(hubs)) fail('No hub genes to draw', '', 'Lower edge_weight_min or turn on isolated_show.')

  modules <- unique(c(intersect(chr_vec('group_order'), hubs$module), sort(unique(hubs$module))))
  is_col <- vapply(modules, function(x) !inherits(try(grDevices::col2rgb(x), silent = TRUE), 'try-error'), logical(1))
  pal <- chr('palette', 'module_names')
  cols <- if (pal == 'module_names' && all(is_col)) stats::setNames(modules, modules) else {
    if (pal == 'module_names') pal <- 'Dynamic'
    stats::setNames(grDevices::hcl.colors(max(3, length(modules)), pal)[seq_along(modules)], modules)
  }
  custom <- unlist(param('group_colors', list()))
  hit <- intersect(names(custom), modules)
  if (length(hit)) cols[hit] <- custom[hit]

  # ---- layout ----
  algo <- choice('layout_algorithm', c('fr', 'kk', 'stress', 'circle'), 'fr')
  mode <- choice('module_layout', c('together', 'separate'), 'together')
  pos <- data.frame(gene = hubs$gene, module = hubs$module, x = 0, y = 0, stringsAsFactors = FALSE)
  titles <- NULL
  if (mode == 'separate') {
    nc <- round(num('facet_ncol', 0))
    if (nc <= 0) nc <- ceiling(sqrt(length(modules)))
    gap <- 2.7
    titles <- data.frame(module = modules, x = 0, y = 0)
    for (i in seq_along(modules)) {
      m <- modules[i]
      vs <- hubs$gene[hubs$module == m]
      em <- e[e$from %in% vs & e$to %in% vs, , drop = FALSE]
      g <- igraph::graph_from_data_frame(em[, c('from', 'to')], directed = FALSE, vertices = data.frame(name = vs))
      xy <- normalise_xy(layout_graph(g, algo, em$weight))
      col <- (i - 1) %% nc
      row <- (i - 1) %/% nc
      pos$x[match(vs, pos$gene)] <- xy[, 1] + col * gap
      pos$y[match(vs, pos$gene)] <- xy[, 2] - row * gap
      titles$x[i] <- col * gap
      titles$y[i] <- -row * gap + 1.35
    }
  } else {
    g <- igraph::graph_from_data_frame(e[, c('from', 'to', 'weight')], directed = FALSE,
                                       vertices = data.frame(name = hubs$gene[order(match(hubs$module, modules))]))
    comp <- igraph::components(g)
    if (comp$no > 1 && algo %in% c('kk', 'stress')) {
      # These layouts spread disconnected components along a line; pack them in a grid instead.
      xy <- matrix(0, igraph::vcount(g), 2)
      ord <- order(-comp$csize)
      nc <- ceiling(sqrt(comp$no))
      for (k in seq_along(ord)) {
        vid <- which(comp$membership == ord[k])
        sg <- igraph::induced_subgraph(g, vid)
        sub_xy <- normalise_xy(layout_graph(sg, algo, igraph::E(sg)$weight)) * sqrt(length(vid) / max(comp$csize))
        xy[vid, ] <- sweep(sub_xy, 2, c(((k - 1) %% nc) * 2.4, -((k - 1) %/% nc) * 2.4), '+')
      }
      xy <- normalise_xy(xy)
    } else {
      xy <- normalise_xy(layout_graph(g, algo, e$weight))
    }
    vn <- igraph::V(g)$name
    pos$x <- xy[match(pos$gene, vn), 1]
    pos$y <- xy[match(pos$gene, vn), 2]
  }
  pos$module <- factor(pos$module, levels = modules)
  size_by <- choice('node_size_by', c('kme', 'connectivity', 'degree', 'none'), 'kme')
  if (size_by == 'kme' && all(is.na(hubs$kme))) size_by <- 'connectivity'
  deg <- table(c(e$from, e$to))
  pos$degree <- as.numeric(deg[pos$gene]); pos$degree[is.na(pos$degree)] <- 0
  pos$kme <- hubs$kme[match(pos$gene, hubs$gene)]
  pos$connectivity <- hubs$connectivity[match(pos$gene, hubs$gene)]
  pos$rank <- hubs$rank[match(pos$gene, hubs$gene)]
  seg <- data.frame(x = pos$x[match(e$from, pos$gene)], y = pos$y[match(e$from, pos$gene)],
                    xend = pos$x[match(e$to, pos$gene)], yend = pos$y[match(e$to, pos$gene)],
                    weight = e$weight, module = ifelse(e$within, e$module_from, 'between'), stringsAsFactors = FALSE)
  write.csv(e, file.path(out, 'data_used.csv'), row.names = FALSE)
  write.csv(pos, file.path(out, 'nodes_used.csv'), row.names = FALSE)

  # ---- draw ----
  base_size <- num('base_size', 11)
  font <- chr('font_family', 'sans')
  edge_col_by <- choice('edge_color_by', c('grey', 'module'), 'grey')
  ew <- c(num('edge_width_min', 0.2), num('edge_width_max', 1.2))
  p <- ggplot()
  if (nrow(seg)) {
    if (edge_col_by == 'module') {
      ecol <- c(cols, between = '#9E9E9E')
      p <- p + geom_segment(data = seg, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend,
                                            linewidth = .data$weight, alpha = .data$weight),
                            colour = unname(ecol[seg$module]), lineend = 'round')
    } else {
      p <- p + geom_segment(data = seg, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend,
                                            linewidth = .data$weight, alpha = .data$weight),
                            colour = chr('edge_color', '#7F7F7F'), lineend = 'round')
    }
    p <- p + scale_linewidth_continuous(range = ew, guide = 'none') +
      scale_alpha_continuous(name = or_auto(chr('edge_legend_title'), 'Edge weight'),
                             range = c(num('edge_alpha_min', 0.15), num('edge_alpha', 0.8)),
                             guide = if (flag('edge_legend_show', TRUE)) guide_legend(order = 3, override.aes = list(linewidth = 1, colour = chr('edge_color', '#7F7F7F'))) else 'none')
  }
  size_title <- switch(size_by, kme = 'kME', connectivity = 'Connectivity', degree = 'Edges shown', none = NULL)
  if (size_by == 'none') {
    p <- p + geom_point(data = pos, aes(x = .data$x, y = .data$y, fill = .data$module), shape = 21,
                        size = num('node_size_max', 6) * 0.7, colour = chr('node_stroke_color', '#1A1A1A'), stroke = num('node_stroke', 0.3))
  } else {
    p <- p + geom_point(data = pos, aes(x = .data$x, y = .data$y, fill = .data$module, size = .data[[size_by]]), shape = 21,
                        colour = chr('node_stroke_color', '#1A1A1A'), stroke = num('node_stroke', 0.3)) +
      scale_size_continuous(name = or_auto(chr('size_legend_title'), size_title), range = c(num('node_size_min', 2), num('node_size_max', 6)),
                            guide = guide_legend(order = 2, override.aes = list(fill = 'grey80')))
  }
  p <- p + scale_fill_manual(values = cols, name = or_auto(chr('legend_title'), 'Module'), drop = TRUE,
                             guide = guide_legend(order = 1, override.aes = list(size = 4)))
  n_lab <- 0
  if (flag('label_show', TRUE)) {
    ltop <- round(num('label_top_n', 0))
    keep_lab <- if (ltop > 0) pos$rank <= ltop | pos$gene %in% must else rep(TRUE, nrow(pos))
    lab <- pos
    lab$label <- ifelse(keep_lab, lab$gene, '')  # unlabelled nodes stay in the data so labels avoid them
    svar <- if (size_by == 'none') rep(0.7, nrow(lab)) else rescale01(lab[[size_by]])
    lab$psize <- num('node_size_min', 2) + svar * (num('node_size_max', 6) - num('node_size_min', 2))
    if (size_by == 'none') lab$psize <- num('node_size_max', 6) * 0.7
    n_lab <- sum(keep_lab)
    face <- if (flag('label_italic', TRUE)) 'italic' else 'plain'
    if (flag('label_repel', TRUE)) {
      p <- p + ggrepel::geom_text_repel(data = lab, aes(x = .data$x, y = .data$y, label = .data$label, point.size = .data$psize),
                                        size = num('label_size', 2.8), fontface = face, family = font,
                                        colour = chr('label_color', '#1A1A1A'), max.overlaps = 30,
                                        segment.size = 0.2, segment.colour = '#808080', box.padding = 0.2, point.padding = 0.05,
                                        min.segment.length = 0.3, max.time = 60, max.iter = 10000)
    } else {
      p <- p + geom_text(data = lab[nzchar(lab$label), , drop = FALSE], aes(x = .data$x, y = .data$y, label = .data$label), size = num('label_size', 2.8),
                         fontface = face, family = font, colour = chr('label_color', '#1A1A1A'), vjust = -1)
    }
  }
  if (!is.null(titles)) {
    p <- p + geom_text(data = titles, aes(x = .data$x, y = .data$y, label = .data$module), fontface = 'bold',
                       size = base_size * 0.32, family = font, vjust = 0)
  }
  title_txt <- chr('title', '')
  sub_auto <- sprintf('Top %d hub genes per module by %s; %d edges%s', top_n, if (rank_by == 'kme') 'kME' else 'connectivity',
                      nrow(e), if (nrow(e) >= top_edges) sprintf(' (strongest %d)', top_edges) else '')
  sub_txt <- or_auto(chr('subtitle'), if (flag('summary_show', TRUE)) sub_auto else '')
  rx <- range(pos$x); ry <- range(c(pos$y, if (!is.null(titles)) titles$y + 0.25))
  pad <- 0.08 * max(diff(rx), diff(ry), 1)
  legend_show <- flag('legend_show', TRUE)
  p <- p + labs(title = if (nzchar(title_txt)) title_txt else NULL, subtitle = if (nzchar(sub_txt)) sub_txt else NULL) +
    coord_equal(xlim = rx + c(-pad, pad), ylim = ry + c(-pad, pad), clip = 'off') +
    theme_void(base_size = base_size, base_family = font) +
    theme(plot.title = element_text(face = 'bold', size = num('title_size', 13), hjust = 0),
          plot.subtitle = element_text(size = base_size * 0.8, colour = '#4D4D4D', margin = margin(t = 4, b = 6)),
          plot.title.position = 'plot',
          plot.background = element_rect(fill = chr('plot_background', '#FFFFFF'), colour = NA),
          plot.margin = margin(8, 8, 8, 8),
          legend.position = if (legend_show) choice('legend_position', c('right', 'bottom', 'left', 'top'), 'right') else 'none',
          legend.text = element_text(size = num('legend_text_size', 9)),
          legend.title = element_text(size = num('legend_text_size', 9) + 1))

  width <- num('width', 8); height <- num('height', 6.5); dpi <- num('dpi', 300)
  ggsave(file.path(out, 'result.svg'), p, width = width, height = height)
  ggsave(file.path(out, 'result.pdf'), p, width = width, height = height, device = grDevices::cairo_pdf)
  ggsave(file.path(out, 'result.png'), p, width = width, height = height, dpi = dpi, device = ragg::agg_png)

  figure <- list(
    plugin = 'module_network_plot',
    version = '1.0.0',
    data = list(input_edges = nrow(edges), genes = length(genes), hubs = nrow(pos), edges_drawn = nrow(e),
                modules = modules, hubs_per_module = as.list(table(as.character(pos$module))),
                mapping = list(source = src, target = tgt, weight = wcol)),
    selection = list(hub_rank_by = rank_by, top_n = top_n, top_edges = top_edges, edge_weight_min = wmin,
                     cross_module_edges = flag('cross_module_edges', FALSE)),
    layout = list(algorithm = algo, module_layout = mode, start = 'circle (deterministic)'),
    layers = c('edges', 'nodes', if (n_lab) 'labels', if (!is.null(titles)) 'module_titles'),
    export = list(width = width, height = height, dpi = dpi,
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv', 'nodes_used.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', na = 'null'), file.path(out, 'figure.json'))
  log_msg(sprintf('Done: %d hub genes, %d edges, %d modules (%s, %s)', nrow(pos), nrow(e), length(modules), algo, mode))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
