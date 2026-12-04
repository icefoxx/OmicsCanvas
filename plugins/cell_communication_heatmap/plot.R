#!/usr/bin/env Rscript
# Cell Communication Heatmap: sender x receiver matrices, their difference, and ligand-receptor bubbles.
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/cell_communication_heatmap/plot.R --input data.csv --params params.json --output out_dir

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

measure_label <- function(measure, normalized, mode, value_col) {
  if (mode == 'aggregated') return(value_col)
  base <- if (measure == 'count') 'Number of interactions' else 'Interaction strength'
  if (normalized) base <- paste0('Share of ', tolower(substr(base, 1, 1)), substring(base, 2))
  base
}

seq_palette <- function(name, plot_type) {
  if (name == 'auto') name <- if (plot_type == 'bubble') 'Spectral' else 'Reds'
  if (name == 'Viridis') return(grDevices::hcl.colors(9, 'Viridis'))
  if (!name %in% rownames(RColorBrewer::brewer.pal.info)) {
    log_msg('Unknown heatmap_palette ', name, ': using Reds')
    name <- 'Reds'
  }
  cols <- RColorBrewer::brewer.pal(9, name)
  # Diverging brewer palettes run high -> low; reverse so the low value is blue.
  if (RColorBrewer::brewer.pal.info[name, 'category'] == 'div') cols <- rev(cols)
  cols
}

fmt_value <- function(v, measure, mode) {
  ifelse(is.na(v) | v == 0, '',
         if (measure == 'count' && mode == 'interactions' && chr('normalize', 'none') == 'none') {
           format(round(v), trim = TRUE)
         } else {
           formatC(v, digits = 2, format = 'g')
         })
}

order_index <- function(m, by_rows) {
  mm <- if (by_rows) m else t(m)
  if (nrow(mm) < 3) return(seq_len(nrow(mm)))
  stats::hclust(stats::dist(mm))$order
}

