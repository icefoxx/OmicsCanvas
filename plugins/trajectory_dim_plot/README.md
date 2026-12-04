# Trajectory Embedding

Cells on a 2-D embedding coloured by group or pseudotime, with any combination of trajectory
layers: lineage curves, a principal graph, a weighted group graph (connectivities or
transitions), velocity arrows, group density outlines and names, and root/terminal markers.

Table-based port of the SCA functions `trajDimPlot()`, `lineageLayers()`,
`slingshotCurveLayers()`, `pagaLayers()`, `velocityLayers()`, `visGraph()`,
`groupOutlineData()` and `addGroupOutline()`. The plugin draws supplied results; it does not
infer trajectories, pseudotime or velocity (the only fits it makes are the optional loess curves
through pseudotime columns and the kernel average of velocity on a grid, as the SCA layers did).

## Input

Main table (`--input`), one row per cell:

| Column | Parameter (default) | Needed for |
|---|---|---|
| cell id | `id_column` (`cell`) | velocity in `grid`/`cell` mode |
| embedding x, y | `x_column`, `y_column` (`UMAP_1`, `UMAP_2`) | always |
| group | `group_column` (`cell_type`) | `color_by = group`, outlines, names, markers, group graph |
| pseudotime | `value_column` (`pseudotime`) | `color_by = pseudotime`; NA = not on the trajectory |
| one pseudotime per lineage | `lineage_columns` | loess lineage curves (NA off the lineage) |

Optional tables (CSV/TSV; the flag is the input id):

| Flag | Columns | Drawn as |
|---|---|---|
| `--curves` | `lineage`, `order`, `x`, `y` | fitted curves (e.g. principal curves), one path per lineage in `order`, arrow at the end |
| `--graph` | `x`, `y`, `xend`, `yend` | principal-graph edges as segments |
| `--group_edges` | `from`, `to`, `weight` | group graph: nodes at group medians (size = cells), edge width = weight |
| `--group_nodes` | `group`, `x`, `y` | optional node positions overriding the group medians |
| `--velocity` | `cell`, `velocity_1`, `velocity_2` (or `x`, `y`, `vx`, `vy` for `supplied`) | arrows |

Velocity components must be in embedding units (velocity projected onto the same embedding).

## Main parameters

| Goal | Parameters |
|---|---|
| Colour | `color_by` (`group`/`pseudotime`), `palette`, `group_colors`, `pseudotime_palette`, `pseudotime_scale` (`none`/`minmax`), `na_color` |
| Curves | `lineage_color_mode` (`lineage` with legend / `single` colour), `lineage_line_width`, `line_bg`, `line_bg_stroke`, `lineage_arrow`, `span`, `trim`, `whiskers` |
| Group graph | `group_graph_directed`, `group_graph_threshold`, `group_graph_edge_width_range`, `group_graph_node_size_range`, `group_graph_label_show`, `group_graph_label_min` |
| Velocity | `velocity_mode` (`grid`/`cell`/`supplied`), `velocity_grid_n`, `velocity_min_mass`, `velocity_n_cells`, `velocity_scale` |
| Outlines and names | `outline_show`, `outline_level`, `outline_bandwidth`, `label_show`, `outline_darken` |
| Markers | `root_groups`, `terminal_groups`, `root_color`, `terminal_color`, `marker_size` |
| Layout | `legend_position`, `aspect_ratio`, `width`, `height`, `dpi` |

Layer order (bottom to top): cells, outlines, graph, velocity, group graph, curves, markers,
names. Full list with defaults: `params_schema.json`. Parameters of a layer act only when its
table (or `lineage_columns`) is given; their `help` says so.

Not ported: streamline velocity (needs metR, not installed) and reading results from Seurat
objects (export tables instead; see `skills/trajectory-embedding-figures/SKILL.md`).

## Run

```bash
Rscript plugins/trajectory_dim_plot/plot.R \
  --input plugins/trajectory_dim_plot/examples/basic/input/cells.csv \
  --curves plugins/trajectory_dim_plot/examples/basic/input/curves.csv \
  --params plugins/trajectory_dim_plot/examples/basic/params.json \
  --output /tmp/trajectory_dim_plot_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json` (layers, groups, colours,
edges drawn, velocity mode), `run.log`, `data_used.csv` and, per layer, `curves_used.csv`,
`group_edges_used.csv`, `velocity_used.csv`, `outlines_used.csv`. Errors write `error.json`.

## Examples

Synthetic branching trajectory (HSPC to GMP, then a monocyte or a neutrophil branch), generated
by `examples/make_example_data.py`.

| Example | Shows |
|---|---|
| `basic` | pseudotime colours, two supplied lineage curves, root and terminal markers |
| `group_graph` | group connectivity graph with weights printed, group names |
| `velocity_grid` | velocity averaged on a grid, outlines and names |
| `loess_lineages` | loess curves through two lineage pseudotime columns, whiskers, outlines |
| `principal_graph` | principal-graph edges on pseudotime scaled 0-1 |
| `transitions_custom` | directed transitions, per-cell velocity arrows, legend at the bottom |
