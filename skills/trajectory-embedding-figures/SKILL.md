---
name: trajectory-embedding-figures
description: Draw trajectory figures on a single-cell embedding in OmicsCanvas - pseudotime or group colours with lineage curves, principal graphs, group connectivity/transition graphs, velocity arrows, group outlines and root/terminal markers (trajectory_dim_plot), and a methods x roots grid that compares pseudotime from several trajectory methods and start groups (trajectory_method_grid). Covers exporting the tables from trajectory results, fair method comparison, and what pseudotime, velocity and group graphs can and cannot show.
metadata:
  role: plot_workflow
---

# Trajectory figures on an embedding

Two engines, both table-based ports of the SCA trajectory plotting code (`trajDimPlot`,
`lineageLayers`, `slingshotCurveLayers`, `pagaLayers`, `velocityLayers`, `visGraph`,
`groupOutlineData`, `addGroupOutline`, `trajMethodGrid`):

| Engine | One figure that shows | Read first |
|---|---|---|
| `trajectory_dim_plot` | one embedding with any mix of trajectory layers | `plugins/trajectory_dim_plot/README.md` |
| `trajectory_method_grid` | rows = methods, columns = group reference + one panel per root | `plugins/trajectory_method_grid/README.md` |

Neither engine infers anything. They draw pseudotime, curves, graphs and velocity that an
upstream analysis produced. The only computations are cosmetic or summarising: a loess curve
through pseudotime columns (`lineage_columns`), a Gaussian-kernel average of velocity on a grid
(`velocity_mode: grid`), kernel-density outlines, group medians, and min-max rescaling of
pseudotime. Say so in figure legends.

## Which engine and mode

| Question | Choice |
|---|---|
| Where does one trajectory run go, and how does pseudotime spread over the cells? | `trajectory_dim_plot`, `color_by: pseudotime`, `--curves` or `--graph` |
| Which cell types are connected, and how strongly? | `trajectory_dim_plot`, `color_by: group`, `--group_edges` (connectivity), `label_show: true` |
| Is there a direction between groups (transition probabilities)? | `--group_edges` with transition weights, `group_graph_directed: true` |
| Where does RNA velocity point on the embedding? | `--velocity`, `velocity_mode: grid` (overview) or `cell` (raw arrows on a subset) |
| A lineage only exists as per-lineage pseudotime columns | `lineage_columns` (loess); prefer the method's own fitted curves (`--curves`) when available |
| Do methods agree, and does the order depend on the chosen start? | `trajectory_method_grid` |
| One gene along pseudotime | not these engines (use a line/curve plot of expression vs pseudotime) |
| Plain embedding with labels, densities, splits | `advanced_dim_plot`; lineage paths given as parameters also exist there, but no graph/velocity/outline layers |
| Only the loess curves of `lineagePlot()` | `lineage_plot` (two-file input, the older port) |
| Arbitrary displacement vectors without trajectory context | `embedding_vector_plot` |

Use `trajectory_dim_plot` for a single, publication panel; build multi-method comparisons with
`trajectory_method_grid` rather than placing separately rendered panels side by side, because
the grid uses one embedding, one outline set, one colour scale definition and one start check
for every panel.

## Interpretation limits (put the relevant ones in the legend)

- **Pseudotime is an ordering, not time.** It ranks cells along a fitted path from a root that
  you chose. Units differ between methods (diffusion distance, path length, probability-weighted
  steps); compare orders, not values, unless you rescale (`pseudotime_scale`).
- **The root is an input.** Every method returns small values near the root you gave it. The
  grid's caption says "The root is chosen, not inferred". Run every plausible root: if the order
  reverses with the root, the data give no direction.
- **Order is not lineage.** A smooth gradient over a continuum is expected for any
  transcriptional similarity, including activation states, cell cycle or stress. Lineage needs
  independent evidence (lineage tracing, clonal barcodes, time courses, known markers).
