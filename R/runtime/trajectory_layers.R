# Trajectory layer helpers shared by trajectory_dim_plot and trajectory_method_grid.
# Table-based ports of the trajectory hooks of the SCA plotting code:
#   traj_outline_data()   <- groupOutlineData()   density contour holding `level` of each group
#   traj_loess_curves()   <- lineageLayers()      loess curve through each pseudotime column
#   traj_velocity_grid()  <- .velocity.grid()     Gaussian-kernel average of cell velocities
#   traj_group_graph()    <- pagaLayers()         group nodes at median positions, weighted edges
# Drawing (ggplot layers) is done by the plugins; these functions only return data frames.

traj_palette_file <- function(repo_root) file.path(repo_root, 'assets', 'palettes.rds')

# Discrete colours for `levels`: palette from assets/palettes.rds, interpolated when it has
# fewer colours than levels (as paletteCustomize does); `custom` (named) overrides.
traj_discrete_colors <- function(levels, palette, custom = NULL, repo_root = '.', warn = NULL) {
  pals <- tryCatch(readRDS(traj_palette_file(repo_root)), error = function(e) list())
  pal <- pals[[palette]]
  if (is.null(pal)) {
    if (!is.null(warn)) warn(sprintf('Palette %s not found; using Paired', palette))
    pal <- pals[['Paired']] %||% grDevices::hcl.colors(12, 'Dark 3')
  }
  pal <- unname(as.character(pal))
  n <- length(levels)
  cols <- if (identical(attr(pals[[palette]], 'type'), 'discrete') && length(pal) >= n) pal[seq_len(n)]
          else grDevices::colorRampPalette(pal)(max(n, 1))[seq_len(n)]
  names(cols) <- levels
  custom <- unlist(custom)
  if (length(custom)) {
    hit <- intersect(names(custom), levels)
    cols[hit] <- as.character(custom[hit])
  }
  cols
}

# Continuous colours, low -> high (palettes.rds stores Spectral and RdYlBu blue first).
traj_continuous_colors <- function(name, repo_root = '.') {
  pals <- tryCatch(readRDS(traj_palette_file(repo_root)), error = function(e) list())
  switch(name,
    Spectral = unname(pals[['Spectral']] %||% grDevices::hcl.colors(11, 'Spectral', rev = TRUE)),
    RdYlBu = unname(pals[['RdYlBu']] %||% grDevices::hcl.colors(11, 'RdYlBu', rev = TRUE)),
    YlOrRd = unname(pals[['YlOrRd']] %||% grDevices::hcl.colors(9, 'YlOrRd', rev = TRUE)),
    YlGnBu = unname(pals[['YlGnBu']] %||% grDevices::hcl.colors(9, 'YlGnBu', rev = TRUE)),
    viridis = viridisLite::viridis(64),
    magma = viridisLite::magma(64),
    plasma = viridisLite::plasma(64),
    cividis = viridisLite::cividis(64),
    viridisLite::viridis(64))
}

traj_darken <- function(cols, factor) {
  rgb <- grDevices::col2rgb(cols) / 255 * factor
  stats::setNames(grDevices::rgb(rgb[1, ], rgb[2, ], rgb[3, ]), names(cols))
}

# Density contour that holds `level` of the cells of each group (groupOutlineData()).
# bw: kernel bandwidth, NULL = MASS::bandwidth.nrd per axis, at least 12% of the
# embedding span (22% for groups below 60 cells).
traj_outline_data <- function(x, y, group, levels, level = 0.85, bw = NULL, n = 120) {
  span <- c(diff(range(x, na.rm = TRUE)), diff(range(y, na.rm = TRUE)))
  out <- lapply(levels, function(k) {
    keep <- group %in% k & is.finite(x) & is.finite(y)
    e <- cbind(x[keep], y[keep])
    if (nrow(e) < 3) return(NULL)
    min_bw <- span * if (nrow(e) < 60) 0.22 else 0.12
    h <- if (is.null(bw)) pmax(apply(e, 2, MASS::bandwidth.nrd), min_bw) else rep_len(bw, 2)
    h[!is.finite(h) | h <= 0] <- min_bw[!is.finite(h) | h <= 0]
    r <- apply(e, 2, range)
    d <- MASS::kde2d(e[, 1], e[, 2], h = h, n = n,
                     lims = c(r[1, 1] - 1.5 * h[1], r[2, 1] + 1.5 * h[1], r[1, 2] - 1.5 * h[2], r[2, 2] + 1.5 * h[2]))
    v <- d$z[cbind(findInterval(e[, 1], d$x, all.inside = TRUE), findInterval(e[, 2], d$y, all.inside = TRUE))]
    cl <- grDevices::contourLines(d$x, d$y, d$z, levels = stats::quantile(v, 1 - level))
    if (!length(cl)) return(NULL)
    do.call(rbind, lapply(seq_along(cl), function(i) {
      data.frame(x = cl[[i]]$x, y = cl[[i]]$y, group = k, piece = paste(k, i), stringsAsFactors = FALSE)
    }))
  })
  out <- do.call(rbind, out)
  if (is.null(out)) data.frame(x = numeric(), y = numeric(), group = character(), piece = character()) else out
}

