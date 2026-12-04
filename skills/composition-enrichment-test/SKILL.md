---
name: composition-enrichment-test
description: Test and draw which clusters or cell types are enriched or depleted in each condition, tissue or sample (cell-composition enrichment) with the composition_test_dotplot engine - per-cell Fisher test or sample-level replicate tests, log2 odds ratio or Ro/e as colour, significance as dot size or stars, marginal cell totals. Covers when a per-cell test is valid, how to build the input table, and how to tune the figure.
metadata:
  role: plot_workflow
---

# Cell-composition enrichment dot matrix

Engine: `plugins/composition_test_dotplot` (read its `params_schema.json` for every control and
`README.md` for the input contract). It ports the project functions `composition.test()`,
`propTest()`, `fisher4table()` and `dotplot.local()` and adds a replicate-aware mode.

The figure answers one question per cell of a rows x columns table: *is this row (cluster) more or
less frequent in this column (condition) than in the rest of the data?* Colour = effect,
dot size (or stars) = evidence, bars = how many cells each row and column has.

## 1. Choose the test before the figure

| Situation | Use | Why |
|---|---|---|
| Several biological samples per condition (mice, patients, wells) | `stat_method: sample_logit_t` (or `sample_t`, `sample_wilcox`) with `sample_column` | the unit of replication is the sample; cells from one animal are not independent |
| One sample per condition, or pooled cells only | `stat_method: fisher` - and say in the legend that p values are descriptive | nothing else is possible; the p value only describes this pool |
| Clusters x samples (each column is one sample) | `fisher` with `effect_metric: roe` as an exploratory map | shows sample-specific clusters (batch, outlier, doublet clusters) |
| A count table from elsewhere (tissues, sorted fractions, clone x tissue) | `input_mode: matrix`, `fisher` | counts only; no replicate structure |
| You want to *show* composition, not test it | `stat_plot` (stacked bars) or `alluvial_plot` | this engine is a test figure; the % text option is secondary |

### Pseudo-replication: why per-cell Fisher overstates significance

Fisher's test treats every cell as an independent draw. In single-cell data cells are nested in
samples, and samples differ in composition far more than binomial sampling predicts (dissociation,
sorting, individual biology). With thousands of cells, any sample-to-sample difference becomes
"p < 1e-10". The bundled data show it: plasmacytoid DCs are expanded in **one** of three
Treated_B samples (TB_2: 10.5 % vs 4.2 % and 4.3 % in TB_1/TB_3). Per-cell Fisher gives
adj. p = 2e-10 (`examples/basic`); the sample-level logit test gives adj. p = 0.31
(`examples/sample_replicates`), while the real, consistent shifts (neutrophils up in Treated_A,
B cells down in Treated_B) stay significant (adj. p = 0.009 each). Rule: if replicates exist,
report the sample-level test; use Fisher dots as a description of effect size and cell numbers.

The sample tests compare samples of one condition with the samples of all other conditions
(one-vs-rest, like the Fisher test). With 3 vs 6 samples power is low; a Wilcoxon test cannot go
below p = 0.024 there and 0.1 with 3 vs 3. `sample_logit_t` is a propeller-like transform (logit of
(k + 0.5)/(n + 1)) with a Welch t-test, without empirical-Bayes variance moderation; for formal
analysis with covariates or paired designs use a dedicated package (propeller/speckle, a
binomial/beta-binomial GLMM, scCODA) and draw its results here only if you can feed them back as a
table (not supported directly - the engine always computes its own test).

### Other assumptions and common misreadings

- **Compositional dependence.** Proportions sum to 1: if one cluster expands strongly, every other
  cluster is "depleted" in that condition even when its absolute number is unchanged. Read a
  column of blue dots next to one large red dot as a likely consequence of the red one. Absolute
  counts (spike-ins, cell counting) are needed to say a population truly shrank.
- **Unequal cell numbers.** Big clusters get tiny p values for small effects; rare clusters can
  have large odds ratios that are not significant. Look at colour and size together, and at the
  row bar. Use `min_row_sum` (e.g. 20-50 cells) to drop clusters too small to test, and say so.
- **One-vs-rest.** Each column is compared with *all other columns pooled*. With three conditions,
  "Control enriched" may only mean "lower in both treatments". For a specific pair, restrict with
  `columns_include: [Control, Treated_A]`. Filtering changes the reference (the "rest").
- **Multiple testing.** Every row x column cell is one test; `p_adjust: BH` corrects over all of
  them. Dots are sized by the adjusted p by default (`p_source: padj`); switch to `pvalue` only for
  exploration and say so (the legend title changes accordingly).
- **Ro/e vs odds ratio.** Ro/e (observed/expected) is bounded by 1/proportion and is intuitive
  ("2x more than expected"); the odds ratio is symmetric on the log scale and is the Fisher test
  statistic. For sample tests the odds ratio is computed from mean sample proportions.
- **Zero counts.** A zero gives an infinite Fisher odds ratio; the engine uses the Haldane (+0.5)
  odds ratio for colour and logs how many cells were affected.