- **Embedding-dependent methods.** Principal curves and principal graphs fitted on a 2-D UMAP
  inherit its distortions; another UMAP seed can move branch points. Methods on a diffusion map
  or PCA are less exposed, but are still drawn on the UMAP here, where neighbours in the plot may
  not be neighbours in the space used.
- **Graph projection artefacts.** Cells far from a principal graph are projected to its nearest
  part, which can split one group into two colours. Check that the graph passes through each
  group. Cells outside the root's graph partition get NA (drawn in `na_color`, counted in the
  grid subtitles) - restrict to related cells or disable partitions upstream.
- **Group graph weights** (connectivities) measure how much more two groups are connected than
  expected at random. They are symmetric and carry no direction. Transition weights add a
  direction only from the model behind them (velocity or a pseudotime kernel). Thin edges below
  `group_graph_threshold` are hidden, which can make the graph look like a tree when it is not;
  state the threshold.
- **Velocity arrows** are a projection of a high-dimensional velocity onto 2-D and are sensitive
  to the embedding, the neighbourhood graph and the kinetic model. Grid averaging smooths
  opposing local flows into short arrows; per-cell arrows show raw noise. Check velocity per
  sample, against shuffled unspliced counts, and on genes with clear splicing kinetics before
  showing arrows. Never use velocity alone to claim a lineage. Grid arrows in empty areas mean
  `velocity_min_mass` is too low for the data size.
- **Outlines** are density contours holding `outline_level` of each group's cells (default 85%).
  They are descriptive and smoothed; small groups get wider kernels (at least 22% of the span
  below 60 cells), so their outlines look larger than the cells justify.
- **Loess lineages** (`lineage_columns`) are a smooth through cells ordered by pseudotime; at a
  branch the two curves can cut corners. Prefer the curves the method fitted.

## Comparing methods fairly (`trajectory_method_grid`)

1. **Same cells, same embedding, same groups.** Run every method on the same cell set and draw
   them on the same 2-D coordinates. The engine takes the coordinates of a cell's first row for
   the reference column; give identical coordinates on all rows of a cell.
2. **Same roots.** Give every method the same root group(s), chosen from biology (e.g. the
   progenitor) plus at least one alternative (e.g. a terminal state). A column per root shows
   whether a method merely follows the root.
3. **Rescale before comparing colours.** `pseudotime_scale: panel` (default, as in the project)
   maps each panel to 0-1, so only orders are comparable. `method` keeps the roots of one method on
   one range (shows whether a root compresses the scale). `none` draws raw values on one colour bar
   - only meaningful when methods share units.
4. **Check the start.** `drop_failed_root: true` replaces a panel by a note when the root group
   does not have the lowest median pseudotime; the subtitles list the median per group so the
   reader can see the ordering. Hidden panels are listed in `figure.json` (`panels_not_shown`) and
   `run.log`. Turn the check off (`false`) only to show the failure itself.
5. **Report NA cells.** The subtitle counts cells without pseudotime; many NA cells for one method
   mean it did not cover the data, not that the cells are late or early.
6. **Quantify agreement outside the figure.** Spearman correlation of pseudotime between methods
   per root (on cells with values in both) and the per-group medians (`panel_medians.csv`) belong
   in the text or a table. In the project's myeloid test, two diffusion-type methods correlated
   at 0.98 while a graph method reached only about 0.55 and did not place monocytes first.
7. **Same panel size.** Leave `width`/`height` at 0: the figure is 4 in per column and 4.5 in per
   method + 0.8 in (the project's `fig.size`). Smaller requests are raised to 2.6 in per column and
   3 in per row (logged), below which titles and medians overlap.

## Input tables and how to export them

All inputs are plain CSV/TSV. From the project's Seurat objects (results of `runTrajectory()`;
group `G`, embedding `HarmonyUMAP2D`, root `ROOT`):

