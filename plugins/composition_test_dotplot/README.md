# Composition Enrichment Dot Matrix

Tests whether each cluster (row) is over- or under-represented in each condition (column) and
draws the result as a dot matrix: the effect (log2 odds ratio or Ro/e) is the dot colour, the
significance is the dot size and/or stars, and the cell totals of rows and columns are bars in the
margins. Port of the project functions `composition.test()`, `propTest()`, `fisher4table()`,
`dotplot.local()` and `draw_composition_dotplot()`, plus a sample-level test for data with
biological replicates. Drawing uses ComplexHeatmap and circlize.

Not covered by `stat_plot` / `balloon_plot` / `threshold_matrix_heatmap`: those draw given values
or proportions; none of them runs a per-cell contingency test or a replicate-aware test, and none
maps a signed effect and a p value onto the same mark.

## Input

`input_mode = cells` (one row per cell; CSV/TSV):

| Column | Parameter | Default fallback names |
|---|---|---|
| row variable, e.g. cluster or cell type | `row_column` | cluster, cell_type, celltype, seurat_clusters, annotation |
| column variable, e.g. condition or tissue | `column_column` | condition, group, treatment, genotype, orig.ident |
| biological replicate (only for sample-level tests) | `sample_column` | sample, sample_id, replicate, orig.ident |

`input_mode = matrix`: first column (or `row_id_column`) holds row ids, every other numeric column
is a count per condition/sample. Non-integer values are rounded and logged; negative values fail.

`auto` picks `cells` when a row and a column variable can be found, otherwise `matrix`.

## Tests (`stat_method`)

| Value | What is compared | Needs |
|---|---|---|
| `fisher` (default) | for every row x column, the 2x2 table (this row / other rows) x (this column / other columns), Fisher's exact test; one test per cell, as in `fisher4table` | cells or matrix |
| `sample_t` | per-sample proportions of the row, samples of this column vs samples of all other columns, Welch t-test | cells + `sample_column`, >= 2 samples per side |
| `sample_wilcox` | same, Wilcoxon rank-sum (with 3 vs 3 samples the smallest two-sided p is 0.1; 3 vs 6 gives 0.024) | as above |
| `sample_logit_t` | same, Welch t-test on logit((k + 0.5) / (n + 1)) proportions (a propeller-like transform without variance moderation) | as above |

P values are corrected over all cells with `p_adjust` (BH default). Effects (`effect_metric`):
`log2_or` (Fisher conditional MLE; Haldane +0.5 odds ratio when a count is 0; for sample tests the
odds ratio of the mean proportions), `roe` (observed / expected, centred at 1) or `log2_roe`.

## Main parameters

| Group | Parameters |
|---|---|
| Data | `input_mode`, `row_column`, `column_column`, `sample_column`, `row_id_column`, `rows_include/exclude`, `columns_include/exclude`, `min_row_sum` |
| Statistics | `stat_method`, `effect_metric`, `p_adjust`, `p_source`, `significance_cutoff`, `star_thresholds` |
| Marks | `size_by`, `p_cap`, `dot_scale`, `dot_min_fraction`, `nonsig_alpha`, `stars_show`, `star_size`, `cell_text`, `cell_text_size`, `row_totals_show`, `column_totals_show`, `bar_size`, `cell_size` |
| Colours | `heatmap_colors` (low, centre, high), `effect_limits`, `bar_color` |
| Layout | `row_order`, `column_order`, `cluster_rows`, `cluster_columns`, `cluster_method`, `transpose` |
| Labels / legend | `title`, `title_size`, `row_name_size`, `column_name_size`, `x_axis_text_angle`, `legend_*` |
| Export | `width`, `height` (inches), `dpi` |

Cells are square; with `cell_size = 0` the cell size is fitted so the whole figure (labels,
dendrograms, bars, legends) fits `width` x `height`.

Mode-gated parameters: `star_size` only with `stars_show`; `cell_text_size` only with `cell_text`;
`significance_cutoff` only with `nonsig_alpha < 1`; `cluster_method` only with clustering;
`p_cap`/`dot_min_fraction` only with `size_by = significance`; `sample_column` only for sample tests;
`row_id_column` only in matrix mode; `min_row_sum` only when a row is below it.

## Run

```bash
Rscript plugins/composition_test_dotplot/plot.R \
  --input plugins/composition_test_dotplot/examples/basic/input/cells_by_condition.csv \
  --params plugins/composition_test_dotplot/examples/basic/params.json \
  --output /tmp/composition_test_dotplot_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json` (method, correction, limits,
number significant), `run.log`, `data_used.csv` (one row per cell: count, totals, p, adjusted p,
odds ratio, Ro/e, percentages, stars), and `sample_proportions.csv` for sample-level tests;
`error.json` on failure.

## Examples

| Example | Shows |
|---|---|
| `basic` | per-cell Fisher, log2 odds ratio colour, -log10 BH p size, marginal totals |
| `stars_percent` | equal dots with % of each condition, stars, faded non-significant cells, clustered rows |
| `sample_replicates` | `sample_logit_t` on the same cells: the one-sample plasmacytoid DC spike is no longer significant |
| `count_matrix` | clusters x tissues count matrix, Ro/e, counts in cells, both axes clustered |

Example inputs are synthetic: `examples/make_example_data.py` (seeded) regenerates them.
