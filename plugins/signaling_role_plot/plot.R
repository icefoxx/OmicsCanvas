#!/usr/bin/env Rscript
# Signaling Role Plot: outgoing/incoming signaling per pathway (heatmap) and per group (scatter).
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/signaling_role_plot/plot.R --input data.csv --params params.json --output out_dir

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

role_palette <- function(name, pattern) {
  if (name == 'auto') name <- switch(pattern, outgoing = 'BuGn', incoming = 'GnBu', 'OrRd')
  if (name == 'Viridis') return(grDevices::hcl.colors(9, 'Viridis', rev = TRUE))
  if (!name %in% rownames(RColorBrewer::brewer.pal.info)) {
    log_msg('Unknown heatmap_palette ', name, ': using BuGn')
    name <- 'BuGn'
  }
  RColorBrewer::brewer.pal(9, name)
}

# Outgoing / incoming strength per condition, group and pathway (+ number of links per group).
compute_roles <- function(df) {
  mode <- cc_parse_mode(df, c('interactions', 'roles'))
  if (mode == 'roles') {
    g <- find_column(df, 'group_column', c('group', 'cell_type', 'identity', 'celltype', 'cluster'))
    pw <- find_column(df, 'pathway_column', c('pathway', 'pathway_name', 'signaling'), required = FALSE)
    oc <- find_column(df, 'outgoing_column', c('outgoing', 'outdeg', 'out_strength'))
    ic <- find_column(df, 'incoming_column', c('incoming', 'indeg', 'in_strength'))
    cond <- find_column(df, 'condition_column', CC_DEFAULTS$condition, required = FALSE)
    r <- data.frame(group = trimws(as.character(df[[g]])),
                    pathway = if (is.null(pw)) 'All' else trimws(as.character(df[[pw]])),
                    outgoing = cc_as_num(df[[oc]]), incoming = cc_as_num(df[[ic]]),
                    condition = if (is.null(cond)) 'all' else trimws(as.character(df[[cond]])),
                    stringsAsFactors = FALSE)
    bad <- !is.finite(r$outgoing) | !is.finite(r$incoming) | !nzchar(r$group)
    if (any(bad)) log_msg(sprintf('Dropped %d role rows with non-numeric strengths or an empty group', sum(bad)))
    r <- r[!bad, , drop = FALSE]
    r$outgoing <- pmax(r$outgoing, 0)
    r$incoming <- pmax(r$incoming, 0)
    pin <- chr_vec('pathways_include')
    pex <- chr_vec('pathways_exclude')
    if (length(pin)) r <- r[r$pathway %in% pin, , drop = FALSE]
    if (length(pex)) r <- r[!r$pathway %in% pex, , drop = FALSE]
    gin <- chr_vec('groups_include')
    gex <- chr_vec('groups_exclude')
    if (length(gin)) r <- r[r$group %in% gin, , drop = FALSE]
    if (length(gex)) r <- r[!r$group %in% gex, , drop = FALSE]
    conds <- unique(r$condition)
    cord <- chr_vec('condition_order')
    if (length(cord)) conds <- intersect(cord, conds)
    r <- r[r$condition %in% conds, , drop = FALSE]
    if (!nrow(r)) fail('No role rows left after filtering', '', 'Check the group, pathway and condition filters.')
    present <- unique(r$group)
    groups <- unique(c(intersect(chr_vec('group_order'), present), if (length(gin)) intersect(gin, present), present))
    if (!is.null(opt$group_sizes)) {
      log_msg('min_cells is applied only to interaction input; the role table is used as given')
    }
    links <- NULL
    return(list(roles = r, links = links, groups = groups, conditions = conds, mode = mode,
                mapping = list(group = g, pathway = pw %||% NA, outgoing = oc, incoming = ic, condition = cond %||% NA),
                n_nonsig = 0, dropped_small = character()))
  }
  x <- cc_read_interactions(df, allowed = c('interactions'))
  x <- cc_filter_groups(x, cc_read_sizes(opt$group_sizes))
  d <- x$d
  o <- stats::aggregate(d$prob, by = list(condition = d$condition, group = d$source, pathway = d$pathway), FUN = sum)
  names(o)[4] <- 'outgoing'
  i <- stats::aggregate(d$prob, by = list(condition = d$condition, group = d$target, pathway = d$pathway), FUN = sum)
  names(i)[4] <- 'incoming'
  r <- merge(o, i, by = c('condition', 'group', 'pathway'), all = TRUE)
  r$outgoing[is.na(r$outgoing)] <- 0
  r$incoming[is.na(r$incoming)] <- 0
  # Number of significant interactions a group takes part in (sender or receiver; self once).
  lk <- do.call(rbind, lapply(x$conditions, function(cn) {
    dd <- d[d$condition == cn, ]
    data.frame(condition = cn, group = x$groups,
               links = vapply(x$groups, function(g) sum(dd$source == g | dd$target == g), numeric(1)),
               stringsAsFactors = FALSE)
  }))
  list(roles = r, links = lk, groups = x$groups, conditions = x$conditions, mode = 'interactions',
       mapping = x$mapping, n_nonsig = x$n_nonsig, dropped_small = x$dropped_small)
}

