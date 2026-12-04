---
name: metacell-and-coexpression-modules
description: Draw metacell overviews (centroids on the cell embedding, purity), metacell QC distributions (size, purity, compactness, separation with thresholds), module-trait correlation heatmaps and hub-gene co-expression networks in OmicsCanvas with metacell_dim_plot, metacell_qc_plot, module_trait_heatmap and module_network_plot. Use when single-cell data were aggregated into metacells or analysed with WGCNA-style co-expression modules, and for deciding whether metacells, a given purity or a module-trait association can be trusted.
metadata:
  role: plot_workflow
---

# Metacells and co-expression modules

Four engines, one per visual grammar. All take tables (CSV/TSV), never analysis objects.

| Question | Engine | Mode to start with |
|---|---|---|
| Where do the metacells sit, how big are they, which are mixed? | `metacell_dim_plot` | `basic` (fill by majority group) |
| Are metacells well formed in every sample? Which fail QC? | `metacell_qc_plot` | `basic` (box per sample, purity 0.8) |
| Which modules follow which condition, cell type or covariate? | `module_trait_heatmap` | `basic` (Pearson r, BH stars) |
| Which genes drive a module and how tightly are they linked? | `module_network_plot` | `basic` (top 10 hubs by kME) |

Read each engine's `README.md` and `params_schema.json` for every parameter; this skill explains
choices and interpretation.

## 1. Before plotting: are metacells the right tool?

Metacells (groups of ~10–50 transcriptionally similar cells from one sample, summed counts) help when
single cells are too sparse for the analysis: gene-gene correlation, co-expression networks
(WGCNA-style modules), regulatory inference, and visualising large atlases. They are a poor choice when:

- **the population is rare.** A group with fewer than about 2 × gamma cells per sample becomes one
  or zero metacells; its signal is lost or merged with neighbours. Check group sizes per sample first.
- **the question is differential expression between conditions with few animals.** Metacells from one
  sample are pseudo-replicates. Tests that treat metacells as independent give far too many hits (in a
  2 vs 2 animal design, metacell DE found thousands of FDR < 0.05 genes where pseudobulk by animal
  found none). Use pseudobulk by sample/animal for condition DE; use metacells for structure.
- **continuous states are the point** (fine trajectories): metacells average along the trajectory;
  keep gamma small or work on cells.
- **samples should not be mixed**: build metacells within each sample (the usual setup). A metacell
  must never contain cells of two samples, or every per-sample statistic becomes meaningless.

Gamma (cells per metacell): 10–20 for 3' scRNA of immune cells is a common start; larger gamma gives
fewer, smoother metacells and lower purity at cell-type borders. `metacell_qc_plot` is how you check
the choice, per sample.

## 2. Producing the tables

From the project's `runMetacell()` / `metacellNetwork()` outputs (Seurat objects; `method` is
`SuperCell` or `SEACells`, `basis` the cell embedding used for centroids):

```r
res <- runMetacell(seu, method = "SuperCell", reduction = "Harmony", basis = "HarmonyUMAP2D",
                   group.by = "cell_type", carry = c("Condition", "Animal"), gamma = 15)
cells <- res$seu; mc <- res$metacell; m <- "SuperCell"

# metacell_dim_plot --input: one row per cell
emb <- Seurat::Embeddings(cells, "HarmonyUMAP2D")[, 1:2]
write.csv(data.frame(cell = colnames(cells), UMAP_1 = emb[, 1], UMAP_2 = emb[, 2],
                     cell_type = cells$cell_type, sample = cells$orig.ident,
                     metacell = cells[[paste0(m, "_id")]][, 1]),
          "cells.csv", row.names = FALSE)

# metacell_dim_plot --metacells and metacell_qc_plot --input: one row per metacell
cen <- Seurat::Embeddings(mc, paste0(m, "HarmonyUMAP2D"))[, 1:2]
meta <- mc@meta.data
write.csv(data.frame(metacell = rownames(meta), UMAP_1 = cen[, 1], UMAP_2 = cen[, 2],
                     size = meta[[paste0(m, "_size")]], purity = meta[[paste0(m, "_purity")]],
                     cell_type = meta[[paste0(m, "_group")]], sample = meta$orig.ident,
                     condition = meta$Condition),
          "metacells.csv", row.names = FALSE)
```

