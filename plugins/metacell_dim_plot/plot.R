#!/usr/bin/env Rscript
# Metacell Dim Plot: cells on an embedding with metacell centroids on top.
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/metacell_dim_plot/plot.R --input cells.csv [--metacells metacells.csv] \
#       --params params.json --output out_dir
#
# input      one row per cell: embedding x/y, cell group, metacell id
# metacells  optional, one row per metacell: id, centroid x/y, size, purity, majority group.
#            Missing values are computed from the cell table.

suppressPackageStartupMessages({
  library(optparse)
  library(jsonlite)
  library(ggplot2)
})

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

opt <- parse_args(OptionParser(option_list = list(
  make_option('--input', type = 'character'),
  make_option('--metacells', type = 'character'),
  make_option('--params', type = 'character'),
  make_option('--output', type = 'character')
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
unlink(file.path(out, c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'error.json',
                        'data_used.csv', 'metacells_used.csv')), force = TRUE)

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

find_column <- function(df, key, defaults = character(), required = TRUE, table = 'input') {
  wanted <- c(chr(key, ''), defaults)
  wanted <- wanted[nzchar(wanted)]
  hit <- match(tolower(wanted), tolower(colnames(df)))
  hit <- hit[!is.na(hit)]
  if (length(hit)) return(colnames(df)[hit[1]])
  if (required) fail(sprintf('Column for %s not found in the %s table', key, table), paste(wanted, collapse = ', '),
                     sprintf('Set %s to one of: %s', key, paste(colnames(df), collapse = ', ')))
  NULL
}

group_palette <- function(levels_use) {
  pal <- chr('palette', 'Set 2')
  cols <- tryCatch(grDevices::hcl.colors(max(3, length(levels_use)), pal),
                   error = function(e) {
                     log_msg('Unknown palette "', pal, '"; using Set 2')
                     grDevices::hcl.colors(max(3, length(levels_use)), 'Set 2')
                   })[seq_along(levels_use)]
  names(cols) <- levels_use
  custom <- unlist(param('group_colors', list()))
  hit <- intersect(names(custom), levels_use)
  if (length(hit)) cols[hit] <- custom[hit]
  cols
}

wrap_labels <- function(x, width = 22) vapply(x, function(s) paste(strwrap(s, width = width), collapse = '\n'), character(1))

main <- function() {
  cells_raw <- read_table(opt$input, 'Cell table')
  x_col <- find_column(cells_raw, 'x_column', c('UMAP_1', 'umap_1', 'UMAP1', 'dim1', 'tSNE_1', 'x'))
  y_col <- find_column(cells_raw, 'y_column', c('UMAP_2', 'umap_2', 'UMAP2', 'dim2', 'tSNE_2', 'y'))
  group_col <- find_column(cells_raw, 'group_column', c('cell_type', 'celltype', 'cluster', 'group'), required = FALSE)
  mc_col <- find_column(cells_raw, 'metacell_column', c('metacell', 'metacell_id', 'SuperCell_id', 'SEACells_id', 'Metacell_id'),
                        required = is.null(opt$metacells))

  cells <- data.frame(
    x = suppressWarnings(as.numeric(cells_raw[[x_col]])),
    y = suppressWarnings(as.numeric(cells_raw[[y_col]])),
    group = if (is.null(group_col)) 'All cells' else as.character(cells_raw[[group_col]]),
    metacell = if (is.null(mc_col)) NA_character_ else as.character(cells_raw[[mc_col]]),
    stringsAsFactors = FALSE
  )
  bad <- !is.finite(cells$x) | !is.finite(cells$y)
  dropped <- sum(bad)
  if (dropped) log_msg(sprintf('Dropped %d cells with non-numeric %s/%s', dropped, x_col, y_col))
  cells <- cells[!bad, , drop = FALSE]
  if (!nrow(cells)) fail('No numeric cells to plot', '', 'x_column and y_column must be numeric embedding coordinates.')
  no_mc <- is.na(cells$metacell) | !nzchar(cells$metacell)
  if (!is.null(mc_col) && any(no_mc)) log_msg(sprintf('%d cells have no metacell id; they are drawn but not linked', sum(no_mc)))

  # ---- metacell summary: computed from cells, then overridden by the metacell table ----
  mc <- NULL
  if (!is.null(mc_col) && any(!no_mc)) {
    cm <- cells[!no_mc, , drop = FALSE]
    ids <- unique(cm$metacell)
    fac <- factor(cm$metacell, levels = ids)
    tab <- table(fac, cm$group)
    mc <- data.frame(
      metacell = ids,
      x = as.numeric(tapply(cm$x, fac, mean)),
      y = as.numeric(tapply(cm$y, fac, mean)),
      size = as.numeric(rowSums(tab)),
      group = colnames(tab)[apply(tab, 1, which.max)],
      purity = as.numeric(apply(tab, 1, max) / rowSums(tab)),
      stringsAsFactors = FALSE
    )
  }
  source_mc <- 'computed from cells'
  if (!is.null(opt$metacells) && nzchar(opt$metacells)) {
    mraw <- read_table(opt$metacells, 'Metacell table')
    mid <- find_column(mraw, 'metacell_column', c('metacell', 'metacell_id', 'id'), table = 'metacells')
    mx <- find_column(mraw, 'x_column', c('UMAP_1', 'dim1', 'x'), required = FALSE, table = 'metacells')
    my <- find_column(mraw, 'y_column', c('UMAP_2', 'dim2', 'y'), required = FALSE, table = 'metacells')
    msize <- find_column(mraw, 'size_column', c('size', 'n_cells', 'SuperCell_size', 'SEACells_size', 'Metacell_size'),
                         required = FALSE, table = 'metacells')
    mpur <- find_column(mraw, 'purity_column', c('purity', 'SuperCell_purity', 'SEACells_purity', 'Metacell_purity'),
                        required = FALSE, table = 'metacells')
    mgrp <- find_column(mraw, 'group_column', c('cell_type', 'group', 'SuperCell_group', 'SEACells_group'),
                        required = FALSE, table = 'metacells')
    m2 <- data.frame(metacell = as.character(mraw[[mid]]), stringsAsFactors = FALSE)
    m2$x <- if (is.null(mx)) NA_real_ else suppressWarnings(as.numeric(mraw[[mx]]))
    m2$y <- if (is.null(my)) NA_real_ else suppressWarnings(as.numeric(mraw[[my]]))
    m2$size <- if (is.null(msize)) NA_real_ else suppressWarnings(as.numeric(mraw[[msize]]))
    m2$purity <- if (is.null(mpur)) NA_real_ else suppressWarnings(as.numeric(mraw[[mpur]]))
    m2$group <- if (is.null(mgrp)) NA_character_ else as.character(mraw[[mgrp]])
    if (!is.null(mc)) {
      idx <- match(m2$metacell, mc$metacell)
      for (k in c('x', 'y', 'size', 'purity', 'group')) {
        fill_in <- is.na(m2[[k]]) & !is.na(idx)
        m2[[k]][fill_in] <- mc[[k]][idx[fill_in]]
      }
      unmatched <- sum(is.na(idx))
      if (unmatched) log_msg(sprintf('%d metacells in the metacell table have no cells in the cell table', unmatched))
    }
    mc <- m2
    source_mc <- 'metacell table'
  }
  if (is.null(mc) || !nrow(mc)) fail('No metacells found', '',
                                    'Map metacell_column to the metacell id of each cell, or pass a --metacells table.')
  bad_mc <- !is.finite(mc$x) | !is.finite(mc$y)
  if (any(bad_mc)) {
    log_msg(sprintf('Dropped %d metacells without centroid coordinates', sum(bad_mc)))
    mc <- mc[!bad_mc, , drop = FALSE]
  }
  if (all(is.na(mc$size))) mc$size <- 1
  mc$size[is.na(mc$size)] <- stats::median(mc$size, na.rm = TRUE)
  mc$group[is.na(mc$group)] <- 'Unassigned'

  # ---- filter and order groups (cells by their group, metacells by majority group) ----
  include <- chr_vec('groups_include')
  exclude <- chr_vec('groups_exclude')
  if (length(include)) {
    cells <- cells[cells$group %in% include, , drop = FALSE]
    mc <- mc[mc$group %in% include, , drop = FALSE]
  }
  if (length(exclude)) {
    cells <- cells[!cells$group %in% exclude, , drop = FALSE]
    mc <- mc[!mc$group %in% exclude, , drop = FALSE]
  }
  if (!nrow(cells) || !nrow(mc)) fail('No cells or metacells left after group filtering', '',
                                      'Check groups_include / groups_exclude against the group column values.')
  all_groups <- unique(c(cells$group, mc$group))
  levels_use <- unique(c(intersect(chr_vec('group_order'), all_groups), sort(all_groups)))
  cells$group <- factor(cells$group, levels = levels_use)
  mc$group <- factor(mc$group, levels = levels_use)
  cols <- group_palette(levels_use)

  purity_threshold <- num('purity_threshold', 0.8)
  mc$below_purity <- is.finite(mc$purity) & mc$purity < purity_threshold
  write.csv(cells, file.path(out, 'data_used.csv'), row.names = FALSE)
  write.csv(mc, file.path(out, 'metacells_used.csv'), row.names = FALSE)

  color_by <- choice('metacell_color_by', c('group', 'purity', 'none'), 'group')
  if (color_by == 'purity' && all(is.na(mc$purity))) {
    log_msg('metacell_color_by = purity but no purity values are available; using group')
    color_by <- 'group'
  }
  cell_color <- choice('cell_color_by', c('group', 'grey'), 'group')
  cells_show <- flag('cells_show', TRUE)
  outline <- chr('metacell_outline_color', '#1A1A1A')
  stroke <- num('metacell_stroke', 0.4)
  legend_show <- flag('legend_show', TRUE)
  legend_pos <- choice('legend_position', c('right', 'bottom', 'top', 'left'), 'right')
  legend_text_size <- num('legend_text_size', 9)
  base_size <- num('base_size', 11)

  p <- ggplot()
  layers <- character()
  if (flag('links_show', FALSE) && !all(is.na(cells$metacell))) {
    lk <- cells[!is.na(cells$metacell), , drop = FALSE]
    idx <- match(lk$metacell, mc$metacell)
    lk <- data.frame(x = lk$x, y = lk$y, xend = mc$x[idx], yend = mc$y[idx], group = lk$group)
    lk <- lk[!is.na(lk$xend), , drop = FALSE]
    if (choice('link_color_by', c('group', 'grey'), 'grey') == 'group') {
      p <- p + geom_segment(data = lk, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend, colour = .data$group),
                            linewidth = num('link_width', 0.15), alpha = num('link_alpha', 0.35), show.legend = FALSE)
    } else {
      p <- p + geom_segment(data = lk, aes(x = .data$x, y = .data$y, xend = .data$xend, yend = .data$yend),
                            colour = '#8C8C8C', linewidth = num('link_width', 0.15), alpha = num('link_alpha', 0.35))
    }
    layers <- c(layers, 'cell_to_metacell_links')
  }
  if (cells_show) {
    if (cell_color == 'group') {
      p <- p + geom_point(data = cells, aes(x = .data$x, y = .data$y, colour = .data$group),
                          size = num('point_size', 0.6), alpha = num('point_alpha', 0.6), stroke = 0)
    } else {
      p <- p + geom_point(data = cells, aes(x = .data$x, y = .data$y), colour = '#C8C8C8',
                          size = num('point_size', 0.6), alpha = num('point_alpha', 0.6), stroke = 0)
    }
    layers <- c(layers, 'cells')
  }
  mc_alpha <- num('metacell_alpha', 0.9)
  if (color_by == 'group') {
    p <- p + geom_point(data = mc, aes(x = .data$x, y = .data$y, size = .data$size, fill = .data$group),
                        shape = 21, colour = outline, stroke = stroke, alpha = mc_alpha)
  } else if (color_by == 'purity') {
    p <- p + geom_point(data = mc, aes(x = .data$x, y = .data$y, size = .data$size, fill = .data$purity),
                        shape = 21, colour = outline, stroke = stroke, alpha = mc_alpha)
  } else {
    p <- p + geom_point(data = mc, aes(x = .data$x, y = .data$y, size = .data$size),
                        shape = 21, colour = outline, fill = NA, stroke = stroke)
  }
  layers <- c(layers, paste0('metacells_', color_by))
  n_low <- sum(mc$below_purity)
  if (flag('impure_highlight', TRUE) && n_low > 0) {
    p <- p + geom_point(data = mc[mc$below_purity, , drop = FALSE], aes(x = .data$x, y = .data$y, size = .data$size),
                        shape = 21, fill = NA, colour = chr('highlight_color', '#D7263D'), stroke = max(0.8, stroke * 2.5),
                        show.legend = FALSE)
    layers <- c(layers, 'low_purity_outline')
  }

  # ---- scales: one group legend, one size legend, one purity bar ----
  horiz <- legend_pos %in% c('top', 'bottom')
  group_title <- or_auto(chr('legend_title'), group_col %||% 'Group')
  size_title <- or_auto(chr('size_legend_title'), 'Cells per metacell')
  p <- p + scale_size_continuous(name = size_title, range = c(num('metacell_size_min', 1.5), num('metacell_size_max', 6)),
                                 guide = guide_legend(order = 3, nrow = if (horiz) 1 else NULL, title.position = if (horiz) 'left' else 'top',
                                                     override.aes = list(fill = NA, colour = outline, alpha = 1)))
  colour_used <- cells_show && cell_color == 'group'
  labs_wrapped <- wrap_labels(levels_use)
  p <- p + scale_colour_manual(values = cols, labels = labs_wrapped, name = group_title, drop = TRUE,
                               guide = if (colour_used) guide_legend(order = 1, ncol = if (horiz) 2 else NULL, override.aes = list(size = 3, alpha = 1)) else 'none')
  if (color_by == 'group') {
    p <- p + scale_fill_manual(values = cols, labels = labs_wrapped, drop = TRUE,
                               name = if (colour_used) group_title else paste(group_title, '(majority)'),
                               guide = if (colour_used) 'none' else guide_legend(order = 1, ncol = if (horiz) 2 else NULL, override.aes = list(size = 4, alpha = 1)))
  } else if (color_by == 'purity') {
    lo <- min(c(mc$purity, purity_threshold), na.rm = TRUE)
    p <- p + scale_fill_gradient(name = 'Purity', low = chr('low_color', '#B30000'), high = chr('high_color', '#FFF7EC'),
                                 limits = c(lo, 1), guide = guide_colourbar(order = 2, title.position = 'top'))
  }

  sub_auto <- if (flag('summary_show', TRUE)) {
    sprintf('%d cells, %d metacells, median size %s; %d below purity %.2f%s',
            nrow(cells), nrow(mc), format(stats::median(mc$size)), n_low, purity_threshold,
            if (flag('impure_highlight', TRUE) && n_low > 0) ' (outlined)' else '')
  } else ''
  title_txt <- chr('title', '')
  sub_txt <- or_auto(chr('subtitle'), sub_auto)
  p <- p + labs(title = if (nzchar(title_txt)) title_txt else NULL,
                subtitle = if (nzchar(sub_txt)) sub_txt else NULL,
                x = or_auto(chr('xlab'), x_col), y = or_auto(chr('ylab'), y_col)) +
    theme_classic(base_size = base_size, base_family = chr('font_family', 'sans')) +
    theme(legend.position = if (legend_show) legend_pos else 'none',
          legend.text = element_text(size = legend_text_size),
          legend.title = element_text(size = legend_text_size + 1),
          legend.box = if (legend_pos %in% c('top', 'bottom')) 'vertical' else NULL,
          plot.subtitle = element_text(size = base_size * 0.82, colour = '#4D4D4D'),
          plot.title.position = 'plot')
  if (flag('equal_aspect', TRUE)) p <- p + coord_equal()

  source(file.path(repo_root, 'R', 'runtime', 'omicscanvas_theme.R'), local = TRUE)
  p <- omicscanvas_apply_theme(p, params, only = c('title_size', 'axis_label_size', 'x_axis_text_angle',
                                                   'panel_border_show', 'grid_show'))

  width <- num('width', 7.5); height <- num('height', 5.5); dpi <- num('dpi', 300)
  ggsave(file.path(out, 'result.svg'), p, width = width, height = height)
  ggsave(file.path(out, 'result.pdf'), p, width = width, height = height, device = grDevices::cairo_pdf)
  ggsave(file.path(out, 'result.png'), p, width = width, height = height, dpi = dpi, device = ragg::agg_png)

  figure <- list(
    plugin = 'metacell_dim_plot',
    version = '1.0.0',
    data = list(rows = nrow(cells), dropped_rows = dropped, metacells = nrow(mc), metacell_source = source_mc,
                mapping = list(x = x_col, y = y_col, group = group_col %||% NA, metacell = mc_col %||% NA),
                groups = levels_use),
    metacells = list(median_size = stats::median(mc$size), median_purity = stats::median(mc$purity, na.rm = TRUE),
                     purity_threshold = purity_threshold, below_threshold = n_low, color_by = color_by),
    layers = layers,
    export = list(width = width, height = height, dpi = dpi,
                  files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv', 'metacells_used.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', na = 'null'), file.path(out, 'figure.json'))
  log_msg(sprintf('Done: %d cells, %d metacells (%s), %d below purity %.2f', nrow(cells), nrow(mc), source_mc, n_low, purity_threshold))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
