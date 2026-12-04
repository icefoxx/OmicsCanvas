# Metacell QC Plot

One panel per QC metric (cells per metacell, purity, compactness, separation and any extra metric)
with the distribution per group (usually the sample), a dashed line at each threshold and the share
of metacells failing it above every box.

## Input

`input_mode = metacells` (one row per metacell):

| Column | Parameter | Default names tried |
|---|---|---|
| group on the x axis | `group_column` | `sample`, `orig.ident`, `condition`, `group` |
| second grouping (side by side) | `split_column` | none |
| size | `size_column` | `size`, `n_cells`, `<method>_size` |
| purity | `purity_column` | `purity`, `<method>_purity` |
| compactness | `compactness_column` | `compactness` |
| separation | `separation_column` | `separation` |
| other metrics | `value_columns` | none |

`input_mode = cells` (one row per cell): `metacell_column`, `annotation_column` (cell type for purity),
`feature_columns` (embedding or PCA coordinates), `group_column`. The plugin computes per metacell:
size; purity = share of the majority `annotation_column` level; compactness = mean distance of member
cells to the centroid; separation = distance from the centroid to the nearest other centroid in the
same `group_column` level. `auto` picks `cells` when metacell ids repeat.

## Modes

`plot_type`: `box` (default, with points), `violin` (with a narrow box), `histogram` (stacked by
`color_by`). Thresholds: `size_threshold`, `purity_threshold` (0.8), `separation_threshold` (fail
below), `compactness_threshold` (fail above); 0 = no line.

## Main parameters

| Group | Parameters |
|---|---|
| Data | `input_mode`, `group_column`, `split_column`, metric columns, `value_columns`, `metrics_show`, `metacell_column`, `annotation_column`, `feature_columns`, `groups_include`, `groups_exclude`, `group_order` |
| Marks | `plot_type`, `points_show`, `point_size`, `point_alpha`, `bins`, `facet_ncol` |
| Thresholds | `size_threshold`, `purity_threshold`, `compactness_threshold`, `separation_threshold`, `threshold_fraction_show`, `threshold_color`, `label_size` |
| Colours | `color_by` (`none`, `group`, `split`), `box_fill`, `palette`, `group_colors` |
| Labels / legend | `title`, `subtitle`, `xlab`, `ylab`, `x_axis_text_angle`, `legend_*` |
| Export | `width`, `height`, `dpi` |

## Examples

| Example | Shows |
|---|---|
| `basic` | box plots per sample, purity threshold with % failing |
| `by_cell_type_violin` | violins by majority cell type split by condition, two thresholds |
| `histogram_thresholds` | stacked histograms of size and purity by sample |
| `from_cells` | metrics computed from a cell table |

Example data: `examples/make_example_data.py` (synthetic, seeded).

## Run

```bash
Rscript plugins/metacell_qc_plot/plot.R \
  --input plugins/metacell_qc_plot/examples/basic/input/metacells.csv \
  --params plugins/metacell_qc_plot/examples/basic/params.json --output /tmp/metacell_qc_plot_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json` (metric definitions, thresholds),
`run.log`, `data_used.csv` (long table drawn), `qc_summary.csv` (fraction failing per group and
metric, when a threshold is set); `error.json` on failure.
