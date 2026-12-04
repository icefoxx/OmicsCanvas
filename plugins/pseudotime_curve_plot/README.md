# Pseudotime Curve Plot

Fitted expression curves of chosen genes along pseudotime, one colour per lineage, over the
cells (coloured by cell group) with pointwise confidence bands. Panels by gene (compare
lineages), by lineage (compare the order in which genes change), or by gene module (z-scored
gene curves and the module mean).

Workflow guide: `skills/pseudotime-gene-dynamics/SKILL.md`.

## Input

`--input` (required): the same three shapes as `pseudotime_gene_heatmap` (`input_mode`):

| Shape | Columns |
|---|---|
| `wide` (per cell) | pseudotime (`pseudotime_column`, or `pseudotime_columns` = one column per lineage, NA off the lineage), optional `lineage_column`, optional `group_column`, one numeric column per gene |
| `long` (per cell and gene) | `pseudotime_column`, `lineage_column`, `feature_column`, `value_column`, optional `group_column` |
| `fitted` (curves only, no cells) | `feature_column`, `lineage_column`, `pseudotime_column`, `fit_column`, optional `se_column`, `p_val_adj`, `dev_expl` |

`--fit` (optional): fitted curves drawn over the cells of a per-cell table instead of fitting.

## Method (port of pseudotimeCurvePlot)

GAM `y ~ s(t, k = spline_df)` (REML) or loess per gene and lineage, predicted on `n_bins` even
points; band = fit +/- z * se at `confidence_level` (pointwise, not simultaneous). Cell values
above `value_cap_quantile` are drawn at the cap. Genes: `features_include` (only these are
fitted), else the `top_n` genes by deviance explained among those with adjusted P <
`padj_cutoff` on every lineage. `facet_by = module`: curves on all lineages are z-scored per gene
and clustered by k-means into `n_modules` modules numbered by peak position.

## Main parameters

| Group | Parameters |
|---|---|
| Data | `input_mode`, `pseudotime_columns`, `pseudotime_column`, `lineage_column`, `id_column`, `feature_columns`, `feature_column`, `value_column`, `fit_column`, `se_column`, `group_column`, `lineages_include`, `features_include`, `features_exclude`, `top_n` |
| Statistics | `fit_method`, `spline_df`, `loess_span`, `n_bins`, `padj_cutoff`, `confidence_level`, `value_cap_quantile` |
| Layout | `facet_by`, `n_modules`, `facet_ncol`, `facet_scales` |
| Marks | `point_show`, `point_size`, `point_alpha`, `point_color`, `band_show`, `band_alpha`, `line_width`, `module_line_alpha` |
| Colours | `line_palette`, `line_colors`, `palette`, `group_colors` |
| Labels / legend / theme | `title`, `subtitle`, `xlab`, `ylab`, `title_size`, `axis_label_size`, `facet_text_x_size`, `legend_*`, `font_family`, `base_size`, `panel_border_show`, `grid_show` |
| Export | `width`, `height`, `dpi` |

## Examples

| Example | Shows |
|---|---|
| `basic` | one panel per gene, two lineages, cells coloured by cell type, 95% bands |
| `genes_by_lineage` | one panel per lineage, five genes overlaid, no cells |
| `module_trends` | 40 genes in six modules; thin gene lines and module means per lineage |
| `fitted_curves` | pre-fitted table with standard errors, 99% bands, shared x axes |

Example data: `examples/make_example_data.py` (reuses the seeded generator of
`pseudotime_gene_heatmap`).

## Run

```bash
Rscript plugins/pseudotime_curve_plot/plot.R \
  --input plugins/pseudotime_curve_plot/examples/basic/input/cells_wide.csv \
  --params plugins/pseudotime_curve_plot/examples/basic/params.json \
  --output /tmp/pseudotime_curve_plot_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json`, `run.log`, `data_used.csv`
(drawn curves and bands), `points_used.csv` (drawn cells), `pseudotime_gene_stats.csv`;
`error.json` on failure.

Input handling and fitting come from `R/runtime/pseudotime_fit.R`
(shared, so both plugins give identical curves); this plugin needs that plugin directory.
Packages: ggplot2, ggnewscale, mgcv (GAM fits only).
