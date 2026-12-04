

lineagePlot <- function(seu, lineages, reduction = NULL, dims = c(1, 2), cells = NULL,
                        trim = c(0.01, 0.99), span = 0.75,
                        palette = "Dark2", palcolor = NULL, 
                        lineages_arrow = arrow(length = unit(0.1, "inches")),
                        linewidth = 1, line.bg = "white", line.bg.stroke = 0.5,
                        whiskers = FALSE, whiskers.linewidth = 0.5, whiskers.alpha = 0.5,
                        aspect.ratio = 1, title = NULL, subtitle = NULL, xlab = NULL, ylab = NULL,
                        legend.position = "right", legend.direction = "vertical",
                        theme.use = "themeDefault", theme.args = list(),
                        return.layer = FALSE, seed = 10086) {
  set.seed(seed)
  if (is.null(reduction)) {
    .reduction <- seu@misc[["Default_reduction"]]
  } else {
    if (reduction %in% names(seu@reductions)) {
      .reduction <- reduction
    } else {
      stop(paste0(reduction, " is not in the seu reduction."))
    }
  }
  .reduction.key <- seu@reductions[[.reduction]]@key
  .df.dim <- seu@reductions[[.reduction]]@cell.embeddings
  colnames(.df.dim) <- paste0(.reduction.key, 1:ncol(.df.dim))
  rownames(.df.dim) <- rownames(.df.dim) %||% colnames(seu@assays[[1]])
  .df.lineages <- seu@meta.data[, unique(lineages), drop = FALSE]
  .df <- cbind(.df.dim, .df.lineages[row.names(.df.dim), , drop = FALSE])
  .df[, "cell"] <- rownames(.df)
  
  if (!is.null(cells)) {
    .cell.ava <- intersect(rownames(.df), cells)
    if (length(.cell.ava) == 0) stop("Input cells are not in the Seurat object.")
    .df <- .df[intersect(rownames(.df), cells), , drop = FALSE]
  }
  .axes <- paste0(.reduction.key, dims)
  .xlab <- xlab %||% .axes[1]
  .ylab <- ylab %||% .axes[2]
  if (identical(theme.use, "theme_blank")) {
    theme.args[["xlab"]] <- .xlab
    theme.args[["ylab"]] <- .ylab
  }
  .curve.layer <- lineageLayers(.df, lineages, axes = .axes, trim = trim, span = span, palette = palette,
                                palcolor = palcolor, arrow = lineages_arrow, linewidth = linewidth,
                                line.bg = line.bg, line.bg.stroke = line.bg.stroke, whiskers = whiskers,
                                whiskers.linewidth = whiskers.linewidth, whiskers.alpha = whiskers.alpha)
  
  .lab.layer <- list(labs(title = title, subtitle = subtitle, x = xlab, y = ylab))
  .theme.layer <- list(do.call(theme.use, theme.args) +
                        theme(
                          aspect.ratio = aspect.ratio,
                          legend.position = legend.position,
                          legend.direction = legend.direction
                        ))
  if (isTRUE(return.layer)) {
    return(list(
      curve.layer = .curve.layer,
      lab.layer = .lab.layer,
      theme.layer = .theme.layer
    ))
  } else {
    return(ggplot() +
             .curve.layer +
             .lab.layer +
             .theme.layer)
  }
}