## 2. Build the input table

Per-cell table (`input_mode: cells`) straight from Seurat metadata:

```r
md <- seu@meta.data
out <- data.frame(cell_id = rownames(md),
                  cell_type = md$celltype,          # rows
                  condition = md$condition,         # columns
                  sample = md$orig.ident)           # replicate, for sample tests
write.csv(out, "cells_by_condition.csv", row.names = FALSE)
```

The project helper gives the same input: `composition.test(obj, var.row = "orig.ident",
var.col = "HarmonyUMAP2D_SNN_res.0.1")` tests the table of `var.row` x `var.col`; here that is
`row_column` / `column_column` (note the project figure puts `var.col` levels on the rows after its
`dcast`; use `transpose: true` to get the same orientation). Each sample must belong to one
condition; the engine stops with an error otherwise.

Count matrix (`input_mode: matrix`):

```r
tab <- as.data.frame.matrix(table(md$seurat_clusters, md$tissue))
write.csv(cbind(cluster = rownames(tab), tab), "cluster_tissue_counts.csv", row.names = FALSE)
```

Do not feed percentages to matrix mode - the test needs counts (non-integers are rounded and logged).

## 3. Tuning guide

| Problem | Change | Range / note |
|---|---|---|
| Colours saturate, everything looks dark | `effect_limits: [-2, 2]` (log2) or `[0, 3]` (Ro/e) | auto = 98th percentile of abs(effect), >= 1; values beyond take the end colour |
| One huge p value squashes all dots | lower `p_cap` | 5-20 for typical scRNA; legend notes the cap |
| Non-significant dots disappear | raise `dot_min_fraction` | 0.15-0.35 |
| Want a clean significant / not split | `size_by: none`, `stars_show: true`, `nonsig_alpha: 0.3` | `significance_cutoff` sets what is faded |
| Need numbers in the cells | `cell_text: percent_column` (share of the condition), `count`, `percent_row`, `effect` | shrink `cell_text_size` 5-7 for > 6 columns |
| Many clusters (> 25 rows) | raise `height`, drop `column_totals_show`, `row_name_size: 7`, or `min_row_sum` | cells are fitted to the canvas, never clipped |
| Long names | `x_axis_text_angle: 90` for columns; widen `width` for rows | labels are measured on the output device |
| Biological order | `row_order`, `column_order` (rest follows in natural order C2 < C10) | ignored when clustering |
| Group similar patterns | `cluster_rows` / `cluster_columns`, `cluster_method` | clusters the effect matrix (euclidean) |
| Wide figure for slides | `transpose: true`, `legend_position: bottom` | |
| Different palette | `heatmap_colors: ["#2166AC", "#F7F7F7", "#B2182B"]` | 3 colours = low / centre / high; centre is 0, or 1 for Ro/e |
| Margins distract | `row_totals_show: false`, `column_totals_show: false`; `bar_size` for their thickness | |

The default 5.5 x 5.5 in canvas suits roughly up to 15 rows x 6 columns; enlarge it for bigger tables. Fixed `cell_size` (mm) gives identical cell sizes
across figures; it is reduced (and logged) when it does not fit.

## 4. Worked example (CLI)

```bash
python -m omicscanvas describe composition_test_dotplot
python -m omicscanvas plan --plugin composition_test_dotplot \
  --input input=cells_by_condition.csv \
  --set input_mode=cells --set row_column=cell_type --set column_column=condition \
  --set sample_column=sample --set stat_method=sample_logit_t --set p_adjust=BH \
  --set stars_show=true \
  --set 'title=Sample-level test (3 replicates per condition)' \
  --output plans/composition.json
python -m omicscanvas validate --plan plans/composition.json
python -m omicscanvas render --plan plans/composition.json --output outputs/composition
```

Synthetic demo: `python -m omicscanvas plan --plugin composition_test_dotplot --example
sample_replicates --output plans/demo.json`. Direct engine call:
`Rscript plugins/composition_test_dotplot/plot.R --input cells.csv --params params.json --output out/`.

Check `run.log` (rows removed by `min_row_sum`, Haldane corrections, samples per condition),
`figure.json` (`statistics`: method, correction, number significant) and `data_used.csv` (every
count, p and effect drawn). For sample tests, `sample_proportions.csv` holds the per-sample values
- plot them (e.g. `stat_plot` or a box plot) for the clusters you report.

## 5. Example bundles

| Bundle | Demonstrates |
|---|---|
| `basic` | per-cell Fisher, log2 odds ratio, -log10 BH p as size, marginal totals; note the plasmacytoid DC call driven by one sample |
| `stars_percent` | equal dots + % of each condition + stars, non-significant cells faded, rows clustered |
| `sample_replicates` | same cells, `sample_logit_t`: only consistent shifts remain (neutrophils, B cells) |
| `count_matrix` | clusters x tissues counts, Ro/e colour, counts in cells, rows and columns clustered, `min_row_sum: 50` |

Inputs are regenerated deterministically by `plugins/composition_test_dotplot/examples/make_example_data.py`.
