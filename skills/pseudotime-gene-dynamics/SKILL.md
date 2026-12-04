---
name: pseudotime-gene-dynamics
description: Show genes that change along pseudotime in OmicsCanvas - fit each gene against pseudotime per lineage (GAM or loess) and draw a module heatmap of fitted expression with lineage panels, cell-group bars, marked genes and module terms (pseudotime_gene_heatmap), or fitted curves per gene, lineage or module with cells and confidence bands (pseudotime_curve_plot). Use after trajectory inference when the question is which genes switch on or off along a trajectory and in what order.
metadata:
  role: plot_workflow
---

# Genes along pseudotime

Two engines, one fitting core:

| Engine | Figure | Use it for |
|---|---|---|
| `pseudotime_gene_heatmap` | genes x pseudotime bins, rows split into modules, one panel per lineage | the overview: tens to hundreds of genes, the cascade of programmes, how two branches differ |
| `pseudotime_curve_plot` | fitted curves over the cells, panels by gene, lineage or module | the evidence for a few genes: shape, noise, branch differences, the order of events |

Both read the same tables and fit the same way (`R/runtime/pseudotime_fit.R`),
so a gene looks identical in both. Read each plugin's `params_schema.json` for the full contract.
They are ports of the project functions `fitPseudotimeGenes`, `pseudotimeHeatmap`,
`drawPseudotimeHeatmap` and `pseudotimeCurvePlot`; the mapping is at the end.

## When to use, and when not

Use when you already have a pseudotime per cell (Slingshot, Monocle, Palantir, diffusion
pseudotime, scVelo latent time) and want to see expression as a function of it.

Do not use when:

- **There is no ordering.** Do not invent pseudotime from a UMAP axis or cluster numbers; run
  trajectory inference first. Pseudotime is only as good as the trajectory: if the root or the
  branch assignment is wrong, every curve is wrong in a smooth, convincing way.
- **You want condition differences.** Curves show change along time within the cells given.
  Comparing treated vs control along pseudotime needs a model with a condition term (e.g.
  condiments / tradeSeq conditions) - draw one lineage per condition here only as a description.
- **Few cells.** Below ~50 cells per lineage, or fewer detected cells than `spline_df`, the fit is
  driven by a handful of cells; the plugins skip such genes and log them.
- **Discrete states.** If the populations are well separated clusters, a grouped heatmap or dot
  plot (`group_heatmap`, `dot_plot`) is more honest than a smooth curve through a gap.

### Interpretation limits and common misreadings

- **P values are a screen, not evidence.** Cells are not independent replicates and the
  pseudotime was estimated from the same expression; with thousands of cells almost every
  variable gene passes FDR (399 of 400 in project testing). Rank by deviance explained
  (`dev_expl`), and confirm with replicates (pseudobulk along bins per sample) before claiming.
- **Z-scored rows hide magnitude.** In the default heatmap a gene going 0.01 -> 0.05 looks as
  strong as one going 0 -> 3. Check the curve plot or use `scale_method = none`.
- **Flipped lineages** (`lineages_flip`) run late -> early. The middle of the figure is the
  shared start, not the end; the panel title says "(late to early)".
- **Different lineages have different pseudotime ranges.** Panels have the same number of
  columns, so a column in lineage 1 is not the same time as the same column in lineage 2.
  Do not compare timing across panels by column position; use the pseudotime bar.
- **Modules are a clustering choice.** k-means on z-scored curves; changing `n_modules` splits or
  merges them. Numbering is by mean peak position, so M1 peaks earliest.
- **Bands are pointwise** (fit +/- z * se), not simultaneous, and narrow where many cells are.
  Overlapping bands are not a test of lineage difference.
- **Curves near zero:** fits are clipped at 0 when all input is non-negative; a long flat zero
  stretch means "not detected", not "measured as zero everywhere".