main <- function() {
  df <- read_table(opt$input)
  plot_type <- chr('plot_type', 'matrix')
  if (!plot_type %in% c('matrix', 'differential', 'bubble')) plot_type <- 'matrix'
  x <- cc_read_interactions(df, allowed = c('interactions', 'aggregated'), need_lr = plot_type == 'bubble')
  if (plot_type == 'bubble' && x$mode != 'interactions') {
    fail('Bubble mode needs the ligand-receptor table', 'input_mode resolved to aggregated',
         'Use a table with one row per ligand-receptor pair (prob, pval, ligand, receptor), or plot_type = matrix.')
  }
  sizes <- cc_read_sizes(opt$group_sizes)
  x <- cc_filter_groups(x, sizes)
  groups <- x$groups
  conds <- x$conditions
  measure <- chr('measure', 'count')
  if (!measure %in% c('count', 'strength')) measure <- 'count'
  normalized <- chr('normalize', 'none') == 'total'
  cols <- cc_group_colors(groups)
  senders <- groups
  receivers <- groups
  sin <- chr_vec('sources_include')
  tin <- chr_vec('targets_include')
  if (length(sin)) senders <- intersect(c(sin[sin %in% groups]), groups[groups %in% sin])
  if (length(tin)) receivers <- intersect(c(tin[tin %in% groups]), groups[groups %in% tin])
  if (!length(senders) || !length(receivers)) fail('No senders or receivers left', 'sources_include / targets_include match no group',
                                                   paste('Groups:', paste(groups, collapse = ', ')))
  width <- num('width', 6.5)
  height <- num('height', 5.5)
  dpi <- num('dpi', 300)
  fam <- chr('font_family', 'sans')
  base_size <- num('base_size', 11)

  if (plot_type == 'bubble') {
    res <- draw_bubble(x, senders, receivers, conds, width, height, dpi)
  } else {
    res <- draw_matrix(x, groups, senders, receivers, conds, cols, plot_type, measure, normalized, width, height, dpi)
  }
  figure <- list(
    plugin = 'cell_communication_heatmap',
    version = '1.0.0',
    data = list(rows = nrow(x$d), input_mode = x$mode, nonsignificant_rows_dropped = x$n_nonsig,
                mapping = x$mapping, groups = groups, senders = senders, receivers = receivers,
                conditions = conds, groups_removed_min_cells = x$dropped_small),
    plot_type = plot_type,
    measure = if (plot_type == 'bubble') 'probability' else measure,
    statistics = list(pvalue_threshold = num('pvalue_threshold', 0.05), normalize = chr('normalize', 'none'),
                      min_cells = num('min_cells', 10),
                      reference_condition = if (plot_type == 'differential') conds[1] else NULL),
    drawn = res,
    group_colors = as.list(cols),
    export = list(width = width, height = height, dpi = dpi,
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', digits = NA), file.path(out, 'figure.json'))
  log_msg('Done: ', plot_type)
}

draw_matrix <- function(x, groups, senders, receivers, conds, cols, plot_type, measure, normalized, width, height, dpi) {
  suppressPackageStartupMessages(library(ComplexHeatmap))
  agg <- cc_aggregate(x$d, groups, measure = measure, mode = x$mode, by_pathway = FALSE)
  agg <- cc_normalize(agg, panel_keys = 'condition')
  to_mat <- function(cn) {
    a <- agg[agg$condition == cn, ]
    m <- matrix(0, length(groups), length(groups), dimnames = list(groups, groups))
    m[cbind(a$source, a$target)] <- a$value
    m[senders, receivers, drop = FALSE]
  }
  if (plot_type == 'differential') {
    if (length(conds) < 2) fail('Differential mode needs two conditions', paste('Found:', paste(conds, collapse = ', ')),
                                'Map condition_column to a column with two levels, or use plot_type = matrix.')
    if (length(conds) > 2) log_msg('Differential mode uses the first two conditions: ', conds[1], ', ', conds[2])
    mats <- list(to_mat(conds[2]) - to_mat(conds[1]))
    names(mats) <- paste(conds[2], 'vs', conds[1])
  } else {
    mats <- lapply(conds, to_mat)
    names(mats) <- conds
  }
  used <- do.call(rbind, lapply(names(mats), function(nm) {
    m <- mats[[nm]]
    data.frame(panel = nm, source = rep(rownames(m), ncol(m)), target = rep(colnames(m), each = nrow(m)),
               value = as.vector(m), stringsAsFactors = FALSE)
  }))
  write.csv(used, file.path(out, 'data_used.csv'), row.names = FALSE)
  if (all(used$value == 0)) fail('Nothing to draw', 'Every sender-receiver value is zero after filtering',
                                 'Relax pvalue_threshold or the group/pathway filters.')

  # Ordering: group order, or clustering of the summed (absolute) matrix so panels align.
  total <- Reduce(`+`, lapply(mats, abs))
  row_ord <- if (flag('cluster_rows', FALSE)) order_index(total, TRUE) else seq_len(nrow(total))
  col_ord <- if (flag('cluster_columns', FALSE)) order_index(total, FALSE) else seq_len(ncol(total))

  lab <- measure_label(measure, normalized, x$mode, x$mapping$value)
  if (plot_type == 'differential') {
    lim <- max(abs(unlist(mats)))
    col_fun <- circlize::colorRamp2(c(-lim, 0, lim), c(chr('low_color', '#2166AC'), chr('mid_color', '#FFFFFF'),
                                                     chr('high_color', '#B2182B')))
    legend_title <- or_auto(chr('legend_title', ''), paste0('Change in\n', tolower(substr(lab, 1, 1)), substring(lab, 2)))
  } else {
    vmax <- max(unlist(mats))
    pal <- seq_palette(chr('heatmap_palette', 'auto'), plot_type)
    col_fun <- circlize::colorRamp2(seq(0, vmax, length.out = length(pal)), pal)
    legend_title <- or_auto(chr('legend_title', ''), lab)
  }
  legend_title <- paste(strwrap(legend_title, 16), collapse = '\n')
  fs_row <- num('y_axis_text_size', 9)
  fs_col <- num('x_axis_text_size', 9)
  angle <- num('x_axis_text_angle', 90)
  bars <- flag('marginal_bar_show', TRUE)
  show_val <- flag('show_value', FALSE)
  na_col <- chr('na_color', '#FFFFFF')
  fam <- chr('font_family', 'sans')
  bar_max_col <- max(vapply(mats, function(m) max(abs(colSums(m))), numeric(1)))
  bar_max_row <- max(vapply(mats, function(m) max(abs(rowSums(m))), numeric(1)))
  sign_fill <- function(v) ifelse(v >= 0, chr('high_color', '#B2182B'), chr('low_color', '#2166AC'))

  make_ht <- function(i) {
    m <- mats[[i]]
    disp <- m
    disp[disp == 0] <- NA
    cs <- colSums(m)
    rs <- rowSums(m)
    diff <- plot_type == 'differential'
    top <- if (bars) {
      HeatmapAnnotation(
        incoming = anno_barplot(cs, border = FALSE, height = grid::unit(1.4, 'cm'),
                                gp = grid::gpar(fill = if (diff) sign_fill(cs) else cols[colnames(m)], col = NA),
                                ylim = if (diff) c(-1, 1) * bar_max_col * 1.05 else c(0, bar_max_col * 1.05),
                                axis_param = list(gp = grid::gpar(fontsize = 7, fontfamily = fam))),
        show_annotation_name = FALSE)
    } else NULL
    right <- if (bars) {
      rowAnnotation(
        outgoing = anno_barplot(rs, border = FALSE, width = grid::unit(1.4, 'cm'),
                                gp = grid::gpar(fill = if (diff) sign_fill(rs) else cols[rownames(m)], col = NA),
                                ylim = if (diff) c(-1, 1) * bar_max_row * 1.05 else c(0, bar_max_row * 1.05),
                                axis_param = list(gp = grid::gpar(fontsize = 7, fontfamily = fam))),
        show_annotation_name = FALSE)
    } else NULL
    bottom <- HeatmapAnnotation(group = colnames(m), col = list(group = cols[colnames(m)]),
                                show_legend = FALSE, show_annotation_name = FALSE,
                                simple_anno_size = grid::unit(0.25, 'cm'))
    left <- if (i == 1) rowAnnotation(group = rownames(m), col = list(group = cols[rownames(m)]),
                                      show_legend = FALSE, show_annotation_name = FALSE,
                                      simple_anno_size = grid::unit(0.25, 'cm')) else NULL
    Heatmap(
      disp, name = paste0('ht', i), col = col_fun, na_col = na_col,
      row_order = row_ord, column_order = col_ord, cluster_rows = FALSE, cluster_columns = FALSE,
      rect_gp = grid::gpar(col = chr('border_color', '#FFFFFF'), lwd = 0.6),
      top_annotation = top, right_annotation = right, bottom_annotation = bottom, left_annotation = left,
      show_row_names = i == 1, row_names_side = 'left',
      row_names_gp = grid::gpar(fontsize = fs_row, fontfamily = fam),
      column_names_gp = grid::gpar(fontsize = fs_col, fontfamily = fam), column_names_rot = angle,
      column_title = if (length(mats) > 1 || plot_type == 'differential') names(mats)[i] else NULL,
      column_title_gp = grid::gpar(fontsize = num('base_size', 11), fontface = 'bold', fontfamily = fam),
      row_title = if (i == 1) 'Sender' else NULL,
      row_title_gp = grid::gpar(fontsize = num('base_size', 11), fontfamily = fam),
      show_heatmap_legend = i == 1 && flag('legend_show', TRUE),
      heatmap_legend_param = list(title = legend_title, title_gp = grid::gpar(fontsize = num('legend_title_size', 10), fontfamily = fam),
                                  labels_gp = grid::gpar(fontsize = num('legend_text_size', 9), fontfamily = fam),
                                  legend_height = grid::unit(3, 'cm'), border = FALSE),
      cell_fun = if (show_val) function(j, ii, xx, yy, w, h, fill) {
        v <- m[ii, j]
        if (v != 0) {
          rgb <- grDevices::col2rgb(fill)
          lum <- (0.299 * rgb[1] + 0.587 * rgb[2] + 0.114 * rgb[3]) / 255
          grid::grid.text(fmt_value(v, measure, x$mode), xx, yy,
                          gp = grid::gpar(fontsize = num('value_text_size', 7), fontfamily = fam,
                                          col = if (lum < 0.5) 'white' else 'black'))
        }
      } else NULL
    )
  }
  ht_list <- NULL
  for (i in seq_along(mats)) ht_list <- if (is.null(ht_list)) make_ht(i) else ht_list + make_ht(i)
  title_txt <- if (flag('title_show', TRUE)) or_auto(chr('title', ''), if (plot_type == 'differential') {
    paste0('Differential ', tolower(substr(lab, 1, 1)), substring(lab, 2))
  } else lab) else ''
  subtitle_txt <- chr('subtitle', '')
  pos <- chr('legend_position', 'right')
  side <- if (pos %in% c('right', 'left', 'top', 'bottom')) pos else 'right'
  draw_fun <- function() {
    top_pad <- (if (nzchar(title_txt)) 0.32 else 0.08) + (if (nzchar(subtitle_txt)) 0.22 else 0)
    ComplexHeatmap::draw(ht_list, heatmap_legend_side = side, ht_gap = grid::unit(0.6, 'cm'),
                         column_title = 'Receiver', column_title_side = 'bottom',
                         column_title_gp = grid::gpar(fontsize = num('base_size', 11), fontfamily = fam),
                         padding = grid::unit(c(0.08, 0.12, top_pad, 0.25), 'in'))
    if (nzchar(title_txt)) {
      grid::grid.text(title_txt, x = grid::unit(0.12, 'in'), y = grid::unit(1, 'npc') - grid::unit(0.08, 'in'),
                      just = c('left', 'top'),
                      gp = grid::gpar(fontsize = num('title_size', 13), fontface = 'bold', fontfamily = fam))
    }
    if (nzchar(subtitle_txt)) {
      grid::grid.text(subtitle_txt, x = grid::unit(0.12, 'in'),
                      y = grid::unit(1, 'npc') - grid::unit(if (nzchar(title_txt)) 0.34 else 0.08, 'in'),
                      just = c('left', 'top'), gp = grid::gpar(fontsize = num('base_size', 11), fontfamily = fam))
    }
  }
  save_figure(draw_fun, width, height, dpi)
  list(panels = names(mats), max_abs_value = max(abs(unlist(mats))), legend_title = legend_title)
}

draw_bubble <- function(x, senders, receivers, conds, width, height, dpi) {
  d <- x$d
  d <- d[d$source %in% senders & d$target %in% receivers, , drop = FALSE]
  if (all(is.na(d$lr))) d$lr <- d$pathway
  if (!nrow(d)) fail('No interactions between the selected senders and receivers',
                     'sources_include / targets_include', 'Choose other groups.')
  # Strongest ligand-receptor pairs
  pair_max <- sort(tapply(d$prob, d$lr, max), decreasing = TRUE)
  n_top <- max(1, num('top_n', 25))
  keep_lr <- head(names(pair_max), n_top)
  if (length(pair_max) > n_top) log_msg(sprintf('Showing the %d strongest of %d ligand-receptor pairs (top_n)', n_top, length(pair_max)))
  d <- d[d$lr %in% keep_lr, , drop = FALSE]
  d$pair <- paste(d$source, '→', d$target)
  pair_levels <- unlist(lapply(senders, function(s) paste(s, '→', receivers)))
  d$pair <- factor(d$pair, levels = pair_levels[pair_levels %in% d$pair])
  # rows: by pathway then strength
  pw_tot <- sort(tapply(d$prob, d$pathway, sum), decreasing = TRUE)
  lr_tab <- unique(d[c('lr', 'pathway')])
  lr_tab$pw_rank <- match(lr_tab$pathway, names(pw_tot))
  lr_tab$max <- pair_max[lr_tab$lr]
  lr_tab <- lr_tab[order(lr_tab$pw_rank, -lr_tab$max), ]
  d$lr <- factor(d$lr, levels = rev(unique(lr_tab$lr)))
  d$pathway <- factor(d$pathway, levels = names(pw_tot))
  has_p <- any(!is.na(d$pval))
  if (has_p) {
    d$p_class <- cut(d$pval, breaks = c(-Inf, 0.01, 0.05, Inf), labels = c('p < 0.01', '0.01 ≤ p < 0.05', 'p ≥ 0.05'),
                     right = FALSE)
    d$p_class[is.na(d$p_class)] <- 'p < 0.01'
  } else {
    d$p_class <- factor('all')
  }
  d$condition <- factor(d$condition, levels = conds)
  write.csv(d, file.path(out, 'data_used.csv'), row.names = FALSE)
  compare <- length(conds) > 1
  # Few sender-receiver columns in comparison mode: horizontal, wrapped strip labels.
  horizontal_strips <- compare && nlevels(droplevels(d$pair)) <= 6
  if (horizontal_strips) {
    lv <- levels(droplevels(d$pair))
    lab <- gsub(' \u2192 ', ' \u2192\n', lv)
    d$pair <- factor(gsub(' \u2192 ', ' \u2192\n', as.character(d$pair)), levels = lab)
  }
  pal <- seq_palette(chr('heatmap_palette', 'auto'), 'bubble')
  fam <- chr('font_family', 'sans')
  base_size <- num('base_size', 11)
  psize <- num('point_size', 4)
  size_vals <- c('p < 0.01' = psize, '0.01 ≤ p < 0.05' = psize * 0.65, 'p ≥ 0.05' = psize * 0.35, all = psize * 0.8)
  xvar <- if (compare) 'condition' else 'pair'
  p <- ggplot(d, aes(x = .data[[xvar]], y = .data$lr)) +
    geom_point(aes(size = .data$p_class, fill = .data$prob), shape = 21, colour = 'grey30', stroke = 0.25) +
    scale_fill_gradientn(colours = pal, name = or_auto(chr('legend_title', ''), 'Commun.\nprob.'),
                         guide = guide_colourbar(order = 1, barheight = grid::unit(2.6, 'cm'))) +
    scale_size_manual(values = size_vals, name = if (has_p) 'P-value' else NULL, drop = TRUE,
                      guide = if (has_p) guide_legend(order = 2) else 'none') +
    labs(x = NULL, y = NULL)
  split <- flag('split_pathways', FALSE)
  if (compare) {
    p <- p + facet_grid(rows = if (split) vars(.data$pathway) else NULL, cols = vars(.data$pair),
                        scales = 'free', space = 'free', switch = 'both')
  } else if (split) {
    p <- p + facet_grid(rows = vars(.data$pathway), scales = 'free_y', space = 'free_y', switch = 'y')
  }
  title_txt <- if (flag('title_show', TRUE)) or_auto(chr('title', ''), 'Ligand-receptor communication') else ''
  angle <- num('x_axis_text_angle', 90)
  p <- p + labs(title = if (nzchar(title_txt)) title_txt else NULL,
                subtitle = if (nzchar(chr('subtitle', ''))) chr('subtitle', '') else NULL) +
    theme_bw(base_size = base_size, base_family = fam) +
    theme(
      panel.grid.major = element_line(colour = 'grey92', linewidth = 0.3),
      panel.grid.minor = element_blank(),
      axis.text.x = element_text(angle = angle, hjust = if (angle == 0) 0.5 else 1, vjust = if (angle == 90) 0.5 else 1,
                                 size = num('x_axis_text_size', 9)),
      axis.text.y = element_text(size = num('y_axis_text_size', 9)),
      strip.placement = 'outside',
      strip.background = element_blank(),
      strip.text.x.bottom = if (horizontal_strips) {
        element_text(angle = 0, hjust = 0.5, vjust = 1, size = num('x_axis_text_size', 9))
      } else element_text(angle = 90, hjust = 1, size = num('x_axis_text_size', 9)),
      plot.title.position = 'plot',
      strip.text.y.left = element_text(angle = 0, hjust = 1, face = 'bold', size = num('y_axis_text_size', 9)),
      panel.spacing.x = grid::unit(if (horizontal_strips) 0.6 else if (compare) 0.15 else 0.4, 'lines'),
      panel.spacing.y = grid::unit(0.3, 'lines'),
      plot.title = element_text(size = num('title_size', 13), face = 'bold', hjust = 0),
      legend.position = if (flag('legend_show', TRUE)) chr('legend_position', 'right') else 'none',
      legend.text = element_text(size = num('legend_text_size', 9)),
      legend.title = element_text(size = num('legend_title_size', 10))
    )
  if (split && !compare) p <- p + theme(strip.text.y.left = element_text(angle = 0, hjust = 1, face = 'bold'))
  save_figure(function() print(p), width, height, dpi)
  list(pairs = length(levels(droplevels(d$lr))), sender_receiver = nlevels(droplevels(d$pair)))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
