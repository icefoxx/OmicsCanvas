#!/usr/bin/env Rscript
# Cell Communication Network: circle, differential and chord networks of predicted cell-cell communication.
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/cell_communication_network/plot.R --input data.csv --params params.json --output out_dir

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
  make_option('--group_sizes', type = 'character', default = NULL)
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
# Never leave outputs of a previous run next to a failed one.
unlink(file.path(out, c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'error.json', 'data_used.csv', 'run.log')), force = TRUE)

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
# Empty text means "use the automatic value" (the UI sends schema defaults such as "").
or_auto <- function(v, auto) if (nzchar(v)) v else auto
chr_vec <- function(key) {
  v <- unlist(param(key), use.names = FALSE)
  if (is.null(v)) character() else trimws(as.character(v))
}

read_table <- function(path) {
  if (is.null(path) || !file.exists(path)) fail('Input file not found', path %||% '')
  ext <- tolower(tools::file_ext(path))
  if (ext %in% c('tsv', 'txt')) read.delim(path, check.names = FALSE, stringsAsFactors = FALSE)
  else read.csv(path, check.names = FALSE, stringsAsFactors = FALSE)
}

# Column mapping: the mapped name, else the first default that exists (case-insensitive).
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

source(file.path(repo_root, 'R', 'runtime', 'cell_communication_table.R'), local = FALSE)

# Draw the same figure on the SVG, PDF and PNG devices. `draw` prints a ggplot or makes
# grid/base graphics calls.
save_figure <- function(draw, width, height, dpi) {
  family <- chr('font_family', 'sans')
  svglite::svglite(file.path(out, 'result.svg'), width = width, height = height)
  tryCatch(draw(), finally = grDevices::dev.off())
  grDevices::cairo_pdf(file.path(out, 'result.pdf'), width = width, height = height, family = family)
  tryCatch(draw(), finally = grDevices::dev.off())
  ragg::agg_png(file.path(out, 'result.png'), width = width, height = height, units = 'in', res = dpi,
                background = 'white')
  tryCatch(draw(), finally = grDevices::dev.off())
}

measure_label <- function(measure, normalized, diff = FALSE) {
  base <- if (measure == 'count') 'number of interactions' else 'interaction strength'
  if (normalized) base <- paste('share of', base)
  if (diff) paste('Differential', base) else paste0(toupper(substr(base, 1, 1)), substring(base, 2))
}

# Circle layout: groups clockwise from 12 o'clock.
circle_nodes <- function(groups) {
  n <- length(groups)
  theta <- pi / 2 - 2 * pi * (seq_len(n) - 1) / n
  data.frame(group = groups, theta = theta, x = cos(theta), y = sin(theta), stringsAsFactors = FALSE)
}

# Points of a loop drawn outside a node.
loop_path <- function(x, y, theta, r_node, r_loop, n = 40) {
  cx <- x + cos(theta) * (r_node + r_loop * 0.75)
  cy <- y + sin(theta) * (r_node + r_loop * 0.75)
  a <- seq(0, 2 * pi, length.out = n)
  data.frame(x = cx + r_loop * cos(a), y = cy + r_loop * sin(a))
}

circle_polygon <- function(x, y, r, n = 60) {
  a <- seq(0, 2 * pi, length.out = n)
  data.frame(x = x + r * cos(a), y = y + r * sin(a))
}