- **Group bars** show the most frequent group per bin; mixed bins look pure. They are a guide to
  where cell types sit, not proportions.

## Input tables

Expression should be log-normalised (the Seurat `data` layer / `scanpy` `.X` after log1p), not
counts or scaled data. Three shapes (`input_mode`; `auto` detects):

1. **Wide per-cell** (most common): one row per cell; a pseudotime column per lineage
   (`pseudotime_columns`, NA for cells off that lineage - the Slingshot layout) or one
   `pseudotime_column` plus a `lineage_column`; metadata such as `cell_type`; one numeric column per
   gene. Only fully numeric columns become genes when `feature_columns` is empty, so a lineage
   column with NA is never mistaken for a gene; list genes in `feature_columns` if the table has
   other numeric metadata (nCount, percent.mt).
2. **Long per-cell**: one row per cell x lineage x gene: `cell, lineage, pseudotime, cell_type,
   gene, expression`. Use when the gene list is long and cells are many.
3. **Fitted curves**: `gene, lineage, pseudotime, fit[, se, p_val_adj, dev_expl]` on a grid. No
   cells, so no group bars and no points. Pass it as the main input (`input_mode = fitted`), or as
   `--fit` next to a per-cell table to draw it over the cells without refitting.

Optional for the heatmap: `--gene_sets` with `term, gene` (one row per gene and set).

### From a Seurat object (wide table; the plugin fits)

```r
library(Seurat)
genes <- VariableFeatures(seu)[1:300]            # or your candidate list
lins  <- c("Slingshot_Lineage1", "Slingshot_Lineage2")
df <- data.frame(cell = colnames(seu), cell_type = seu$cell_type,
                 seu@meta.data[, lins, drop = FALSE],
                 t(as.matrix(GetAssayData(seu, assay = "RNA", layer = "data")[genes, ])),
                 check.names = FALSE)
write.csv(df, "cells_wide.csv", row.names = FALSE)
# params: {"pseudotime_columns": ["Slingshot_Lineage1", "Slingshot_Lineage2"],
#          "annotation_columns": ["cell_type"]}
```

Keep the table manageable: 300 genes x 10,000 cells is about 30 MB of CSV and ~1 min of GAM fits
per lineage; subsample cells evenly along pseudotime for larger data.

### From fitPseudotimeGenes() results (fitted table; no refit)

```r
rows <- lapply(lins, function(l) {
  r <- seu@tools[[paste0("PseudotimeGenes_", l)]]
  data.frame(gene = rep(rownames(r$curve), each = ncol(r$curve)), lineage = l,
             bin = rep(seq_len(ncol(r$curve)), nrow(r$curve)),
             pseudotime = rep(r$grid, nrow(r$curve)),
             fit = as.vector(t(r$curve)), se = as.vector(t(r$se)),
             p_val_adj = rep(r$stats[rownames(r$curve), "p_val_adj"], each = ncol(r$curve)),
             dev_expl  = rep(r$stats[rownames(r$curve), "dev.expl"],  each = ncol(r$curve)))
})
write.csv(do.call(rbind, rows), "fitted_curves.csv", row.names = FALSE)
```

Gene sets for module terms (e.g. from msigdbr): `write.csv(data.frame(term = gs$gs_name, gene =
gs$gene_symbol), "gene_sets.csv", row.names = FALSE)`; keep only sets relevant to the tissue -
hundreds of sets make every module "enriched" in something.

Every run writes `pseudotime_curves.csv` and `pseudotime_gene_stats.csv`: fit once in the heatmap,
then pass `pseudotime_curves.csv` to the curve plot as `--fit` (or as fitted input) so the two
figures use exactly the same curves and you do not pay for fitting twice.

## Choosing the mode