```r
library(Seurat)
emb <- Embeddings(seu, "HarmonyUMAP2D")[, 1:2]
cells <- data.frame(cell = colnames(seu), UMAP_1 = emb[, 1], UMAP_2 = emb[, 2],
                    cell_type = seu@meta.data[[G]],
                    pseudotime = seu$Palantir_pseudotime,
                    seu@meta.data[, grep("^Slingshot_Lineage", colnames(seu@meta.data)), drop = FALSE])
write.csv(cells, "cells.csv", row.names = FALSE)

# fitted principal curves (what slingshotCurveLayers() draws) -> --curves
sl <- seu@tools[[paste("Slingshot", G, "HarmonyUMAP2D", sep = "_")]]
cv <- as.data.frame(slingshot::slingCurves(sl, as.df = TRUE))
write.csv(data.frame(lineage = cv$Lineage, order = cv$Order, x = cv[[1]], y = cv[[2]]), "curves.csv", row.names = FALSE)

# principal graph edges (visGraph) -> --graph
write.csv(seu@misc$Monocle3$edges[, c("x", "y", "xend", "yend")], "graph.csv", row.names = FALSE)

# group connectivities or transitions (pagaLayers) -> --group_edges
m <- as.matrix(seu@misc$PAGA$connectivities)          # or $transitions, then group_graph_directed: true
idx <- which(m > 0, arr.ind = TRUE)
write.csv(data.frame(from = rownames(m)[idx[, 1]], to = colnames(m)[idx[, 2]], weight = m[idx]),
          "group_edges.csv", row.names = FALSE)

# velocity projected on the same embedding (velocityLayers) -> --velocity
v <- Embeddings(seu, "SCVELOstochasticHarmonyUMAP2D")[, 1:2]
write.csv(data.frame(cell = rownames(v), velocity_1 = v[, 1], velocity_2 = v[, 2]), "velocity.csv", row.names = FALSE)
```

Long table for the grid, from the list of objects that `trajMethodGrid()` takes (named by root,
each with several methods recorded in `@misc$trajectory`):

```r
long <- do.call(rbind, lapply(names(trajs), function(r) {
  x <- trajs[[r]]; tr <- x@misc$trajectory; emb <- Embeddings(x, "HarmonyUMAP2D")[, 1:2]
  do.call(rbind, lapply(unique(tr$method), function(m) {
    cols <- intersect(tr$pseudotime[tr$method == m], colnames(x@meta.data))
    data.frame(method = m, root = r, cell = colnames(x), UMAP_1 = emb[, 1], UMAP_2 = emb[, 2],
               cell_type = x@meta.data[[G]],
               pseudotime = rowMeans(x@meta.data[, cols, drop = FALSE], na.rm = TRUE))  # several lineages: mean, as trajMethodGrid
  }))
}))
long$pseudotime[!is.finite(long$pseudotime)] <- NA
write.csv(long, "pseudotime_long.csv", row.names = FALSE)
```

For the grid's `--curves`, `--graph` and `--group_edges`, add a `method` column (and `root`
when the path depends on the root, e.g. principal curves refitted per root). From Python
(AnnData): `obsm["X_umap"]`, `obs["dpt_pseudotime"]`, `uns["paga"]["connectivities"]` (sparse,
rows/columns in category order of the group), `obsm["velocity_umap"]` give the same tables.

## Tuning guide