main <- function() {
  df <- read_table(opt$input)
  x <- cc_read_interactions(df, allowed = c('interactions', 'aggregated'))
  sizes <- cc_read_sizes(opt$group_sizes)
  x <- cc_filter_groups(x, sizes)
  d <- x$d
  groups <- x$groups
  conds <- x$conditions
  plot_type <- chr('plot_type', 'circle')
  if (!plot_type %in% c('circle', 'differential', 'chord')) plot_type <- 'circle'
  measure <- chr('measure', 'count')
  if (!measure %in% c('count', 'strength')) measure <- 'count'
  if (x$mode == 'aggregated') {
    log_msg('Aggregated input: edge values are the sums of ', x$mapping$value, '; measure only changes the legend title')
  }
  normalized <- chr('normalize', 'none') == 'total'

  # Pathway panels
  split <- flag('split_pathways', FALSE) && !all(d$pathway == 'All')
  if (split) {
    pin <- chr_vec('pathways_include')
    tot <- sort(tapply(d$prob, d$pathway, sum), decreasing = TRUE)
    pws <- if (length(pin)) intersect(pin, names(tot)) else head(names(tot), max(1, num('top_n', 4)))
    d <- d[d$pathway %in% pws, , drop = FALSE]
    log_msg('Pathway panels: ', paste(pws, collapse = ', '))
  } else {
    pws <- 'All'
  }
  agg <- cc_aggregate(d, groups, measure = measure, mode = x$mode, by_pathway = split)
  if (!split) agg$pathway <- 'All'
  agg <- cc_normalize(agg, panel_keys = c('condition', 'pathway'))

  if (plot_type == 'differential') {
    if (length(conds) < 2) fail('Differential mode needs two conditions',
                                sprintf('Found condition(s): %s', paste(conds, collapse = ', ')),
                                'Map condition_column to a column with at least two levels, or use plot_type = circle.')
    if (length(conds) > 2) log_msg('Differential mode uses the first two conditions: ', conds[1], ', ', conds[2])
    ref <- conds[1]
    alt <- conds[2]
    a <- agg[agg$condition == ref, c('pathway', 'source', 'target', 'value')]
    b <- agg[agg$condition == alt, c('pathway', 'source', 'target', 'value')]
    m <- merge(a, b, by = c('pathway', 'source', 'target'), all = TRUE, suffixes = c('_ref', '_alt'))
    m[is.na(m)] <- 0
    m$value <- m$value_alt - m$value_ref
    m$condition <- paste(alt, 'vs', ref)
    edges <- m
  } else {
    edges <- agg
  }
  edges$pathway <- factor(edges$pathway, levels = pws)
  edges$condition <- factor(edges$condition, levels = unique(c(conds, edges$condition)))

  # Keep only the strongest fraction of edges per panel (by absolute value).
  top <- num('edge_top_fraction', 1)
  if (top < 1) {
    pk <- paste(edges$condition, edges$pathway)
    keep <- unlist(lapply(split(seq_len(nrow(edges)), pk), function(ix) {
      v <- abs(edges$value[ix])
      nz <- ix[v > 0]
      if (!length(nz)) return(integer())
      cut <- stats::quantile(abs(edges$value[nz]), probs = 1 - top, names = FALSE)
      nz[abs(edges$value[nz]) >= cut]
    }))
    edges$value[-keep] <- 0
  }
  edges <- edges[edges$value != 0, , drop = FALSE]
  if (!flag('self_loop_show', TRUE)) edges <- edges[edges$source != edges$target, , drop = FALSE]
  if (!nrow(edges)) fail('No edges to draw', 'Every sender-receiver value is zero after filtering',
                         'Relax pvalue_threshold, edge_top_fraction or the group/pathway filters.')
  write.csv(edges, file.path(out, 'data_used.csv'), row.names = FALSE)

  cols <- cc_group_colors(groups)
  width <- num('width', 6.5)
  height <- num('height', 5)
  dpi <- num('dpi', 300)
  panel_conds <- levels(droplevels(edges$condition))
  n_cond <- length(panel_conds)
  n_pw <- length(pws)
  title_txt <- if (flag('title_show', TRUE)) {
    or_auto(chr('title', ''), {
      t <- measure_label(measure, normalized, diff = plot_type == 'differential')
      if (plot_type == 'differential') paste0(t, ' (', conds[2], ' vs ', conds[1], ')') else t
    })
  } else ''
  subtitle_txt <- chr('subtitle', '')
  if (x$mode == 'aggregated' && !nzchar(chr('title', '')) && flag('title_show', TRUE)) {
    title_txt <- if (plot_type == 'differential') paste0('Difference in ', x$mapping$value, ' (', conds[2], ' vs ', conds[1], ')') else x$mapping$value
  }
  fam <- chr('font_family', 'sans')
  base_size <- num('base_size', 11)

  if (plot_type == 'chord') {
    draw_chord(edges, groups, cols, panel_conds, pws, title_txt, width, height, dpi)
    write_figure_json(x, edges, plot_type, measure, normalized, width, height, dpi, pws, panel_conds, cols)
    log_msg(sprintf('Done: chord diagram, %d links, %d panel(s)', nrow(edges), length(pws) * length(panel_conds)))
    return(invisible())
  }

  # ---- node geometry ----
  nodes <- circle_nodes(groups)
  r_min <- num('node_size_min', 0.04)
  r_max <- max(r_min, num('node_size_max', 0.11))
  size_rows <- NULL
  if (!is.null(x$sizes) && plot_type != 'differential') {
    size_rows <- x$sizes
  }
  shared <- flag('shared_scale', TRUE)
  node_df <- do.call(rbind, lapply(panel_conds, function(cn) {
    nd <- nodes
    nd$condition <- cn
    if (!is.null(size_rows)) {
      s <- size_rows[size_rows$condition == cn, , drop = FALSE]
      nmax <- if (shared) max(size_rows$n) else max(s$n)
      nd$n <- s$n[match(nd$group, s$group)]
      nd$n[is.na(nd$n)] <- 0
      nd$r <- r_min + (r_max - r_min) * sqrt(nd$n / nmax)
    } else {
      nd$n <- NA
      nd$r <- (r_min + r_max) / 2
    }
    nd
  }))
  node_df <- do.call(rbind, lapply(pws, function(pw) transform(node_df, pathway = pw)))
  node_df$key <- paste(node_df$condition, node_df$pathway, node_df$group, sep = '\r')

  # ---- edge geometry ----
  e <- edges
  e$key_s <- paste(e$condition, e$pathway, e$source, sep = '\r')
  e$key_t <- paste(e$condition, e$pathway, e$target, sep = '\r')
  ns <- node_df[match(e$key_s, node_df$key), ]
  nt <- node_df[match(e$key_t, node_df$key), ]
  dx <- nt$x - ns$x
  dy <- nt$y - ns$y
  len <- sqrt(dx^2 + dy^2)
  len[len == 0] <- 1
  gap <- 0.015
  e$x <- ns$x + dx / len * (ns$r + gap)
  e$y <- ns$y + dy / len * (ns$r + gap)
  e$xend <- nt$x - dx / len * (nt$r + gap)
  e$yend <- nt$y - dy / len * (nt$r + gap)
  e$abs_value <- abs(e$value)
  e$colour_key <- if (plot_type == 'differential') ifelse(e$value > 0, 'Increased', 'Decreased') else e$source
  loops <- e[e$source == e$target, , drop = FALSE]
  links <- e[e$source != e$target, , drop = FALSE]

  # Edge width: linear in |value|, shared across panels unless shared_scale = false.
  w_min <- num('edge_width_min', 0.3)
  w_max <- max(w_min, num('edge_width_max', 3))
  pk_e <- paste(e$condition, e$pathway)
  vmax_panel <- tapply(e$abs_value, pk_e, max)
  scale_width <- function(dd) {
    vmax <- if (shared) max(e$abs_value) else vmax_panel[paste(dd$condition, dd$pathway)]
    w_min + (w_max - w_min) * dd$abs_value / vmax
  }
  links$lw <- scale_width(links)
  loops$lw <- scale_width(loops)
  r_loop <- r_max * 0.55
  loop_paths <- if (nrow(loops)) do.call(rbind, lapply(seq_len(nrow(loops)), function(i) {
    nd <- node_df[match(loops$key_s[i], node_df$key), ]
    lp <- loop_path(nd$x, nd$y, nd$theta, nd$r, r_loop)
    lp$id <- i
    lp$condition <- loops$condition[i]
    lp$pathway <- loops$pathway[i]
    lp$colour_key <- loops$colour_key[i]
    lp$lw <- loops$lw[i]
    lp$abs_value <- loops$abs_value[i]
    lp
  })) else NULL

  node_poly <- do.call(rbind, lapply(seq_len(nrow(node_df)), function(i) {
    cp <- circle_polygon(node_df$x[i], node_df$y[i], node_df$r[i])
    cp$id <- i
    cp$group <- node_df$group[i]
    cp$condition <- node_df$condition[i]
    cp$pathway <- node_df$pathway[i]
    cp
  }))

  # ---- labels and limits ----
  label_size <- num('label_size', 3.5)
  lab_width <- num('label_wrap_width', 14)
  node_df$label <- cc_wrap(node_df$group, lab_width)
  loop_space <- if (nrow(loops)) 2 * r_loop * 0.9 else 0
  node_df$lab_r <- 1 + node_df$r + loop_space + 0.05
  node_df$lx <- node_df$lab_r * cos(node_df$theta)
  node_df$ly <- node_df$lab_r * sin(node_df$theta)
  node_df$hjust <- ifelse(cos(node_df$theta) > 0.15, 0, ifelse(cos(node_df$theta) < -0.15, 1, 0.5))
  node_df$vjust <- ifelse(sin(node_df$theta) > 0.9, 0, ifelse(sin(node_df$theta) < -0.9, 1, 0.5))
  # Room for the longest label: convert its width (inches) into data units.
  facet_n <- n_cond * n_pw
  ncol_f <- if (n_pw > 1 && n_cond > 1) n_cond else min(facet_n, if (facet_n <= 3) facet_n else ceiling(sqrt(facet_n)))
  nrow_f <- if (n_pw > 1 && n_cond > 1) n_pw else ceiling(facet_n / ncol_f)
  legend_on <- flag('legend_show', TRUE)
  legend_pos <- chr('legend_position', 'right')
  side_in <- if (legend_on && legend_pos %in% c('right', 'left')) 1.5 else 0
  top_in <- (if (nzchar(title_txt)) 0.35 else 0) + (if (nzchar(subtitle_txt)) 0.25 else 0) +
    (if (facet_n > 1) 0.3 else 0) + (if (legend_on && legend_pos %in% c('top', 'bottom')) 0.7 else 0)
  panel_in <- max(1, min((width - side_in - 0.3) / ncol_f, (height - top_in - 0.3) / nrow_f))
  # Room for the labels: each label's extent converted from inches to data units
  # (data units per inch = 2 * lim / panel_in), solved per label for lim.
  base_lim <- 1 + r_max + loop_space + 0.08
  lim_x <- base_lim
  lim_y <- base_lim
  if (flag('label_show', TRUE)) {
    lines_l <- strsplit(node_df$label, '\n')
    w_in <- vapply(lines_l, function(z) max(nchar(z)), numeric(1)) * label_size * 2.845 * 0.56 / 72 + 0.04
    h_in <- lengths(lines_l) * label_size * 2.845 * 1.15 / 72 + 0.04
    ext_x <- ifelse(node_df$hjust == 0.5, w_in / 2, w_in)
    ext_y <- ifelse(node_df$vjust == 0.5, h_in / 2, h_in)
    lim_x <- max(base_lim, abs(node_df$lx) / pmax(0.3, 1 - 2 * ext_x / panel_in))
    lim_y <- max(base_lim, abs(node_df$ly) + ext_y * 2 * lim_x / panel_in)
  }
  # Same factor levels in every layer so facets keep the requested order.
  fix_levels <- function(dd) {
    if (is.null(dd) || !nrow(dd)) return(dd)
    dd$pathway <- factor(as.character(dd$pathway), levels = pws)
    dd$condition <- factor(as.character(dd$condition), levels = panel_conds)
    dd
  }
  links <- fix_levels(links)
  loop_paths <- fix_levels(loop_paths)
  node_poly <- fix_levels(node_poly)
  node_df <- fix_levels(node_df)

  p <- ggplot()
  if (nrow(links)) {
    p <- p + geom_curve(
      data = links,
      aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend,
          colour = .data$colour_key, linewidth = .data$lw),
      curvature = num('edge_curvature', 0.2), alpha = num('edge_alpha', 0.6), lineend = 'butt',
      arrow = grid::arrow(length = grid::unit(num('arrow_size', 1.6), 'mm'), type = 'closed')
    )
  }
  if (!is.null(loop_paths)) {
    p <- p + geom_path(data = loop_paths, aes(x = .data$x, y = .data$y, group = .data$id,
                                              colour = .data$colour_key, linewidth = .data$lw),
                       alpha = num('edge_alpha', 0.6))
  }
  p <- p + geom_polygon(data = node_poly, aes(x = .data$x, y = .data$y, group = .data$id), fill = cols[node_poly$group],
                        colour = 'grey25', linewidth = 0.3)
  if (flag('label_show', TRUE)) {
    p <- p + geom_text(data = node_df, aes(x = .data$lx, y = .data$ly, label = .data$label,
                                           hjust = .data$hjust, vjust = .data$vjust),
                       size = label_size, family = fam, lineheight = 0.9)
  }
  p <- p + scale_linewidth_identity()
  if (plot_type == 'differential') {
    dcol <- c(Increased = chr('high_color', '#B2182B'), Decreased = chr('low_color', '#2166AC'))
    p <- p + scale_colour_manual(values = dcol, breaks = c('Increased', 'Decreased'),
                                 labels = c(paste('Higher in', conds[2]), paste('Lower in', conds[2])),
                                 name = or_auto(chr('legend_title', ''), 'Change'))
  } else {
    p <- p + scale_colour_manual(values = cols, guide = 'none')
  }
  # Width legend: a few reference widths drawn as a separate key (only with a shared scale).
  if (legend_on && shared) {
    vmax <- max(e$abs_value)
    brks <- pretty(c(0, vmax), n = 3)
    if (measure == 'count' && !normalized && x$mode == 'interactions') brks <- unique(round(brks))
    brks <- brks[brks > 0 & brks <= vmax]
    if (!length(brks)) brks <- signif(vmax, 2)
    key <- data.frame(v = brks)
    p <- p + geom_line(data = data.frame(x = c(NA, NA), y = c(NA, NA), v = c(brks[1], brks[1])),
                       aes(x = .data$x, y = .data$y, alpha = .data$v), na.rm = TRUE,
                       show.legend = c(alpha = TRUE, colour = FALSE)) +
      scale_alpha_continuous(
        name = or_auto(chr('size_legend_title', ''), if (plot_type == 'differential') {
          paste('Absolute change in\n', tolower(substr(measure_label(measure, normalized), 1, 1)),
                substring(measure_label(measure, normalized), 2), sep = '')
        } else if (x$mode == 'aggregated') x$mapping$value else measure_label(measure, normalized)),
        breaks = brks, limits = c(0, vmax), range = c(1, 1),
        labels = format(brks, trim = TRUE, drop0trailing = TRUE),
        guide = guide_legend(override.aes = list(linewidth = w_min + (w_max - w_min) * brks / vmax, colour = 'grey40'),
                             order = 2)
      )
  }
  if (facet_n > 1) {
    if (n_pw > 1 && n_cond > 1) {
      p <- p + facet_grid(rows = vars(.data$pathway), cols = vars(.data$condition))
    } else if (n_pw > 1) {
      p <- p + facet_wrap(vars(.data$pathway), ncol = ncol_f)
    } else {
      p <- p + facet_wrap(vars(.data$condition), ncol = ncol_f)
    }
  }
  p <- p + coord_fixed(xlim = c(-lim_x, lim_x), ylim = c(-lim_y, lim_y), expand = FALSE, clip = 'off') +
    labs(title = if (nzchar(title_txt)) title_txt else NULL, subtitle = if (nzchar(subtitle_txt)) subtitle_txt else NULL) +
    theme_void(base_size = base_size, base_family = fam) +
    theme(
      plot.background = element_rect(fill = 'white', colour = NA),
      plot.title = element_text(size = num('title_size', 13), face = 'bold', hjust = 0, margin = margin(b = 4)),
      plot.subtitle = element_text(hjust = 0, margin = margin(b = 4)),
      strip.text = element_text(size = base_size, face = 'bold', margin = margin(2, 2, 4, 2)),
      legend.position = if (legend_on) legend_pos else 'none',
      legend.text = element_text(size = num('legend_text_size', 9)),
      legend.title = element_text(size = num('legend_title_size', 10)),
      panel.spacing = grid::unit(0.6, 'lines'),
      plot.margin = margin(8, 8, 8, 8)
    )
  if (plot_type == 'differential') {
    p <- p + guides(colour = guide_legend(order = 1, override.aes = list(linewidth = 1.5, alpha = 1)))
  }

  save_figure(function() print(p), width, height, dpi)
  write_figure_json(x, edges, plot_type, measure, normalized, width, height, dpi, pws, panel_conds, cols,
                    nodes = node_df)
  log_msg(sprintf('Done: %d edges, %d groups, %d panel(s)', nrow(edges), length(groups), facet_n))
}

