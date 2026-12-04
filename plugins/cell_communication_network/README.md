# Cell Communication Network

Directed network of predicted cell-cell communication between cell groups: groups sit on a
circle, an arrow from sender to receiver has a width proportional to the number of significant
ligand-receptor pairs (**count**) or to the sum of their communication probabilities
(**strength**). One panel per condition (and optionally per pathway) on a shared scale, the
difference between two conditions (red = higher, blue = lower in the second condition), or a
chord diagram. Works from tables only; no analysis object or inference package is needed.

## Input

Main table (`--input`, CSV/TSV), either

- **interactions** (default, auto-detected): one row per sender, receiver and ligand-receptor
  pair, as written by a ligand-receptor inference tool (for example the long communication table
  of a CellChat-style analysis). Columns (names auto-detected, or mapped with `*_column`):

  | Column | Default names | Required |
  |---|---|---|
  | sender | `source`, `sender`, `from` | yes |
  | receiver | `target`, `receiver`, `to` | yes |
  | probability | `prob`, `weight`, `strength`, `value` | yes |
  | p-value | `pval`, `pvalue`, `p_value` | no (all rows kept) |
  | pathway | `pathway_name`, `pathway` | no |
  | condition | `condition`, `datasets`, `dataset` | no |

- **aggregated**: one row per sender-receiver pair (and condition) with a ready value in
  `value_column`; values are summed per pair and drawn as they are.

Optional `--group_sizes` table: `group`, `n_cells` and optionally `condition`. It sets the node
area (proportional to cells) and the `min_cells` filter.

## Modes

| `plot_type` | Shows |
|---|---|
| `circle` | one network per condition; `split_pathways = true` adds one row per pathway |
| `differential` | second minus first condition of `condition_order` |
| `chord` | chord diagram (sector = total sent + received; links coloured by sender) |

## Main parameters

| Group | Parameters |
|---|---|
| Data | `input_mode`, `source_column`, `target_column`, `value_column`, `pvalue_column`, `pathway_column`, `condition_column`, `condition_order` |
| Statistics | `plot_type`, `measure` (`count`/`strength`), `normalize` (`none`/`total`), `pvalue_threshold`, `min_cells`, `groups_include/exclude`, `group_order`, `pathways_include/exclude` |
| Layout | `split_pathways`, `top_n`, `shared_scale`, `edge_top_fraction`, `self_loop_show` |
| Marks | `edge_width_min/max`, `edge_alpha`, `edge_curvature`, `arrow_size`, `node_size_min/max` |
| Colours | `palette`, `group_colors`, `high_color`, `low_color` |
| Labels / legend | `title`, `subtitle`, `label_show`, `label_size`, `label_wrap_width`, `legend_*`, `size_legend_title` |
| Export | `width`, `height` (inches), `dpi` |

Edges take the sender's colour (circle). Node size has no legend; the cell numbers are in
`figure.json`. In `differential` mode nodes are drawn at one size.

## Examples

| Example | Demonstrates |
|---|---|
| `basic` | counts in Control and Mutant on one scale, node area from `group_sizes` |
| `strength_single` | strength in one condition, strongest 60% of links |
| `differential` | Mutant minus Control |
| `pathway_panels` | CCL, VEGF, SPP1 x condition |
| `chord` | chord layout of CXCL + CCL |

Example data are synthetic (`examples/make_example_data.py`, seeded).

## Run

```bash
Rscript plugins/cell_communication_network/plot.R \
  --input plugins/cell_communication_network/examples/differential/input/interactions.csv \
  --group_sizes plugins/cell_communication_network/examples/differential/input/group_sizes.csv \
  --params plugins/cell_communication_network/examples/differential/params.json \
  --output /tmp/cell_communication_network_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json`, `run.log`, `data_used.csv`
(the edges drawn); `error.json` on failure. Dependencies: ggplot2, circlize (chord), svglite, ragg.
See `skills/cell-communication-figures/SKILL.md` for interpretation and tuning.