| Visual problem | Change | Range / note |
|---|---|---|
| Too many cells hide the curves | `point_size` 0.3-0.6, `point_alpha` 0.4-0.7 | curves keep a white halo: `line_bg_stroke` 0.5-1 |
| Curves hard to tell apart | `lineage_palette` (`Dark2`, `Set1`), or `lineage_color_mode: single` + `lineage_color` for one black path | single mode hides the lineage legend |
| Arrow heads too big or small | `lineage_arrow_length_mm` 1.5-4; velocity `velocity_arrow_length_mm` 0.8-2 | |
| Velocity grid too dense / arrows in empty space | `velocity_grid_n` 15-25; `velocity_min_mass` 3-10 for 1-5k cells, higher for larger data | mass is the summed kernel weight of nearby cells |
| Velocity arrows too long/short | `velocity_scale` 0.5-2 | length is relative (longest arrow = one grid step) |
| Too many cell arrows | `velocity_n_cells` 200-500 | evenly spaced, deterministic subset |
| Group graph cluttered | raise `group_graph_threshold` (0.05-0.2), `group_graph_label_show` only above `group_graph_label_min` 0.1-0.3; `group_graph_node_size_range` [2, 6] | state the threshold in the legend |
| Group names overlap nodes or markers | `label_size` 2.5-3.5; names of marked groups are lifted above the marker | shorten names in the data if two still collide |
| Outlines too loose/tight | `outline_level` 0.7-0.9; `outline_bandwidth` (embedding units, 0 = automatic) | |
| Outline colours too dark/light | `outline_darken` 0.5-0.8 | also colours the names |
| Light group colours invisible (yellows) | `palette: Paired` or `Dark2`, or `group_colors` for single groups | |
| Pseudotime colours: early/late not obvious | `pseudotime_palette: Spectral` (blue early, red late) or `viridis` (colour-blind safe, dark early) | |
| Different ranges across figures | `pseudotime_scale: minmax` (single plot) / `panel`, `method`, `none` (grid) | |
| Long legends | `legend_position: bottom` (legends stack, group keys wrap at 4 per row); set `height` +1-2 in | |
| Panel shape | `aspect_ratio` 1 for UMAP; 0 to fill the canvas | |
| Grid: long medians subtitle | `subtitle_wrap` 40-60 characters, or `median_subtitle_show: false` | |
| Grid: too many panels | `methods_include`, `method_order`, `root_order`, `reference_column_show: false` | size follows automatically |

## Render (plan, validate, render)

```bash
python -m omicscanvas plan --plugin trajectory_dim_plot \
  --input input=cells.csv --input curves=curves.csv \
  --set color_by=pseudotime --set value_column=pseudotime \
  --set 'root_groups=["HSPC"]' --set 'terminal_groups=["Monocyte","Neutrophil"]' \
  --output plans/trajectory.json
python -m omicscanvas validate --plan plans/trajectory.json
python -m omicscanvas render --plan plans/trajectory.json --output outputs/trajectory

python -m omicscanvas plan --plugin trajectory_method_grid \
  --input input=pseudotime_long.csv --input curves=curves.csv --input graph=graph.csv \
  --input group_edges=group_edges.csv \
  --set 'group_order=["HSPC","GMP","cMoP","Monocyte","Promyelocyte","Neutrophil"]' \
  --set pseudotime_scale=panel --output plans/method_grid.json
python -m omicscanvas validate --plan plans/method_grid.json
python -m omicscanvas render --plan plans/method_grid.json --output outputs/method_grid
```

Direct runs: see the `reproduce.command` in each example's `manifest.json`.

## Example bundles

`plugins/trajectory_dim_plot/examples/` (synthetic HSPC -> GMP -> monocyte / neutrophil branches,
`make_example_data.py`):

| Example | Demonstrates |
|---|---|
| `basic` | pseudotime colours, supplied lineage curves with arrows, root and terminal markers |
| `group_graph` | connectivity graph at group medians, weights printed above 0.1, group names |
| `velocity_grid` | per-cell velocity averaged on a 20 x 20 grid, outlines and names |
| `loess_lineages` | loess curves from two lineage pseudotime columns with whiskers |
| `principal_graph` | principal-graph segments over pseudotime rescaled 0-1 |
| `transitions_custom` | directed transitions, per-cell arrows, bottom legends, custom labels |

`plugins/trajectory_method_grid/examples/` (four generic methods, roots HSPC and Monocyte):

| Example | Demonstrates |
|---|---|
| `basic` | full grid with curves, graph and group graph; one panel hidden by the start check; NA cells counted |
| `shared_scale` | two methods on one raw scale, start check off |
| `method_scale_custom` | per-method scaling, no reference column or outlines, root order changed, fixed size |