draw_chord <- function(edges, groups, cols, panel_conds, pws, title_txt, width, height, dpi) {
  if (!requireNamespace('circlize', quietly = TRUE)) {
    fail('Package circlize is not installed', 'plot_type = chord needs circlize', 'Install circlize or use plot_type = circle.')
  }
  panels <- expand.grid(pathway = pws, condition = panel_conds, stringsAsFactors = FALSE)
  n <- nrow(panels)
  ncol_f <- if (n <= 3) n else ceiling(sqrt(n))
  nrow_f <- ceiling(n / ncol_f)
  cex <- num('label_size', 3.5) * 2.845 / 12
  fam <- chr('font_family', 'sans')
  alpha <- num('edge_alpha', 0.6)
  self_show <- flag('self_loop_show', TRUE)
  lab_width <- num('label_wrap_width', 14)
  draw <- function() {
    op <- graphics::par(mfrow = c(nrow_f, ncol_f), mar = c(0.4, 0.4, if (n > 1) 1.6 else 0.4, 0.4),
                        oma = c(0, 0, if (nzchar(title_txt)) 2.2 else 0, 0), family = fam, xpd = NA)
    on.exit(graphics::par(op), add = TRUE)
    for (i in seq_len(n)) {
      ee <- edges[as.character(edges$condition) == panels$condition[i] & as.character(edges$pathway) == panels$pathway[i], ]
      used <- groups[groups %in% c(ee$source, ee$target)]
      mat <- matrix(0, length(used), length(used), dimnames = list(used, used))
      for (k in seq_len(nrow(ee))) mat[ee$source[k], ee$target[k]] <- mat[ee$source[k], ee$target[k]] + ee$value[k]
      circlize::circos.clear()
      circlize::circos.par(start.degree = 90, clock.wise = TRUE, gap.degree = 3, points.overflow.warning = FALSE,
                           canvas.xlim = c(-1.25, 1.25), canvas.ylim = c(-1.25, 1.25))
      if (length(used) && sum(mat) > 0) {
        circlize::chordDiagram(
          mat, order = used, grid.col = cols[used], transparency = 1 - alpha,
          directional = 1, direction.type = c('diffHeight', 'arrows'), link.arr.type = 'big.arrow',
          self.link = if (self_show) 2 else 1, annotationTrack = 'grid',
          preAllocateTracks = list(track.height = 0.08), link.sort = TRUE, link.largest.ontop = TRUE
        )
        circlize::circos.track(track.index = 1, bg.border = NA, panel.fun = function(xx, yy) {
          circlize::circos.text(circlize::CELL_META$xcenter, circlize::CELL_META$ylim[1],
                                cc_wrap(circlize::CELL_META$sector.index, lab_width),
                                facing = 'clockwise', niceFacing = TRUE, adj = c(0, 0.5), cex = cex)
        })
      } else {
        graphics::plot.new()
      }
      if (n > 1) {
        lab <- paste(setdiff(c(if (length(pws) > 1) panels$pathway[i], if (length(panel_conds) > 1) panels$condition[i]), 'all'),
                     collapse = ' - ')
        graphics::title(main = lab, cex.main = num('base_size', 11) / 12, font.main = 2, line = 0.3)
      }
      circlize::circos.clear()
    }
    if (nzchar(title_txt)) {
      graphics::mtext(title_txt, side = 3, outer = TRUE, line = 0.6, adj = 0.02, font = 2,
                      cex = num('title_size', 13) / 12)
    }
  }
  save_figure(draw, width, height, dpi)
}

write_figure_json <- function(x, edges, plot_type, measure, normalized, width, height, dpi, pws, panel_conds, cols,
                              nodes = NULL) {
  figure <- list(
    plugin = 'cell_communication_network',
    version = '1.0.0',
    data = list(rows = nrow(x$d), input_mode = x$mode, nonsignificant_rows_dropped = x$n_nonsig,
                mapping = x$mapping, groups = x$groups, conditions = x$conditions,
                groups_removed_min_cells = x$dropped_small),
    plot_type = plot_type,
    measure = measure,
    statistics = list(pvalue_threshold = num('pvalue_threshold', 0.05), normalize = chr('normalize', 'none'),
                      min_cells = num('min_cells', 10),
                      edge_top_fraction = num('edge_top_fraction', 1),
                      reference_condition = if (plot_type == 'differential') x$conditions[1] else NULL),
    panels = list(pathways = pws, conditions = panel_conds),
    edges = nrow(edges),
    max_edge_value = max(abs(edges$value)),
    group_colors = as.list(cols),
    layers = if (plot_type == 'chord') c('chord') else c('node', 'curved_edge', 'self_loop', 'label'),
    export = list(width = width, height = height, dpi = dpi,
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', digits = NA), file.path(out, 'figure.json'))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