Compactness and separation are not stored by `runMetacell()`. Either give `metacell_qc_plot` the
cell table (`input_mode = cells`, `feature_columns` = PCA/Harmony columns) and let it compute them, or
compute them yourself. Definitions used by the engine: compactness = mean distance of member cells to
the centroid (lower = tighter); separation = distance from the centroid to the nearest other
centroid of the same sample (higher = more distinct). Measure them in the space the metacells were
built in (PCA/Harmony dims), not in UMAP, whose distances are distorted; UMAP is fine for a quick look.

Modules (after `mc <- metacellNetwork(mc, n.features = 1500, min.module.size = 15)`):

```r
net <- mc@misc$WGCNA
# module_trait_heatmap --input: one row per metacell, eigengenes + traits
me <- grep("^WGCNA_ME", colnames(mc@meta.data), value = TRUE)
write.csv(cbind(mc@meta.data[, me], condition = mc$Condition, cell_type = mc$SuperCell_group,
                size = mc$SuperCell_size), "metacell_eigengenes.csv", row.names = FALSE)
# module_network_plot --input / --nodes
write.csv(setNames(net$edges, c("gene1", "gene2", "weight", "module")), "edges.csv", row.names = FALSE)
write.csv(net$modules, "nodes.csv", row.names = FALSE)   # gene, module, kME
```

`metacellNetwork()` stores edges only among its `n.hubs` top-kME genes per module (default 10), so
`top_n` above `n.hubs` shows no more genes; re-run with a larger `n.hubs` for bigger networks. For
another tool (hdWGCNA, WGCNA on pseudobulk), export the same columns: eigengenes per sample/metacell,
the module of each gene with kME, and an adjacency or TOM edge list.

Choosing network parameters upstream (they decide what the plots can show):

- **Soft-threshold power**: the lowest power with scale-free fit R² ≥ 0.8 (signed networks) while
  mean connectivity has not collapsed to a few genes. If no power reaches 0.8, the data are dominated
  by one strong axis (often cell type or a batch): build modules within one cell type, or regress it out.
  Typical signed-network powers: 6–12; above ~16 suggests a problem.
- **Number of metacells**: co-expression needs many observations; fewer than ~30–50 metacells gives
  unstable modules. Metacells from one cell type and several samples are the usual unit.
- **Minimum module size**: 15–30 genes on 1,000–3,000 variable genes. Smaller gives many tiny,
  unreproducible modules; larger merges programs. `merge.cut` 0.2–0.3 merges modules whose eigengenes
  correlate above 0.7–0.8.
- **Grey** holds unassigned genes; it is not a module and is hidden by default (`grey_drop`).
- **Ambient and technical modules**: check hub genes for immunoglobulin, haemoglobin, mitochondrial,
  ribosomal or stress genes and for modules that correlate with metacell size or UMI count. In the
  project data an immunoglobulin "module" in myeloid cells was ambient RNA.

## 3. Metacell overview: `metacell_dim_plot`

Use it to show that metacells tile the embedding, to locate mixed metacells and to present the
metacell layer of an analysis. It is not a quality metric on its own.

- Fill: `metacell_color_by = group` for presentation, `purity` for QC (mixed metacells at cell-type
  borders appear dark), `none` for the classic hollow overview.
- `links_show = true` draws every cell-to-centroid line. It is the most direct way to see that a
  metacell gathers cells from two separate islands (long crossing lines), which purity alone can miss
  when both islands carry the same label. Use with up to a few thousand cells; beyond that, subset with
  `groups_include` or lower `link_alpha` to 0.1–0.2.
- `purity_threshold` (default 0.8) outlines metacells below it and counts them in the subtitle.
- Centroids are means of member cells in the 2-D embedding; for non-convex groups a centroid can lie
  between islands. That is expected and not an error in the metacell.

Misreadings to avoid: centroid size is cell count, not expression; a well-tiled UMAP does not mean
the metacells are compact in PCA space; a pure metacell can still mix states within one label.

## 4. Metacell QC: `metacell_qc_plot`

Panels: cells per metacell, purity, compactness, separation (any subset with `metrics_show`, extra
metrics via `value_columns`). Default x = sample, so per-sample failures stand out.

Reading the panels:

