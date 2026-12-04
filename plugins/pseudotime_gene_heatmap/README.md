# Pseudotime Gene Heatmap

Genes that change along pseudotime as a heatmap of fitted expression: one row per gene, one
column per pseudotime bin, one panel per lineage. Rows are split into gene modules numbered by
the position of their peak, so the figure reads as a cascade. Bars above each panel show
pseudotime and the most frequent cell group per bin; optional tick columns mark gene sets,
callouts name the top genes of each module, and gene-set terms enriched in each module can be
printed beside it.

Workflow guide: `skills/pseudotime-gene-dynamics/SKILL.md`.

## Input

`--input` (required), one of three shapes (`input_mode`; `auto` detects):

| Shape | Columns |
|---|---|
| `wide` (per cell) | cell id (optional), pseudotime (`pseudotime_column`, or one column per lineage in `pseudotime_columns`, NA off the lineage), optional `lineage_column`, cell group columns, one numeric column per gene (`feature_columns`; empty = every fully numeric unmapped column) |
| `long` (per cell and gene) | `id_column`, `pseudotime_column`, `lineage_column`, `feature_column` (gene), `value_column` (expression), cell group columns |
| `fitted` (curves) | `feature_column` (gene), `lineage_column`, `pseudotime_column` (grid), `fit_column`, optional `se_column`, optional `p_val_adj` and `dev_expl` (used to rank genes) |

Optional extra tables:

- `--fit`: a fitted curve table (shape above) used instead of fitting the per-cell table; the
  cells still give the group bars. Lineage names must match.
- `--gene_sets`: two columns `term`, `gene` (one row per gene and set). Each module is tested
  against each set (one-sided hypergeometric, universe = all fitted genes, BH within module).

Expression should be log-normalised values (e.g. the Seurat `data` layer). Rows with a
non-numeric pseudotime or value are dropped and logged.

## Method (port of fitPseudotimeGenes / pseudotimeHeatmap)

1. Per lineage and gene: `mgcv::gam(y ~ s(t, k = spline_df), method = "REML")` (or loess with
   `loess_span`), predicted on `n_bins` even points between the first and last cell. Fits are
   clipped at 0 when all input values are non-negative. P values of the smooth term are
   BH-adjusted within each lineage; deviance explained ranks genes.
2. Per lineage the `top_n` genes with adjusted P < `padj_cutoff`, by deviance explained; the
   union present on every lineage is drawn (`features_include` replaces this).
3. Rows scaled across all panels (`scale_method`), clustered into `n_modules` modules
   (`module_method`), modules numbered by mean peak column, rows ordered by module then peak.

## Main parameters

| Group | Parameters |
|---|---|
| Data | `input_mode`, `pseudotime_columns`, `pseudotime_column`, `lineage_column`, `id_column`, `feature_columns`, `feature_column`, `value_column`, `fit_column`, `se_column`, `annotation_columns`, `lineages_include`, `features_include`, `features_exclude` |
| Statistics | `fit_method`, `spline_df`, `loess_span`, `n_bins`, `top_n`, `padj_cutoff`, `scale_method`, `module_method`, `n_modules` |
| Layout | `lineages_flip`, `panel_gap`, `annotation_height` |
| Annotation | `feature_marks`, `mark_color`, `terms_top_n`, `terms_padj_cutoff`, `terms_wrap_width`, `terms_size` |
| Colours | `heatmap_colors`, `value_limits`, `pseudotime_colors`, `annotation_palette`, `annotation_colors` |
| Labels | `title`, `title_size`, `label_show`, `selected_labels`, `label_top_n`, `label_size`, `row_names_show`, `row_name_size` |
| Legend / theme / export | `legend_*`, `font_family`, `base_size`, `width`, `height`, `dpi` |

Full list with defaults: `params_schema.json`.

## Examples

| Example | Shows |
|---|---|
| `basic` | wide table, one lineage, cell-type bar, default GAM fit and six k-means modules |
| `branches` | two lineages with the first flipped (late to early), cell-type and sample bars, TF/surface tick columns, gene-set terms per module (`--gene_sets`) |
| `fitted_curves` | pre-fitted curve table, 0-1 scaling, hierarchical modules, chosen callouts |
| `long_input` | long table, loess on 60 bins, all gene names, legends at the bottom |

Example data are synthetic (`examples/make_example_data.py`, seeded).

## Run

```bash
Rscript plugins/pseudotime_gene_heatmap/plot.R \
  --input plugins/pseudotime_gene_heatmap/examples/branches/input/cells_wide.csv \
  --gene_sets plugins/pseudotime_gene_heatmap/examples/branches/input/gene_sets.csv \
  --params plugins/pseudotime_gene_heatmap/examples/branches/params.json \
  --output /tmp/pseudotime_gene_heatmap_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json`, `run.log`, `data_used.csv`
(drawn matrix, long), `pseudotime_gene_modules.csv` (gene, module, peak),
`pseudotime_gene_stats.csv` (per gene and lineage: P, adjusted P, deviance explained,
peak/trough time, direction), `pseudotime_curves.csv` (fitted curves; can be passed back as
`--fit` or as fitted input), `module_enrichment.csv` (with `--gene_sets`); `error.json` on failure.

`R/runtime/pseudotime_fit.R` holds the input handling and fitting shared with
`pseudotime_curve_plot`. Packages: ComplexHeatmap, circlize, mgcv (GAM fits only).
