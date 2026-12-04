#!/usr/bin/env Rscript
# Module-Trait Heatmap: correlation of co-expression module eigengenes with traits,
# with r and p (or significance stars) in each cell.
# Contract: docs/standards/01_plugin_contract.md. R rules: docs/standards/03_r_implementation.md.
#
#   Rscript plugins/module_trait_heatmap/plot.R --input eigengenes.csv --params params.json --output out_dir
#
# input_mode = samples  one row per metacell/sample: eigengene columns (ME<module>) + trait columns
# input_mode = long     one row per module x trait: module, trait, r, p (precomputed)

suppressPackageStartupMessages({
  library(optparse)
  library(jsonlite)
})

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

opt <- parse_args(OptionParser(option_list = list(
  make_option('--input', type = 'character'),
  make_option('--params', type = 'character'),
  make_option('--output', type = 'character')
)))
out <- opt$output %||% getwd()
dir.create(out, recursive = TRUE, showWarnings = FALSE)
unlink(file.path(out, c('result.svg', 'result.pdf', 'result.png', 'figure.json', 'error.json', 'data_used.csv')), force = TRUE)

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
num_vec <- function(key) {
  v <- suppressWarnings(as.numeric(unlist(param(key), use.names = FALSE)))
  v[is.finite(v)]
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

fmt_p <- function(p) {
  ifelse(is.na(p), '', ifelse(p < 2.2e-16, '<2.2e-16', ifelse(p < 0.001, formatC(p, format = 'e', digits = 0),
                                                              formatC(p, format = 'f', digits = 3))))
}
stars <- function(p) ifelse(is.na(p), '', ifelse(p < 0.001, '***', ifelse(p < 0.01, '**', ifelse(p < 0.05, '*', ''))))

# Eigengene columns -> module names (prefix such as ME, WGCNA_ME, hdWGCNA_ME stripped).
module_columns <- function(df) {
  cols <- chr_vec('module_columns')
  if (length(cols)) {
    miss <- setdiff(cols, colnames(df))
    if (length(miss)) fail('module_columns not found', paste(miss, collapse = ', '),
                           sprintf('Use eigengene columns such as: %s', paste(colnames(df), collapse = ', ')))
    return(cols)
  }
  prefix <- chr('module_prefix', 'ME')
  hit <- grep(paste0('(^|_)', prefix), colnames(df), value = TRUE)
  hit <- hit[vapply(hit, function(k) is.numeric(df[[k]]), logical(1))]
  if (!length(hit) && prefix != 'ME') {
    hit <- grep('(^|_)ME', colnames(df), value = TRUE)
    hit <- hit[vapply(hit, function(k) is.numeric(df[[k]]), logical(1))]
    if (length(hit)) {
      log_msg(sprintf('No eigengene column starts with "%s"; using the ME prefix', prefix))
      params[['module_prefix']] <<- 'ME'
    }
  }
  if (!length(hit)) fail('No eigengene columns found', sprintf('No numeric column starts with "%s"', prefix),
                         'Set module_prefix (e.g. ME or WGCNA_ME) or list module_columns.')
  hit
}
strip_module <- function(cols) sub(paste0('^(.*_)?', chr('module_prefix', 'ME')), '', cols)

# Traits: numeric columns as they are; two-level categorical -> one indicator (level 2 vs level 1);
# more levels -> one indicator per level (a level against all other samples).
encode_traits <- function(df, cols) {
  out <- list()
  info <- list()
  multi_cat <- sum(vapply(cols, function(k) !is.numeric(df[[k]]), logical(1))) > 1
  for (k in cols) {
    v <- df[[k]]
    if (is.numeric(v)) {
      out[[k]] <- v
      info[[k]] <- list(trait = k, source = k, type = 'numeric')
      next
    }
    v <- as.character(v)
    lev <- unique(c(intersect(chr_vec('group_order'), v), sort(unique(v[!is.na(v)]))))
    if (length(lev) < 2) {
      log_msg('Trait ', k, ' has one level; skipped')
      next
    }
    if (length(lev) == 2) {
      nm <- sprintf('%s vs %s', lev[2], lev[1])
      if (nm %in% names(out)) nm <- paste0(k, ': ', nm)
      out[[nm]] <- as.numeric(v == lev[2])
      info[[nm]] <- list(trait = nm, source = k, type = 'binary', reference = lev[1])
    } else {
      if (length(lev) > 30) fail('Too many trait levels', sprintf('%s has %d levels', k, length(lev)),
                                 'Use a categorical trait with at most 30 levels, or a numeric trait.')
      for (l in lev) {
        nm <- if (multi_cat && l %in% names(out)) paste0(k, ': ', l) else l
        out[[nm]] <- as.numeric(v == l)
        info[[nm]] <- list(trait = nm, source = k, type = 'level_indicator')
      }
    }
  }
  list(values = out, info = info)
}

main <- function() {
  df <- read_table(opt$input)
  mode <- choice('input_mode', c('auto', 'samples', 'long'), 'auto')
  if (mode == 'auto') {
    has_long <- !is.null(find_column(df, 'module_column', c('module'), required = FALSE)) &&
      !is.null(find_column(df, 'trait_column', c('trait'), required = FALSE))
    mode <- if (has_long) 'long' else 'samples'
    log_msg('input_mode auto -> ', mode)
  }
  statistic <- choice('statistic', c('correlation', 'group_mean_z'), 'correlation')
  method <- choice('correlation_method', c('pearson', 'spearman', 'kendall'), 'pearson')
  adj <- choice('p_adjust_method', c('none', 'BH', 'bonferroni', 'holm'), 'BH')
  n_obs <- NA_integer_
  value_name <- 'Value'
  trait_info <- list()

  if (mode == 'long') {
    if (statistic == 'group_mean_z') log_msg('statistic = group_mean_z needs input_mode = samples; showing the supplied values')
    mcol <- find_column(df, 'module_column', c('module'))
    tcol <- find_column(df, 'trait_column', c('trait'))
    vcol <- find_column(df, 'value_column', c('r', 'cor', 'correlation', 'rho', 'value'))
    value_name <- vcol
    pcol <- find_column(df, 'pvalue_column', c('p_val', 'p', 'pvalue', 'p_value', 'P.Value'), required = FALSE)
    padj_col <- find_column(df, 'padj_column', c('p_val_adj', 'padj', 'fdr', 'adj.P.Val', 'q'), required = FALSE)
    d <- data.frame(module = as.character(df[[mcol]]), trait = as.character(df[[tcol]]),
                    value = suppressWarnings(as.numeric(df[[vcol]])),
                    p = if (is.null(pcol)) NA_real_ else suppressWarnings(as.numeric(df[[pcol]])),
                    stringsAsFactors = FALSE)
    d$module <- strip_module(d$module)
    if (!is.null(padj_col)) {
      d$p_adj <- suppressWarnings(as.numeric(df[[padj_col]]))
      adj <- paste0('supplied (', padj_col, ')')
    } else {
      d$p_adj <- if (adj == 'none') d$p else stats::p.adjust(d$p, method = adj)
    }
    dup <- duplicated(d[c('module', 'trait')])
    if (any(dup)) {
      log_msg(sprintf('Dropped %d duplicated module x trait rows (kept the first)', sum(dup)))
      d <- d[!dup, , drop = FALSE]
    }
    statistic <- 'supplied'
  } else {
    me_cols <- module_columns(df)
    if (flag('grey_drop', TRUE)) me_cols <- me_cols[tolower(strip_module(me_cols)) != 'grey']
    if (!length(me_cols)) fail('No modules left', 'Only the grey (unassigned) module was found.', 'Set grey_drop = false to show it.')
    n_obs <- nrow(df)
    if (statistic == 'group_mean_z') {
      gcol <- find_column(df, 'group_column', c('cell_type', 'group', 'cluster'))
      g <- as.character(df[[gcol]])
      lev <- unique(c(intersect(chr_vec('group_order'), g), sort(unique(g[!is.na(g)]))))
      d <- do.call(rbind, lapply(me_cols, function(k) {
        m <- tapply(df[[k]], factor(g, levels = lev), mean, na.rm = TRUE)
        z <- if (length(m) > 1 && stats::sd(m, na.rm = TRUE) > 0) (m - mean(m, na.rm = TRUE)) / stats::sd(m, na.rm = TRUE) else m * 0
        data.frame(module = strip_module(k), trait = lev, value = as.numeric(z), mean = as.numeric(m),
                   p = NA_real_, p_adj = NA_real_, stringsAsFactors = FALSE)
      }))
      adj <- 'none'
      method <- 'none'
    } else {
      tcols <- chr_vec('trait_columns')
      if (!length(tcols)) {
        id_like <- vapply(colnames(df), function(k) !is.numeric(df[[k]]) && length(unique(df[[k]])) > min(30, nrow(df) / 2), logical(1))
        tcols <- setdiff(colnames(df)[!id_like], me_cols)
        tcols <- tcols[!grepl(paste0('(^|_)', chr('module_prefix', 'ME')), tcols)]
        log_msg('trait_columns empty -> using ', paste(tcols, collapse = ', '))
      }
      miss <- setdiff(tcols, colnames(df))
      if (length(miss)) fail('trait_columns not found', paste(miss, collapse = ', '),
                             sprintf('Use columns such as: %s', paste(colnames(df), collapse = ', ')))
      enc <- encode_traits(df, tcols)
      if (!length(enc$values)) fail('No usable traits', paste(tcols, collapse = ', '),
                                    'Traits must be numeric or categorical with at least two levels.')
      trait_info <- unname(enc$info)
      d <- do.call(rbind, lapply(me_cols, function(k) do.call(rbind, lapply(names(enc$values), function(t) {
        x <- suppressWarnings(as.numeric(df[[k]]))
        y <- enc$values[[t]]
        ok <- is.finite(x) & is.finite(y)
        ct <- if (sum(ok) >= 3 && stats::sd(y[ok]) > 0 && stats::sd(x[ok]) > 0) {
          suppressWarnings(stats::cor.test(x[ok], y[ok], method = method, exact = FALSE))
        } else NULL
        data.frame(module = strip_module(k), trait = t, value = if (is.null(ct)) NA_real_ else unname(ct$estimate),
                   p = if (is.null(ct)) NA_real_ else ct$p.value, n = sum(ok), stringsAsFactors = FALSE)
      }))))
      d$p_adj <- if (adj == 'none') d$p else stats::p.adjust(d$p, method = adj)
    }
  }
  if (!nrow(d) || all(is.na(d$value))) fail('No values to draw', '', 'Check the module and trait columns.')

  # ---- filter + matrix ----
  inc <- chr_vec('features_include'); exc <- chr_vec('features_exclude')
  if (length(inc)) d <- d[d$module %in% inc, , drop = FALSE]
  if (length(exc)) d <- d[!d$module %in% exc, , drop = FALSE]
  tinc <- chr_vec('groups_include'); texc <- chr_vec('groups_exclude')
  if (length(tinc)) d <- d[d$trait %in% tinc, , drop = FALSE]
  if (length(texc)) d <- d[!d$trait %in% texc, , drop = FALSE]
  if (!nrow(d)) fail('Nothing left after filtering', '', 'Check features_include/exclude (modules) and groups_include/exclude (traits).')
  mods <- unique(d$module)
  trs <- unique(d$trait)
  mods <- unique(c(intersect(chr_vec('row_order'), mods), mods))
  trs <- unique(c(intersect(chr_vec('column_order'), trs), trs))
  mat <- matrix(NA_real_, length(mods), length(trs), dimnames = list(mods, trs))
  pm <- mat
  mat[cbind(match(d$module, mods), match(d$trait, trs))] <- d$value
  p_use_adj <- choice('p_value_type', c('adjusted', 'raw'), 'adjusted') == 'adjusted'
  pm[cbind(match(d$module, mods), match(d$trait, trs))] <- if (p_use_adj) d$p_adj else d$p
  write.csv(d, file.path(out, 'data_used.csv'), row.names = FALSE)

  # ---- cell text ----
  cell_text <- choice('cell_text', c('r_stars', 'r_p', 'stars', 'r', 'none'), 'r_stars')
  has_p <- any(!is.na(pm))
  if (!has_p && cell_text %in% c('r_p', 'stars', 'r_stars')) {
    log_msg('No p values available; cell_text falls back to r')
    cell_text <- if (cell_text == 'stars') 'none' else 'r'
  }
  rtxt <- ifelse(is.na(mat), '', formatC(mat, format = 'f', digits = 2))
  txt <- switch(cell_text,
                r_stars = matrix(paste0(rtxt, stars(pm)), nrow(mat)),
                r_p = matrix(ifelse(is.na(mat), '', paste0(rtxt, '\n(', fmt_p(pm), ')')), nrow(mat)),
                stars = matrix(stars(pm), nrow(mat)),
                r = rtxt,
                none = matrix('', nrow(mat), ncol(mat)))
  if (flag('nonsig_text_hide', FALSE) && has_p) {
    txt[is.na(pm) | pm >= 0.05] <- ''
  }

  # ---- colours ----
  lim <- num_vec('color_limits')
  if (length(lim) < 2) {
    m <- max(abs(mat), na.rm = TRUE)
    lim <- if (statistic %in% c('correlation', 'supplied') && m <= 1) c(-1, 1) else c(-1, 1) * max(1, ceiling(m * 2) / 2)
  }
  col_fun <- circlize::colorRamp2(c(lim[1], mean(lim), lim[2]),
                                  c(chr('low_color', '#2166AC'), chr('mid_color', '#F7F7F7'), chr('high_color', '#B2182B')))
  legend_auto <- switch(statistic, correlation = paste0(switch(method, pearson = 'Pearson', spearman = 'Spearman', kendall = 'Kendall'), ' r'),
                        group_mean_z = 'Mean eigengene\n(Z over groups)', supplied = value_name)

  # ---- heatmap ----
  base_size <- num('base_size', 11)
  font <- chr('font_family', 'sans')
  row_size <- num('y_axis_text_size', 10)
  col_size <- num('x_axis_text_size', 10)
  text_size <- num('cell_text_size', if (cell_text == 'r_p') 7 else 8)
  cluster_rows <- flag('cluster_rows', TRUE) && nrow(mat) > 2 && !anyNA(mat)
  cluster_cols <- flag('cluster_columns', FALSE) && ncol(mat) > 2 && !anyNA(mat)
  if (flag('cluster_rows', TRUE) && anyNA(mat)) log_msg('Rows not clustered: the matrix has missing cells')
  is_col <- vapply(rownames(mat), function(x) !inherits(try(grDevices::col2rgb(x), silent = TRUE), 'try-error'), logical(1))
  ann <- NULL
  if (flag('module_annotation_show', TRUE)) {
    mcols <- if (all(is_col)) stats::setNames(rownames(mat), rownames(mat)) else
      stats::setNames(grDevices::hcl.colors(max(3, nrow(mat)), 'Dynamic')[seq_len(nrow(mat))], rownames(mat))
    ann <- ComplexHeatmap::rowAnnotation(Module = rownames(mat), col = list(Module = mcols), show_legend = FALSE,
                                         show_annotation_name = FALSE, simple_anno_size = grid::unit(3.5, 'mm'),
                                         gp = grid::gpar(col = 'grey30', lwd = 0.4))
  }
  angle <- num('x_axis_text_angle', 45)
  legend_dir <- if (choice('legend_position', c('right', 'bottom'), 'right') == 'bottom') 'horizontal' else 'vertical'
  # Built inside each device: ComplexHeatmap measures label widths when the object is created.
  ComplexHeatmap::ht_opt(DENDROGRAM_PADDING = grid::unit(2.5, 'mm'), message = FALSE)
  build_ht <- function() ComplexHeatmap::Heatmap(
    mat, name = 'value', col = col_fun, na_col = chr('na_color', '#BDBDBD'),
    rect_gp = grid::gpar(col = chr('cell_border_color', '#FFFFFF'), lwd = num('cell_border_width', 0.8)),
    cluster_rows = cluster_rows, cluster_columns = cluster_cols,
    show_row_dend = cluster_rows, show_column_dend = cluster_cols,
    row_dend_width = grid::unit(10, 'mm'), column_dend_height = grid::unit(8, 'mm'),
    row_names_side = 'left', row_names_gp = grid::gpar(fontsize = row_size, fontfamily = font),
    column_names_gp = grid::gpar(fontsize = col_size, fontfamily = font), column_names_rot = angle,
    column_names_side = 'bottom',
    left_annotation = ann,
    cell_fun = function(j, i, x, y, w, h, fill) {
      if (nzchar(txt[i, j])) {
        rgbv <- grDevices::col2rgb(fill)
        dark <- sum(rgbv * c(0.299, 0.587, 0.114)) < 140
        grid::grid.text(txt[i, j], x, y, gp = grid::gpar(fontsize = text_size, fontfamily = font,
                                                           col = if (dark) 'white' else '#1A1A1A'))
      }
    },
    heatmap_legend_param = list(title = or_auto(chr('legend_title'), legend_auto), direction = legend_dir,
                                at = pretty(lim, 4)[pretty(lim, 4) >= lim[1] & pretty(lim, 4) <= lim[2]],
                                title_gp = grid::gpar(fontsize = num('legend_title_size', 10), fontfamily = font),
                                labels_gp = grid::gpar(fontsize = num('legend_text_size', 9), fontfamily = font),
                                legend_height = grid::unit(30, 'mm'), legend_width = grid::unit(30, 'mm')),
    width = if (flag('square_cells', FALSE)) grid::unit(ncol(mat) * num('cell_size', 10), 'mm') else NULL,
    height = if (flag('square_cells', FALSE)) grid::unit(nrow(mat) * num('cell_size', 10), 'mm') else NULL
  )

  title_txt <- chr('title', '')
  cap_auto <- if (statistic == 'correlation') {
    sprintf('%s correlation over %d observations; %s%s', switch(method, pearson = 'Pearson', spearman = 'Spearman', kendall = 'Kendall'),
            n_obs, if (p_use_adj) paste0(adj, '-adjusted p') else 'raw p',
            if (cell_text %in% c('stars', 'r_stars')) ': * <0.05, ** <0.01, *** <0.001' else '')
  } else if (statistic == 'group_mean_z') {
    sprintf('Mean eigengene per group, Z-scored across %d groups (no test)', ncol(mat))
  } else {
    sprintf('Supplied values; %s p%s', if (p_use_adj) 'adjusted' else 'raw',
            if (cell_text %in% c('stars', 'r_stars')) ': * <0.05, ** <0.01, *** <0.001' else '')
  }
  caption <- or_auto(chr('caption'), if (flag('caption_show', TRUE)) cap_auto else '')

  # Rotated trait labels hang to the left of their column; reserve room when the first ones are long.
  left_pad <- 3
  if (angle > 0 && angle < 90) {
    wl <- nchar(colnames(mat)) * col_size * 0.6 / 72 * 25.4 * cos(angle * pi / 180)
    row_w <- max(nchar(rownames(mat))) * row_size * 0.6 / 72 * 25.4 + 5 + if (cluster_rows) 10 else 0
    body_w <- (num('width', 7) * 25.4 - row_w - 30) / ncol(mat)
    need <- max(wl - row_w - (seq_along(wl) - 0.5) * body_w)
    left_pad <- max(3, need + 3)
  }
  draw_it <- function() {
    ComplexHeatmap::draw(
      build_ht(), heatmap_legend_side = if (legend_dir == 'horizontal') 'bottom' else 'right',
      show_heatmap_legend = flag('legend_show', TRUE),
      column_title = if (nzchar(title_txt)) title_txt else NULL,
      column_title_gp = grid::gpar(fontsize = num('title_size', 13), fontface = 'bold', fontfamily = font),
      padding = grid::unit(c(if (nzchar(caption)) 8 else 3, left_pad, 3, 6), 'mm')
    )
    if (nzchar(caption)) {
      grid::grid.text(caption, x = grid::unit(3, 'mm'), y = grid::unit(3, 'mm'), just = c('left', 'bottom'),
                      gp = grid::gpar(fontsize = base_size * 0.75, col = '#4D4D4D', fontfamily = font))
    }
  }
  width <- num('width', 7); height <- num('height', 5.5); dpi <- num('dpi', 300)
  grDevices::svg(file.path(out, 'result.svg'), width = width, height = height, family = font)
  draw_it(); grDevices::dev.off()
  grDevices::cairo_pdf(file.path(out, 'result.pdf'), width = width, height = height, family = font)
  draw_it(); grDevices::dev.off()
  ragg::agg_png(file.path(out, 'result.png'), width = width, height = height, units = 'in', res = dpi, background = 'white')
  draw_it(); grDevices::dev.off()

  figure <- list(
    plugin = 'module_trait_heatmap',
    version = '1.0.0',
    data = list(input_mode = mode, modules = nrow(mat), traits = ncol(mat), observations = n_obs,
                module_order = rownames(mat)[if (cluster_rows) stats::hclust(stats::dist(mat))$order else seq_len(nrow(mat))],
                traits_encoded = trait_info),
    statistics = list(statistic = statistic, correlation_method = method, p_adjust_method = adj,
                      p_shown = if (p_use_adj) 'adjusted' else 'raw', stars = '* <0.05, ** <0.01, *** <0.001',
                      note = 'Metacells from the same sample are not independent; p values treat them as independent observations.'),
    color_limits = lim,
    layers = c('heatmap', if (cluster_rows) 'row_dendrogram', if (cluster_cols) 'column_dendrogram',
               if (!is.null(ann)) 'module_colour_strip', paste0('text_', cell_text)),
    export = list(width = width, height = height, dpi = dpi, files = c('result.svg', 'result.pdf', 'result.png', 'data_used.csv'))
  )
  writeLines(toJSON(figure, auto_unbox = TRUE, pretty = TRUE, null = 'null', na = 'null'), file.path(out, 'figure.json'))
  log_msg(sprintf('Done: %d modules x %d traits (%s, %s)', nrow(mat), ncol(mat), statistic, mode))
}

tryCatch(main(), error = function(e) fail('Plot generation failed', conditionMessage(e)))
