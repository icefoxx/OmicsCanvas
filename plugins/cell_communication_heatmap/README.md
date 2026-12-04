# Cell Communication Heatmap

Sender x receiver heatmap of predicted cell-cell communication (number of significant
ligand-receptor pairs, or summed communication probability), with bars of the incoming (top) and
outgoing (right) totals; the difference between two conditions on a diverging scale; or a
ligand-receptor bubble matrix (pairs x sender -> receiver, colour = probability, size = p-value
class). Works from tables only.

## Input

Main table (`--input`): the long interaction table (one row per sender, receiver and
ligand-receptor pair: `source`, `target`, `prob`, `pval`, `pathway_name`, `ligand`,
`receptor` or `interaction_name_2`, optional `condition`), or an aggregated sender-receiver table
(`input_mode = aggregated`, matrix and differential modes only). Column names are auto-detected
or mapped with the `*_column` parameters. Optional `--group_sizes` (`group`, `n_cells`,
optional `condition`) for the `min_cells` filter.

## Modes

| `plot_type` | Shows |
|---|---|
| `matrix` | one heatmap per condition on one colour scale; empty cells white |
| `differential` | second minus first condition of `condition_order`; blue-white-red, signed bars |
| `bubble` | top `top_n` ligand-receptor pairs for `sources_include` -> `targets_include`; with conditions, Control and Mutant side by side for each sender -> receiver |

## Main parameters

| Group | Parameters |
|---|---|
| Data | `input_mode`, `source_column`, `target_column`, `value_column`, `pvalue_column`, `pathway_column`, `interaction_column`, `ligand_column`, `receptor_column`, `condition_column`, `condition_order` |
| Statistics | `plot_type`, `measure`, `normalize`, `pvalue_threshold`, `min_cells`, `groups_include/exclude`, `group_order`, `pathways_include/exclude`, `sources_include`, `targets_include`, `top_n` |
| Layout | `split_pathways` (bubble), `cluster_rows`, `cluster_columns`, `marginal_bar_show` |
| Marks | `show_value`, `value_text_size`, `border_color`, `point_size` |
| Colours | `heatmap_palette`, `low_color`, `mid_color`, `high_color`, `na_color`, `palette`, `group_colors` |
| Labels / legend | `title`, `subtitle`, `x_axis_text_size`, `y_axis_text_size`, `x_axis_text_angle`, `legend_*` |
| Export | `width`, `height`, `dpi` |

Bubble sizes are p-value classes (`p < 0.01`, `0.01 <= p < 0.05`, and `p >= 0.05` when
`pvalue_threshold` is raised) because permutation p-values are often exactly 0.

## Examples

| Example | Demonstrates |
|---|---|
| `basic` | count matrices, two conditions on one colour scale |
| `strength_single` | strength matrix with cell values |
| `differential` | Mutant minus Control strength |
| `lr_bubble` | ligand-receptor bubbles grouped by pathway |
| `lr_bubble_comparison` | Macrophage signals in Control vs Mutant |

## Run

```bash
Rscript plugins/cell_communication_heatmap/plot.R \
  --input plugins/cell_communication_heatmap/examples/basic/input/interactions.csv \
  --group_sizes plugins/cell_communication_heatmap/examples/basic/input/group_sizes.csv \
  --params plugins/cell_communication_heatmap/examples/basic/params.json \
  --output /tmp/cell_communication_heatmap_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json`, `run.log`, `data_used.csv`;
`error.json` on failure. Dependencies: ComplexHeatmap, circlize, RColorBrewer, ggplot2.
See `skills/cell-communication-figures/SKILL.md`.