| Question | Engine and settings |
|---|---|
| Which programmes change along one trajectory, in what order? | heatmap, one lineage, `annotation_columns = [cell_type]` (example `basic`) |
| How do two branches differ after a fork? | heatmap, both lineages, `lineages_flip = [first]` so they meet at the root (example `branches`) |
| Is gene X really changing, and on which branch? | curve plot, `facet_by = gene`, cells on (example `basic`) |
| In what order do known markers switch on along a lineage? | curve plot, `facet_by = lineage`, `point_show = false` (example `genes_by_lineage`) |
| What do the modules look like as curves? | curve plot, `facet_by = module`, `top_n` 20-60 (example `module_trends`) |
| Curves were fitted elsewhere (tradeSeq, project function) | either engine, `input_mode = fitted` (examples `fitted_curves`) |

## Tuning guide

| Problem | Change | Range / note |
|---|---|---|
| Too many genes, unreadable | heatmap `top_n` per lineage | 50-300; the drawn set is the union shared by all lineages |
| Genes you care about missing | `features_include` (replaces selection) | they must be fitted on every lineage |
| Housekeeping or nuisance genes on top | `features_exclude`, or lower `padj_cutoff` | ribosomal/mito genes rarely belong |
| Curves too wiggly / overfit | `spline_df` down | 3-6 (default 5); loess: `loess_span` up, 0.5-1 |
| Real transient peak flattened | `spline_df` up | 6-10, only with many cells |
| Modules split one programme in two | `n_modules` down | 4-8 typical; or `module_method = hclust` for stabler splits |
| Distinct programmes merged | `n_modules` up | check the curve plot `facet_by = module` |
| Expression magnitude matters | `scale_method = none` (raw fits) or `minmax` | z-score (default) compares shapes only |
| Colours saturated / washed out | `value_limits` | z-score: [-1.5, 1.5] to [-3, 3] |
| Heatmap columns too coarse / file large | `n_bins` | 50-100 for figures; 100 matches the project |
| Callouts crowd | `label_top_n` 1-2, or `selected_labels`; `label_size` 6-8 | |
| Want every gene name | `row_names_show = true`, `row_name_size` 5-8 | below ~60 genes; turn `label_show` off |
| Long term names | `terms_wrap_width` 25-40, `terms_top_n` 1-3, `terms_size` 6-8 | width of the term column follows the text |
| Bars hard to see | `annotation_height` 3-5 mm; `annotation_colors` per column | `{"sample": {"Day 3": "#..."}}` |
| Legends crowd the right side | `legend_position = bottom` | wide figures; `width` 10-14 for two lineages |
| Curve panels: outliers squash curves | `value_cap_quantile` 0.99 | or `point_show = false` |
| Curve panels hard to compare | `facet_scales = free_y` (shared x) or `fixed` | `free` (default) is per panel |
| Too many cells hide the curves | `point_size` 0.2-0.5, `point_alpha` 0.2-0.4 | |
| Lineage colours inconsistent with other figures | `line_colors` `{"Lineage1": "#hex"}` | cell groups: `palette`, `group_colors` |

Size: heatmap `width` 8-10 in for one lineage, 12-14 for two with terms; `height` 6-10 in for
40-200 genes. Curve plot: about 2.5 in per panel column and 2.2 in per row.

## Worked example

```bash
# plan from your own tables (auxiliary inputs as field=path)
python -m omicscanvas plan --plugin pseudotime_gene_heatmap \
  --input input=cells_wide.csv --input gene_sets=gene_sets.csv \
  --set 'pseudotime_columns=["Lineage1","Lineage2"]' --set 'lineages_flip=["Lineage1"]' \
  --set 'annotation_columns=["cell_type"]' --set n_modules=7 \
  --goal "Programmes along the macrophage and patrolling-monocyte branches" \
  --output plans/pt_heatmap.json
python -m omicscanvas validate --plan plans/pt_heatmap.json
python -m omicscanvas render --plan plans/pt_heatmap.json --output outputs/pt_heatmap

# curves of chosen genes, reusing the heatmap's fitted curves
python -m omicscanvas render --plugin pseudotime_curve_plot \
  --input input=cells_wide.csv --input fit=outputs/pt_heatmap/pseudotime_curves.csv \
  --set 'pseudotime_columns=["Lineage1","Lineage2"]' --set group_column=cell_type \
  --set 'features_include=["Ccr2","Cd74","Lyve1","Nr4a1"]' --output outputs/pt_curves

# or start from a bundled example
python -m omicscanvas render --plugin pseudotime_gene_heatmap --example branches --output outputs/branches
```

