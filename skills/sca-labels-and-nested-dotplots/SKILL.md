---
name: sca-labels-and-nested-dotplots
description: Label single-cell embeddings with names or numbered keys, keep masked cells out of the legend, and draw nested group dot plots (treatment within cell type) with within-group z-scores, column separators, label tracks and per-annotation colours in OmicsCanvas.
metadata:
  role: plot_workflow
---

# Embedding labels and nested group dot plots

Two engines share the SCA plotting code in `R/sca/`: `advanced_dim_plot` (via `advDimPlot.R`) and `group_heatmap` (via `GroupHeatmap.R`). Read each plugin's `params_schema.json` for the full contract. This skill covers the options added when the SCA code was merged with a project copy (2026-12-04).

## Embedding labels (`advanced_dim_plot`)

| Goal | Parameters | Example |
|---|---|---|
| Group names written at each group centre | `label_groups: true`, `label_insitu: true` | `examples/group_names_insitu` |
| Numbers on the map, `n: name` keys in the legend | `label_groups: true`, `advdim_numbered_legend: true` (default) | `examples/group` |
| Numbers that match zero-based cluster ids | `cluster_idx_start: 0` | `examples/numbered_from_zero` |
| Masked cells grey, without a "Background" key | `background_column`, `background_cutoff`, `bg_legend: false` | `examples/background_legend_off` |

Labels are repelled with a tiny force so they stay at the group centre but are pushed inside the panel when the group sits on the edge. Check long names near the border of the rendered image; shorten them in the data if two labels still overlap.

`cluster_idx_start` changes only the displayed numbers, not group order. Use it when the numbers must match cluster ids from another table. `bg_legend` only affects the legend: masked cells are still drawn in `background_color`.

## Nested group dot plots (`group_heatmap`, `plot_type: dotplot`)

Use two `group_columns`, broad first (e.g. `["cluster", "condition"]`). Each dot column is one cluster × condition combination.

| Goal | Parameters |
|---|---|
| Compare treatments inside each cell type | `summary: within_group_zscore`, `within_group_column: cluster` |
| Separate the cell-type blocks | `column_split_column: cluster`, `column_split_color`, `column_split_width` |
| Name both levels under (or above) the dots (set `show_column_names: false` so names are not repeated) | `position_tracks_side: bottom` or `top`; `position_label_angle`, `position_label_wrap`, `position_label_max_chars`, `position_label_size` |
| Same colour range across panels or figures | `dot_zscore_limits: [-1.5, 1.5]` (z-score summaries) or `dot_fill_limits: [lo, hi]` (mean / log1p) |
| Hide the coloured group strip above a single-level dot plot | `show_group_strip: false` |

Example: `examples/hierarchical_dotplot`.

`within_group_zscore` scales each feature across the subgroups within one parent group, so colours are comparable within a cell type, not between cell types. Say so in the legend or caption. Use `summary: zscore` for comparisons across all columns. Dot size stays the unscaled percentage of expressing cells.

## Per-annotation colours (`group_heatmap`)

`annotation_colors` accepts one map for every annotation (`{"DrugA": "#D95F02"}`) or a map per annotation (`{"condition": {...}, "batch": {...}}`). Use the per-annotation form when two annotations share level names or need separate colour sets. Example: `examples/dotplot_annotation_colors`, which also fixes `dot_zscore_limits: [-2, 2]` with the diverging `RdBu` palette.

`heatmap_palette: vlag` (also `rdbu`, `rdbu_r`) gives a blue-white-red scale even though these names are not in `assets/palettes.rds`. Other unknown names fall back to Spectral with a warning.

## Render

Follow `skills/omicscanvas-render/SKILL.md`, for example:

```bash
python -m omicscanvas plan --plugin group_heatmap --input input=cells.csv \
  --set id_column=cell --set 'group_columns=["cluster","condition"]' \
  --set plot_type=dotplot --set summary=within_group_zscore --set within_group_column=cluster \
  --set column_split_column=cluster --set 'dot_zscore_limits=[-1.5,1.5]' \
  --set show_column_names=false --output plans/nested_dot.json
```

Input for both engines is one row per cell: an id, the group columns, and either embedding coordinates or feature expression columns. The engines do not compute embeddings, clusters or normalisation.