- **Size** should be similar across samples for a given gamma. A sample with much larger metacells
  (as `Mutant_2` in the examples) had fewer cells or a different gamma; its metacells average more and
  will look less variable — a confounder for any per-sample comparison. `size_threshold` 5–10 flags tiny
  metacells, which are noisy in correlation analyses.
- **Purity** median ≥ 0.9 is good; 0.8 is the usual floor (`purity_threshold`). A sample with many
  metacells below 0.8 needs a smaller gamma or per-cell-type metacells. Purity depends on the label
  resolution: coarse labels inflate it, fine sub-clusters deflate it.
- **Compactness/separation** have embedding units: compare samples within one run, never absolute
  values across datasets. High compactness with low separation means metacells overlap (gamma too
  large or a poor space); `compactness_threshold` is usually set from the distribution (e.g. the 95th
  percentile of control samples).
- The red percentages are the share of metacells failing each threshold per group; `qc_summary.csv`
  holds the numbers.

Tuning: many groups or long labels → `x_axis_text_angle` 45–90 and larger `height`; split by
condition with `split_column` and `color_by = split`; `plot_type = violin` for > 30 metacells per box,
`histogram` for the overall distribution; `facet_ncol` 2 for a square figure; width ≈ 2.2 in per panel.

## 5. Module-trait heatmap: `module_trait_heatmap`

Rows are modules, columns are traits, cells are eigengene-trait correlations (diverging blue–white–red,
limits −1..1, centred at 0) with r and p or stars.

Trait encoding (samples mode): numeric traits as they are; a two-level category becomes one 0/1
indicator named `Mutant vs Control` (reference = first level of `group_order`, else alphabetical);
a multi-level category becomes one indicator per level (that level against all other rows). Prefer
traits that answer the question (condition, cell type, a score) and add technical covariates (size,
log UMI, percent mitochondrial) as controls: a module that correlates with size or UMI is technical.

How to read it without overclaiming:

- **P values assume independent rows.** Metacells of one sample are not independent, so p values over
  metacells are optimistic — the more metacells per sample, the worse. For a condition effect, the
  evidence is the number of samples, not metacells: confirm with `moduleDE(..., block = "Animal")`,
  with eigengenes averaged per sample, or with pseudobulk. Report metacell p as descriptive.
- **Correlation with a condition indicator mixes composition and expression.** If Mutant samples have
  more classical monocytes, a monocyte module correlates with Mutant without any change within cells.
  Build modules within one cell type, or include cell type as a trait and read both columns.
- **Effect size first.** |r| < 0.3 with a tiny p over hundreds of metacells is a weak association.
  Use `nonsig_text_hide` and stars, but describe r.
- **Eigengene sign is arbitrary in unsigned networks**; with signed networks, positive r means the
  module's genes are higher with the trait.
- Correction: `p_adjust_method = BH` over all cells (default); `bonferroni` for few, confirmatory
  cells; `p_value_type = raw` only when you say so in the legend (the caption records the choice).
- Spearman (`correlation_method`) for skewed traits or outlying metacells; Kendall for very few rows.
- `statistic = group_mean_z` reproduces the mean-eigengene-by-group heatmap (Z-score across groups,
  no test): good for showing which cell type expresses a module, not for association claims.

Tuning: many traits → `x_axis_text_angle` 45–90, `x_axis_text_size` 8–9, wider canvas (0.6–0.8 in per
column); `cell_text = r_p` needs ≥ 0.75 in per column, otherwise use `r_stars` or `stars`;
`cluster_rows` groups modules with similar trait profiles (needs no missing cells); fix the order with
`cluster_rows = false` + `row_order` to match another figure; `square_cells = true` + `cell_size` 8–12 mm
for fixed-size cells; module names that are colours draw their own colour strip, others get a palette.
Long input mode (`module, trait, r, p, p_val_adj`) for results computed elsewhere, e.g. per-sample
mixed models.

## 6. Hub-gene network: `module_network_plot`

Shows the top hub genes per module and their strongest edges. Use it to name a module (its hubs),
show that it is one coherent program, or show links between modules.

- **Hubs**: `top_n` genes per module by `hub_rank_by = kme` (module membership; preferred, robust) or
  `connectivity` (intramodular connectivity; depends on module size). 5–15 per module is readable.
- **Edges**: weights are adjacency (|r|^power) or TOM, between 0 and 1. `top_edges` (100–300) and
  `edge_weight_min` keep the picture readable; edges are kept within modules unless
  `cross_module_edges = true`. Absence of an edge in the plot means "below the cut-off", not "no
  co-expression".