Direct engine call (same result): `Rscript plugins/pseudotime_gene_heatmap/plot.R --input
cells_wide.csv --gene_sets gene_sets.csv --params params.json --output out/`.

Check `run.log` (genes not fitted, rows dropped, gene-selection counts) and `figure.json`
(fit method, `spline_df`, cutoffs, module sizes) before using a figure.

## Example bundles

Synthetic, seeded data (`examples/make_example_data.py`): a monocyte trunk that splits into a
macrophage lineage (Lineage1, pseudotime 0-12) and a patrolling Ly6C-lo monocyte lineage
(Lineage2, 0-10), 940 cells, 56 genes in seven programmes.

`pseudotime_gene_heatmap`:
- `basic` - one lineage, cell-type bar, defaults (GAM, z-score, six k-means modules).
- `branches` - two lineages, Lineage1 flipped, cell-type and sample bars, TF and surface tick
  columns, two callouts per module, gene-set terms per module (`--gene_sets`).
- `fitted_curves` - fitted table input, 0-1 scaling, sequential colours, hclust modules,
  `selected_labels`.
- `long_input` - long table, loess on 60 bins, all gene names, legends at the bottom.

`pseudotime_curve_plot`:
- `basic` - panels by gene, lineages coloured, cells coloured by cell type, 95% bands.
- `genes_by_lineage` - panels by lineage, five genes overlaid, no cells.
- `module_trends` - 40 genes, six modules, z-scored gene lines with module means.
- `fitted_curves` - fitted table with standard errors, 99% bands, shared x axes.

## Mapping from the project functions

| Project argument | Plugin parameter |
|---|---|
| `fitPseudotimeGenes(lineages)` | `pseudotime_columns` (or `pseudotime_column` + `lineage_column`) |
| `spline.df`, `n.bins`, `padj.cutoff` | `spline_df`, `n_bins`, `padj_cutoff` |
| `features`, `n.candidates` | `feature_columns` / `features_include` (candidate choice is done upstream when exporting) |
| `pseudotimeHeatmap(n.genes, n.modules)` | `top_n`, `n_modules` (+ `module_method`, `scale_method`) |
| `flip.lineage`, `cell.groups` | `lineages_flip`, `annotation_columns` |
| `gene.marks`, `gene.labels` | `feature_marks`, `selected_labels` (+ `label_top_n`) |
| `gene.sets`, `n.terms` | `--gene_sets` table, `terms_top_n` (+ `terms_padj_cutoff`) |
| `palette`, `groups.palette` | `heatmap_colors`, `annotation_palette` / `annotation_colors` |
| `pseudotimeCurvePlot(compare = "lineages"/"features")` | `facet_by = gene` / `lineage` (new: `module`) |
| `group.by`, `pt.size`, `pt.alpha`, `show.points`, `show.ribbon` | `group_column`, `point_size`, `point_alpha`, `point_show`, `band_show` |
| `trim.expression`, `lineage.palette`, `group.palette`, `ncol`, `free.y` | `value_cap_quantile`, `line_palette`, `palette`, `facet_ncol`, `facet_scales` |

Not ported: Seurat assay/slot selection (export the layer you want), `workers` (fits run
serially; ~10 s for 56 genes x 2 lineages x 940 cells), the separate `n.bins.bar` for group bars
(bars use the heatmap bins), `seed` (the runtime seeds k-means from `params.seed`).
