# Group Heatmap

Standardized BioFigureAI wrapper for the original SCA `GroupHeatmap()` function.

## Run

```bash
Rscript plugins/group_heatmap/plot.R \
  --input plugins/group_heatmap/example_input.csv \
  --params plugins/group_heatmap/example_heatmap_params.json \
  --output /tmp/group_heatmap_heatmap_out
```

Every successful run writes `result.svg`, `result.pdf`, `result.png`, `figure.json`, `run.log`, and `selected_rows.csv`.

## Input

Use a wide table where each row is a cell/sample. Metadata columns can be used for `group_column` and `cell_annotation`; numeric feature columns are plotted.

## Key Parameters

- Data selection: `id_column`, `rows_include`, `rows_exclude`, `features`, `features_include`, `features_exclude`
- Grouping: `group_column`, `group_columns`, `group_order`, `group_sep`
- Annotation: `cell_annotation`, `top_annotation_labels`, `annotation_colors`, `annotation_palette`
- Feature groups: `feature_groups`, `feature_split`, `feature_order`, `feature_group_side`, `highlight_features`
- Plot modes: `plot_type` = `heatmap`, `dotplot`, `violin`, or `clustered_dotplot`
- Heatmap modes: `heatmap_mode` = `group` or `cell`
- Summary: `summary` = `mean`, `zscore`, `log1p`, or `within_group_zscore` (with `within_group_column`)
- Layout: `orientation`, `style`, `cluster_rows`, `cluster_columns`, `border`, `width`, `height`, `padding`
- Row/column text: `show_row_names`, `row_name_size`, `row_names_method`, `row_names_layers`, `show_column_names`, `column_name_size`
- Annotation labels: `show_top_annotation_name`, `top_annotation_name_angle`, `annotation_label_size`, `annotation_label_angle`
- Dot colour range: `dot_zscore_limits`, `dot_fill_limits` (two numbers; empty means data range)
- Dot layers: `add_dot`, `add_reticle`, `dot_range`, `clustered_dotplot_row_mm`, `clustered_dotplot_col_mm`
- Legends: `legend_position`, `annotation_legend_position`, `merge_legends`, `legend_title_size`, `legend_text_size`, `legend_key_size`
- Palettes/colors: `heatmap_palette`, `heatmap_colors`, `group_palette`, `group_colors`, `annotation_colors`

## Nested group dot plots

With two `group_columns` (broad first, e.g. `["cluster", "condition"]`), a dot plot has one column per combination:

- `summary: within_group_zscore` with `within_group_column: cluster` scales each feature across the conditions inside each cluster. Colours compare conditions within a cluster, not clusters with each other.
- `column_split_column`, `column_split_color`, `column_split_width` draw separators between cluster blocks.
- `position_tracks_side` (`bottom`/`top`), `position_label_angle`, `position_label_wrap`, `position_label_max_chars`, `position_label_size` control the label tracks that name each level; set `show_column_names: false` to avoid repeating the names.
- `show_group_strip` draws the coloured group strip above a single-level dot plot.

`annotation_colors` accepts one `{level: colour}` map or a map per annotation (`{"condition": {...}, "batch": {...}}`). `heatmap_palette: vlag` (also `rdbu`, `rdbu_r`) gives a blue-white-red scale. gg-based outputs (dot plot, violin) honour `padding` (mm, top/right/bottom/left).

Examples: `hierarchical_dotplot`, `dotplot_annotation_colors`.

Both original SCA names such as `group.by` and frontend-friendly names such as `group_column` are accepted.
## Reproducible examples

Bundles are in `plugins/group_heatmap/examples/<id>/`. Each contains `params.json`, copied command inputs under `input/`, and `expected/result.png`. `manifest.json` is the machine-readable entry point and records how to rerun the example.