traj_group_medians <- function(x, y, group, levels) {
  do.call(rbind, lapply(levels, function(k) {
    keep <- group %in% k
    if (!any(keep)) return(NULL)
    data.frame(group = k, x = stats::median(x[keep]), y = stats::median(y[keep]), n = sum(keep), stringsAsFactors = FALSE)
  }))
}

# Loess through each pseudotime column (lineageLayers()): cells between the `trim`
# quantiles, ordered by pseudotime, x and y fitted separately against pseudotime.
traj_loess_curves <- function(x, y, values, span = 0.75, trim = c(0.01, 0.99)) {
  out <- list()
  for (nm in names(values)) {
    t <- values[[nm]]
    t[!is.finite(t)] <- NA
    if (sum(!is.na(t)) < 10) next
    q <- stats::quantile(t, trim, na.rm = TRUE)
    idx <- which(t > q[1] & t < q[2])
    idx <- idx[order(t[idx])]
    if (length(idx) < 10) next
    sub <- data.frame(t = t[idx], x = x[idx], y = y[idx])
    fx <- stats::loess(x ~ t, data = sub, span = span, degree = 2)$fitted
    fy <- stats::loess(y ~ t, data = sub, span = span, degree = 2)$fitted
    out[[nm]] <- data.frame(lineage = nm, order = seq_along(idx), x = fx, y = fy,
                            raw_x = sub$x, raw_y = sub$y, stringsAsFactors = FALSE)
  }
  do.call(rbind, out)
}

# Gaussian-kernel average of cell velocities on an n x n grid (.velocity.grid()).
traj_velocity_grid <- function(xy, v, n_grid = 25, min_mass = 1) {
  gx <- seq(min(xy[, 1]), max(xy[, 1]), length.out = n_grid)
  gy <- seq(min(xy[, 2]), max(xy[, 2]), length.out = n_grid)
  sd <- max(diff(gx)[1], diff(gy)[1])
  grid <- expand.grid(x = gx, y = gy)
  res <- t(apply(grid, 1, function(p) {
    w <- exp(-((xy[, 1] - p[1])^2 + (xy[, 2] - p[2])^2) / (2 * sd^2))
    m <- sum(w)
    c(sum(w * v[, 1]) / max(m, 1e-8), sum(w * v[, 2]) / max(m, 1e-8), m)
  }))
  grid$vx <- res[, 1]
  grid$vy <- res[, 2]
  grid$mass <- res[, 3]
  grid[grid$mass >= min_mass, , drop = FALSE]
}

# Group graph (pagaLayers()): edges above `threshold`; undirected edges are merged
# (a-b and b-a keep the larger weight); self loops are dropped.
traj_group_edges <- function(edges, nodes, threshold = 0.01, directed = FALSE) {
  e <- edges[is.finite(edges$weight) & edges$weight > threshold & edges$from != edges$to, , drop = FALSE]
  e <- e[e$from %in% nodes$group & e$to %in% nodes$group, , drop = FALSE]
  if (!directed && nrow(e)) {
    e <- e[order(-e$weight), , drop = FALSE]
    key <- ifelse(e$from < e$to, paste(e$from, e$to, sep = '\r'), paste(e$to, e$from, sep = '\r'))
    e <- e[!duplicated(key), , drop = FALSE]
  }
  rownames(nodes) <- nodes$group
  e$x <- nodes[e$from, 'x']
  e$y <- nodes[e$from, 'y']
  e$xend <- nodes[e$to, 'x']
  e$yend <- nodes[e$to, 'y']
  e
}
