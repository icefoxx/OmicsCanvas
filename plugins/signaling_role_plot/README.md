# Signaling Role Plot

Signaling roles of cell groups: how strongly each group sends (outgoing) and receives
(incoming) each pathway. Two views:

- **heatmap**: pathways x groups, one panel per condition, values divided by each pathway's
  maximum (relative strength, as in the usual role heatmaps); bars show the raw total per group
  (top) and per pathway (right).
- **scatter**: total outgoing vs incoming strength per group, point size = number of significant
  interactions the group takes part in; with two conditions as side-by-side panels on shared
  axes, or as arrows from the first to the second condition.

## Input

Main table (`--input`), either

- **interactions** (one row per sender, receiver, ligand-receptor pair: `source`, `target`,
  `prob`, `pval`, `pathway_name`, optional `condition`). Outgoing strength of a group for a
  pathway = sum of `prob` of its significant interactions as sender; incoming = as receiver.
- **roles** (auto-detected from `outgoing`/`incoming` columns): `group`, `pathway`, `outgoing`,
  `incoming`, optional `condition` — for example exported centrality scores. In this mode the
  scatter point size is the total strength (no interaction counts are available).

Optional `--group_sizes` (`group`, `n_cells`, optional `condition`) for `min_cells`
(interaction input only).

## Main parameters

| Group | Parameters |
|---|---|
| Data | `input_mode`, `source_column`, `target_column`, `value_column`, `pvalue_column`, `pathway_column`, `group_column`, `outgoing_column`, `incoming_column`, `condition_column`, `condition_order` |
| Statistics | `plot_type`, `pattern` (outgoing/incoming/overall), `row_scale`, `pvalue_threshold`, `min_cells`, `groups_include/exclude`, `group_order`, `pathways_include/exclude`, `top_n` |
| Layout | `comparison_layout` (panels/arrows), `cluster_rows`, `cluster_columns`, `marginal_bar_show` |
| Marks | `point_size`, `point_alpha`, `arrow_size`, `arrow_color` |
| Colours | `heatmap_palette`, `na_color`, `bar_color`, `palette`, `group_colors` |
| Labels / legend | `title`, `xlab`, `ylab`, `label_show`, `label_size`, axis text sizes, `legend_*`, `grid_show` |
| Export | `width`, `height`, `dpi` |

## Examples

| Example | Demonstrates |
|---|---|
| `basic` | outgoing role heatmap, Control and Mutant |
| `incoming_single` | incoming roles, one condition |
| `role_scatter` | outgoing vs incoming strength per group |
| `scatter_comparison` | arrows from Control to Mutant |
| `role_table` | pre-computed role table, overall pattern, top 12 pathways |

## Run

```bash
Rscript plugins/signaling_role_plot/plot.R \
  --input plugins/signaling_role_plot/examples/basic/input/interactions.csv \
  --group_sizes plugins/signaling_role_plot/examples/basic/input/group_sizes.csv \
  --params plugins/signaling_role_plot/examples/basic/params.json \
  --output /tmp/signaling_role_plot_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json`, `run.log`, `data_used.csv`;
`error.json` on failure. Dependencies: ComplexHeatmap, circlize, RColorBrewer, ggplot2, ggrepel.
See `skills/cell-communication-figures/SKILL.md`.
