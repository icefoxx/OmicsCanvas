# Trajectory Method Grid

A grid of embeddings that compares trajectory methods and root choices in one figure: one row
per method, a first (reference) column with cells coloured by group and the method's path, then
one column per root with the pseudotime of that run. Table-based port of the SCA function
`trajMethodGrid()` (with `groupOutlineData()`/`addGroupOutline()` and the curve, graph and
group-graph path layers). Shared helpers: `R/runtime/trajectory_layers.R`.

## Input

Main table (`--input`), long format, one row per method x root x cell:

| Column | Parameter (default) |
|---|---|
| method | `method_column` (`method`) |
| root group | `root_column` (`root`) |
| cell id | `id_column` (`cell`) |
| embedding x, y | `x_column`, `y_column` (`UMAP_1`, `UMAP_2`), the same for all rows of a cell |
| pseudotime | `value_column` (`pseudotime`), NA allowed |
| group | `group_column` (`cell_type`), optional but needed for outlines, names, medians and the start check |

Optional path tables, each with a `method` column; `root` is optional (missing or empty = all roots):

| Flag | Columns | Drawn |
|---|---|---|
| `--curves` | `method`, `root`, `lineage`, `order`, `x`, `y` | reference column: curves of the first root, no arrows; pseudotime panels: curves of that root with arrows |
| `--graph` | `method`, `root`, `x`, `y`, `xend`, `yend` | graph edges in the reference column and the pseudotime panels |
| `--group_edges` | `method`, `from`, `to`, `weight` | reference column only: edges between group medians, width = weight, weights above `group_graph_label_min` printed |

## Main parameters

| Goal | Parameters |
|---|---|
| Which panels | `methods_include`, `method_order`, `root_order`, `reference_column_show` |
| Colour scale | `pseudotime_scale`: `panel` (0-1 within each panel, the project default), `method` (0-1 within each method), `none` (raw values on one shared scale); `pseudotime_palette` |
| Start check | `drop_failed_root`: a panel is replaced by a note when the root group does not have the lowest median pseudotime |
| Annotation | `outline_show`, `outline_level`, `label_show`, `median_subtitle_show`, `subtitle_wrap`, `caption_show` |
| Paths | `curve_line_width`, `curve_color`, `line_bg`, `line_bg_stroke`, `lineage_arrow`, `group_graph_threshold`, `group_graph_label_min` |
| Size | `width`, `height`: 0 = automatic, 4 x columns wide and 4.5 x methods + 0.8 high (the `fig.size` attribute of `trajMethodGrid()`); smaller requests are raised to 2.6 in per column and 3 in per row and logged |

## Run

```bash
Rscript plugins/trajectory_method_grid/plot.R \
  --input plugins/trajectory_method_grid/examples/basic/input/pseudotime_long.csv \
  --curves plugins/trajectory_method_grid/examples/basic/input/curves.csv \
  --graph plugins/trajectory_method_grid/examples/basic/input/graph.csv \
  --group_edges plugins/trajectory_method_grid/examples/basic/input/group_edges.csv \
  --params plugins/trajectory_method_grid/examples/basic/params.json \
  --output /tmp/trajectory_method_grid_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json` (methods, roots, scaling,
colour limits, panels not shown, automatic and used size), `run.log`, `data_used.csv`
(with the scaled value), `panel_medians.csv` (median pseudotime per method, root and group).
Errors write `error.json`.

## Examples

Synthetic branching trajectory "run" by four generic methods from two roots
(`examples/make_example_data.py`). One method started at Monocyte actually starts inside cMoP,
and from HSPC it leaves 31 late neutrophils without pseudotime, so the start check and NA
handling are visible.

| Example | Shows |
|---|---|
| `basic` | 4 methods x (reference + 2 roots), curves, graph and group graph, automatic size |
| `shared_scale` | 2 methods on one raw colour scale, start check off |
| `method_scale_custom` | scaling per method, no reference column or outlines, roots reordered, fixed size |