- **Layout**: `fr` (default, weighted force-directed) clusters tightly linked genes; `kk` and `stress`
  give more even spacing for dense modules; `circle` for a fixed ring. `module_layout = separate` gives
  one panel per module and suits a figure with ≥ 4 modules. Layouts are deterministic (start from a
  circle); positions carry no meaning beyond proximity of linked genes.
- **Size**: `node_size_by = kme` (default); `degree` only reflects the edges drawn after filtering.
- **Labels**: gene names italic (`label_italic`); `label_top_n` 3–5 per module and `selected_labels`
  for genes you discuss; `label_size` 2.4–3 for 50–100 nodes; `label_repel` keeps labels off nodes, and
  very crowded labels are dropped rather than overlapped — reduce `top_n` if names you need disappear.
- Module colours: `palette = module_names` uses colour-named modules as colours; numeric module labels
  get the `Dynamic` palette; override any module with `group_colors`.

Interpretation limits: edges are correlation among metacells, not regulation; hubs of a module that
tracks cell-type composition are cell-type markers, not regulators; adjacency values depend on the
power, so compare edge weights only within one network.

## 7. Worked example

```bash
python -m omicscanvas plan --plugin metacell_qc_plot \
  --input input=metacells.csv \
  --set group_column=sample --set purity_threshold=0.85 --set size_threshold=8 \
  --goal "metacell QC per sample" --output plans/metacell_qc.json
python -m omicscanvas validate --plan plans/metacell_qc.json
python -m omicscanvas render --plan plans/metacell_qc.json --output outputs/metacell_qc

python -m omicscanvas plan --plugin metacell_dim_plot \
  --input input=cells.csv --input metacells=metacells.csv \
  --set metacell_color_by=purity --set links_show=true --output plans/metacell_dim.json
python -m omicscanvas render --plan plans/metacell_dim.json --output outputs/metacell_dim

python -m omicscanvas plan --plugin module_trait_heatmap \
  --input input=metacell_eigengenes.csv \
  --set module_prefix=WGCNA_ME --set 'trait_columns=["condition","cell_type","size"]' \
  --set cell_text=r_p --output plans/module_trait.json
python -m omicscanvas render --plan plans/module_trait.json --output outputs/module_trait

python -m omicscanvas plan --plugin module_network_plot \
  --input input=edges.csv --input nodes=nodes.csv \
  --set module_layout=separate --set top_n=8 --set label_top_n=5 --output plans/module_network.json
python -m omicscanvas render --plan plans/module_network.json --output outputs/module_network
```

Direct runs: `Rscript plugins/<engine>/plot.R --input … [--metacells …|--nodes …] --params p.json --output dir`.
Each run writes the drawn data (`data_used.csv`, plus `metacells_used.csv`, `qc_summary.csv` or
`nodes_used.csv`) and `figure.json` with the methods and thresholds used — cite them in legends.

## 8. Example bundles (synthetic, seeded; `examples/make_example_data.py` in each engine)

| Engine | Example | Demonstrates |
|---|---|---|
| metacell_dim_plot | `basic` | majority-group fill, purity outlines, summary subtitle |
| | `purity_links` | purity scale, cell-to-metacell lines, grey cells |
| | `precomputed_centroids` | `--metacells` table, hollow circles |
| | `custom_style` | subset of groups, coloured links, bottom legend |
| metacell_qc_plot | `basic` | four metrics per sample, purity threshold with % failing (one sample built with larger gamma) |
| | `by_cell_type_violin` | violins by cell type split by condition, two thresholds |
| | `histogram_thresholds` | stacked histograms of size and purity |
| | `from_cells` | metrics computed from a cell table |
| module_trait_heatmap | `basic` | r with BH stars, clustered modules, a technical (size) module |
| | `r_and_p_values` | Spearman r with p, fixed module order, clustered traits |
| | `group_mean_z` | mean eigengene per cell type (no test) |
| | `precomputed_long` | long table, text only where significant |
| module_network_plot | `basic` | top 10 hubs per module by kME |
| | `separate_modules` | one panel per module, module-coloured edges |
| | `connectivity_kk` | ranking by connectivity, kk layout, cross-module edges |
| | `edges_only` | no node table, stress layout |