main <- function() {
  df <- read_table(opt$input)
  rr <- compute_roles(df)
  plot_type <- chr('plot_type', 'heatmap')
  if (!plot_type %in% c('heatmap', 'scatter')) plot_type <- 'heatmap'
  cols <- cc_group_colors(rr$groups)
  width <- num('width', 6.5)
  height <- num('height', 6.5)
  dpi <- num('dpi', 300)
  res <- if (plot_type == 'heatmap') draw_role_heatmap(rr, cols, width, height, dpi) else draw_role_scatter(rr, cols, width, height, dpi)
  figure <- list(
    plugin = 'signaling_role_plot',
    version = '1.0.0',
    data = list(input_mode = rr$mode, role_rows = nrow(rr$roles), nonsignificant_rows_dropped = rr$n_nonsig,
                mapping = rr$mapping, groups = rr$groups, conditions = rr$conditions,
                groups_removed_min_cells = rr$dropped_small),
    plot_type = plot_type,
    statistics = list(strength = 'sum of communication probabilities of significant interactions per group and pathway',
                      pvalue_threshold = num('pvalue_threshold', 0.05), min_cells = num('min_cells', 10),
                      row_scale = flag('row_scale', TRUE)),
    drawn = res,
    group_colors = as.list(cols),
    export = list(width = width, height = height, dpi = dpi, files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', digits = NA), file.path(out, 'figure.json'))
  log_msg('Done: ', plot_type)
}

draw_role_heatmap <- function(rr, cols, width, height, dpi) {
  suppressPackageStartupMessages(library(ComplexHeatmap))
  pattern <- chr('pattern', 'outgoing')
  if (!pattern %in% c('outgoing', 'incoming', 'overall')) pattern <- 'outgoing'
  r <- rr$roles
  r$value <- switch(pattern, outgoing = r$outgoing, incoming = r$incoming, r$outgoing + r$incoming)
  groups <- rr$groups
  conds <- rr$conditions
  tot <- sort(tapply(r$value, r$pathway, sum), decreasing = TRUE)
  tot <- tot[tot > 0]
  if (!length(tot)) fail('No signaling to draw', paste('All', pattern, 'strengths are zero'), 'Check the filters.')
  n_top <- num('top_n', 0)
  pws <- names(tot)
  if (n_top > 0 && length(pws) > n_top) {
    log_msg(sprintf('Showing the %d strongest of %d pathways (top_n)', n_top, length(pws)))
    pws <- head(pws, n_top)
  }
  mats <- lapply(conds, function(cn) {
    m <- matrix(0, length(pws), length(groups), dimnames = list(pws, groups))
    a <- r[r$condition == cn & r$pathway %in% pws & r$group %in% groups, ]
    for (k in seq_len(nrow(a))) m[a$pathway[k], a$group[k]] <- m[a$pathway[k], a$group[k]] + a$value[k]
    m
  })
  names(mats) <- conds
  used <- do.call(rbind, lapply(conds, function(cn) {
    m <- mats[[cn]]
    data.frame(condition = cn, pathway = rep(rownames(m), ncol(m)), group = rep(colnames(m), each = nrow(m)),
               strength = as.vector(m), stringsAsFactors = FALSE)
  }))
  write.csv(used, file.path(out, 'data_used.csv'), row.names = FALSE)
  scale_rows <- flag('row_scale', TRUE)
  disp <- lapply(mats, function(m) {
    if (scale_rows) {
      mx <- apply(m, 1, max)
      m <- sweep(m, 1, ifelse(mx > 0, mx, 1), '/')
    }
    m[m == 0] <- NA
    m
  })
  vmax <- if (scale_rows) 1 else max(unlist(mats))
  pal <- role_palette(chr('heatmap_palette', 'auto'), pattern)
  col_fun <- circlize::colorRamp2(seq(0, vmax, length.out = length(pal)), pal)
  row_ord <- if (flag('cluster_rows', FALSE) && length(pws) > 2) {
    stats::hclust(stats::dist(Reduce(`+`, lapply(disp, function(m) { m[is.na(m)] <- 0; m }))))$order
  } else seq_along(pws)
  col_ord <- if (flag('cluster_columns', FALSE) && length(groups) > 2) {
    stats::hclust(stats::dist(t(Reduce(`+`, mats))))$order
  } else seq_along(groups)
  fam <- chr('font_family', 'sans')
  fs_row <- num('y_axis_text_size', 8)
  fs_col <- num('x_axis_text_size', 9)
  bars <- flag('marginal_bar_show', TRUE)
  top_max <- max(vapply(mats, function(m) max(colSums(m)), numeric(1)))
  right_max <- max(vapply(mats, function(m) max(rowSums(m)), numeric(1)))
  word <- switch(pattern, outgoing = 'Outgoing', incoming = 'Incoming', overall = 'Overall')
  legend_title <- or_auto(chr('legend_title', ''), if (scale_rows) 'Relative strength' else paste(word, 'strength'))
  legend_title <- paste(strwrap(legend_title, 12), collapse = '\n')
  ht_list <- NULL
  for (i in seq_along(conds)) {
    m <- mats[[i]]
    top <- if (bars) HeatmapAnnotation(
      strength = anno_barplot(colSums(m), border = FALSE, height = grid::unit(1.2, 'cm'), ylim = c(0, top_max * 1.05),
                              gp = grid::gpar(fill = cols[colnames(m)], col = NA),
                              axis_param = list(gp = grid::gpar(fontsize = 7, fontfamily = fam))),
      show_annotation_name = FALSE) else NULL
    right <- if (bars) rowAnnotation(
      total = anno_barplot(rowSums(m), border = FALSE, width = grid::unit(1.2, 'cm'), ylim = c(0, right_max * 1.05),
                           gp = grid::gpar(fill = chr('bar_color', '#7F7F7F'), col = NA),
                           axis_param = list(gp = grid::gpar(fontsize = 7, fontfamily = fam))),
      show_annotation_name = FALSE) else NULL
    bottom <- HeatmapAnnotation(group = colnames(m), col = list(group = cols[colnames(m)]), show_legend = FALSE,
                                show_annotation_name = FALSE, simple_anno_size = grid::unit(0.25, 'cm'))
    ht <- Heatmap(
      disp[[i]], name = paste0('role', i), col = col_fun, na_col = chr('na_color', '#FFFFFF'),
      row_order = row_ord, column_order = col_ord, cluster_rows = FALSE, cluster_columns = FALSE,
      rect_gp = grid::gpar(col = NA),
      top_annotation = top, right_annotation = right, bottom_annotation = bottom,
      show_row_names = i == 1, row_names_side = 'left',
      row_names_gp = grid::gpar(fontsize = fs_row, fontfamily = fam),
      column_names_gp = grid::gpar(fontsize = fs_col, fontfamily = fam), column_names_rot = num('x_axis_text_angle', 90),
      column_title = if (length(conds) > 1) conds[i] else NULL,
      column_title_gp = grid::gpar(fontsize = num('base_size', 11), fontface = 'bold', fontfamily = fam),
      show_heatmap_legend = i == 1 && flag('legend_show', TRUE),
      heatmap_legend_param = list(title = legend_title, title_gp = grid::gpar(fontsize = num('legend_title_size', 10), fontfamily = fam),
                                  labels_gp = grid::gpar(fontsize = num('legend_text_size', 9), fontfamily = fam),
                                  legend_height = grid::unit(2.5, 'cm'), border = FALSE)
    )
    ht_list <- if (is.null(ht_list)) ht else ht_list + ht
  }
  title_txt <- if (flag('title_show', TRUE)) or_auto(chr('title', ''), paste(word, 'signaling patterns')) else ''
  subtitle_txt <- chr('subtitle', '')
  side <- chr('legend_position', 'right')
  if (!side %in% c('right', 'left', 'top', 'bottom')) side <- 'right'
  draw_fun <- function() {
    top_pad <- (if (nzchar(title_txt)) 0.32 else 0.08) + (if (nzchar(subtitle_txt)) 0.22 else 0)
    ComplexHeatmap::draw(ht_list, heatmap_legend_side = side, ht_gap = grid::unit(0.5, 'cm'),
                         padding = grid::unit(c(0.08, 0.12, top_pad, 0.25), 'in'))
    if (nzchar(title_txt)) grid::grid.text(title_txt, x = grid::unit(0.12, 'in'), y = grid::unit(1, 'npc') - grid::unit(0.08, 'in'),
                                           just = c('left', 'top'),
                                           gp = grid::gpar(fontsize = num('title_size', 13), fontface = 'bold', fontfamily = fam))
    if (nzchar(subtitle_txt)) grid::grid.text(subtitle_txt, x = grid::unit(0.12, 'in'),
                                              y = grid::unit(1, 'npc') - grid::unit(if (nzchar(title_txt)) 0.34 else 0.08, 'in'),
                                              just = c('left', 'top'), gp = grid::gpar(fontsize = num('base_size', 11), fontfamily = fam))
  }
  save_figure(draw_fun, width, height, dpi)
  list(pattern = pattern, pathways = pws, row_scaled = scale_rows)
}

draw_role_scatter <- function(rr, cols, width, height, dpi) {
  r <- rr$roles
  agg <- stats::aggregate(cbind(outgoing, incoming) ~ condition + group, data = r, FUN = sum)
  agg <- agg[agg$group %in% rr$groups, ]
  if (!is.null(rr$links)) {
    agg <- merge(agg, rr$links, by = c('condition', 'group'), all.x = TRUE)
    agg$links[is.na(agg$links)] <- 0
    size_title <- 'Interactions'
  } else {
    agg$links <- agg$outgoing + agg$incoming
    size_title <- 'Total strength'
  }
  conds <- rr$conditions
  agg$condition <- factor(agg$condition, levels = conds)
  agg$group <- factor(agg$group, levels = rr$groups)
  agg <- agg[order(agg$condition, agg$group), ]
  write.csv(agg, file.path(out, 'data_used.csv'), row.names = FALSE)
  layout <- chr('comparison_layout', 'panels')
  if (!layout %in% c('panels', 'arrows')) layout <- 'panels'
  compare <- length(conds) > 1
  fam <- chr('font_family', 'sans')
  psize <- num('point_size', 6)
  lab_show <- flag('label_show', TRUE)
  lab_size <- num('label_size', 3.2)
  p <- ggplot(agg, aes(x = .data$outgoing, y = .data$incoming))
  if (compare && layout == 'arrows') {
    ref <- agg[agg$condition == conds[1], ]
    alt <- agg[agg$condition == conds[2], ]
    if (length(conds) > 2) log_msg('Arrows join the first two conditions: ', conds[1], ' -> ', conds[2])
    seg <- merge(ref, alt, by = 'group', suffixes = c('_ref', '_alt'))
    # Stop each arrow just short of the second point so the head stays visible.
    rx <- max(diff(range(c(agg$outgoing, 0))), 1e-12)
    ry <- max(diff(range(c(agg$incoming, 0))), 1e-12)
    len <- sqrt(((seg$outgoing_alt - seg$outgoing_ref) / rx)^2 + ((seg$incoming_alt - seg$incoming_ref) / ry)^2)
    shrink <- ifelse(len > 0, pmax(0, len - 0.015) / len, 1)
    seg$x_end <- seg$outgoing_ref + (seg$outgoing_alt - seg$outgoing_ref) * shrink
    seg$y_end <- seg$incoming_ref + (seg$incoming_alt - seg$incoming_ref) * shrink
    seg <- seg[len > 0.03, , drop = FALSE]
    agg2 <- agg[agg$condition %in% conds[1:2], ]
    p <- p + geom_point(data = agg2, aes(size = .data$links, fill = .data$group, shape = .data$condition),
                        colour = 'grey20', stroke = 0.4, alpha = num('point_alpha', 0.85)) +
      geom_segment(data = seg, aes(x = .data$outgoing_ref, y = .data$incoming_ref, xend = .data$x_end, yend = .data$y_end),
                   colour = chr('arrow_color', '#262626'), linewidth = 0.45, inherit.aes = FALSE,
                   arrow = grid::arrow(length = grid::unit(num('arrow_size', 2), 'mm'), type = 'closed')) +
      scale_shape_manual(values = c(21, 24)[seq_along(conds[1:2])], name = or_auto(chr('legend_title', ''), 'Condition'),
                         guide = guide_legend(order = 1, override.aes = list(size = 3.5, fill = 'grey70')))
    # Labels on the second condition; empty labels on the reference points so labels avoid them too.
    lab_df <- agg2
    lab_df$group_label <- ifelse(lab_df$condition == conds[2], as.character(lab_df$group), '')
  } else {
    p <- p + geom_point(aes(size = .data$links, fill = .data$group), shape = 21, colour = 'grey20', stroke = 0.4,
                        alpha = num('point_alpha', 0.85))
    lab_df <- agg
    lab_df$group_label <- as.character(lab_df$group)
    if (compare) p <- p + facet_wrap(vars(.data$condition), nrow = 1)
  }
  if (lab_show) {
    p <- p + ggrepel::geom_text_repel(data = lab_df, aes(label = .data$group_label, colour = .data$group), size = lab_size,
                                      point.size = 4, point.padding = 0.2,
                                      family = fam, max.overlaps = 30, box.padding = 0.4, min.segment.length = 0.2,
                                      show.legend = FALSE)
  }
  lab_cols <- vapply(cols, function(cl) grDevices::adjustcolor(cl, red.f = 0.75, green.f = 0.75, blue.f = 0.75), character(1))
  p <- p + scale_fill_manual(values = cols, guide = 'none') +
    scale_colour_manual(values = lab_cols, guide = 'none') +
    scale_size_continuous(range = c(psize * 0.35, psize), limits = c(0, max(agg$links)), name = size_title,
                          breaks = function(lim) { b <- pretty(lim, n = 4); b[b > 0 & b <= lim[2]] },
                          guide = guide_legend(order = 2, override.aes = list(fill = 'grey70'))) +
    scale_x_continuous(expand = expansion(mult = c(0.06, 0.12))) +
    scale_y_continuous(expand = expansion(mult = c(0.06, 0.12))) +
    labs(x = or_auto(chr('xlab', ''), 'Outgoing interaction strength'),
         y = or_auto(chr('ylab', ''), 'Incoming interaction strength'),
         title = if (flag('title_show', TRUE) && nzchar(chr('title', ''))) chr('title', '') else if (flag('title_show', TRUE)) {
           if (compare && layout == 'arrows') paste('Signaling roles:', conds[1], '→', conds[2]) else 'Signaling roles'
         } else NULL,
         subtitle = if (nzchar(chr('subtitle', ''))) chr('subtitle', '') else NULL) +
    theme_classic(base_size = num('base_size', 11), base_family = fam) +
    theme(
      plot.title = element_text(size = num('title_size', 13), face = 'bold', hjust = 0),
      plot.title.position = 'plot',
      strip.background = element_blank(),
      strip.text = element_text(face = 'bold', size = num('base_size', 11)),
      legend.position = if (flag('legend_show', TRUE)) chr('legend_position', 'right') else 'none',
      legend.text = element_text(size = num('legend_text_size', 9)),
      legend.title = element_text(size = num('legend_title_size', 10)),
      panel.grid.major = if (flag('grid_show', FALSE)) element_line(colour = 'grey90', linewidth = 0.3) else element_blank()
    )
  save_figure(function() print(p), width, height, dpi)
  list(layout = if (compare) layout else 'single', size = size_title)
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
