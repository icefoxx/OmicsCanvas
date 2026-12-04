---
name: cell-communication-figures
description: Draw cell-cell communication figures in OmicsCanvas from ligand-receptor tables - circle, differential and chord networks (cell_communication_network), sender x receiver heatmaps and ligand-receptor bubbles (cell_communication_heatmap), and signaling-role heatmaps and scatters (signaling_role_plot) - for one condition or a comparison between conditions, without needing the inference package.
metadata:
  role: plot_workflow
---

# Cell-cell communication figures

Three engines draw the standard figures of a ligand-receptor (L-R) communication analysis from
**tables**. They do not infer communication; they summarise a table that an inference tool already
produced (one row per sender group, receiver group and L-R pair with a communication probability
and a permutation p-value). The inference package does not need to be installed.

| Question | Engine | Mode |
|---|---|---|
| Who talks to whom, how much, overall or in one pathway? | `cell_communication_network` | `plot_type: circle` (per condition; `split_pathways` for pathway panels) |
| Which sender-receiver links gain or lose signal in condition B? | `cell_communication_network` | `plot_type: differential` |
| Same, as exact numbers per pair, with totals per group | `cell_communication_heatmap` | `matrix` / `differential` |
| Which L-R pairs carry the signal between chosen groups (and do they change)? | `cell_communication_heatmap` | `bubble` |
| Which groups are the main senders/receivers of each pathway? | `signaling_role_plot` | `plot_type: heatmap`, `pattern: outgoing/incoming/overall` |
| Which groups are dominant senders or receivers overall, and how do they shift? | `signaling_role_plot` | `plot_type: scatter` (`comparison_layout: panels/arrows`) |
| Flow volume between few groups, presentation style | `cell_communication_network` | `plot_type: chord` |

Why not the generic engines: `interactive_network_plot` and `interactive_arc_network_plot` draw a
given edge list but do not aggregate L-R rows into counts/strengths, apply p-value and cell-number
filters, keep one scale across conditions, draw self-loops on a circle or compute B minus A;
`circular_heatmap`/`balloon_plot` have no sender/receiver margins or diverging difference;
`interactive_sankey_plot` loses direction-in-both-ways and autocrine signal. Use the generic
engines only for networks that are not cell-group communication.

## What the numbers mean

- **count** (`measure: count`): number of L-R pairs with p <= `pvalue_threshold` from sender to
  receiver. Every pair weighs the same, whether weak or strong; counts depend on the size of the
  L-R database used and on how many genes were detected.
- **strength** (`measure: strength`): sum of the communication probabilities of those pairs.
  Probabilities are model scores (from expression of ligand, receptor and co-factors), not rates
  of binding or measured signalling; compare them within one analysis run, never across runs with
  different databases, settings or normalisation.
- **pathway strength** is the sum over the L-R pairs of that pathway; a pathway-level export
  (one row per pathway per sender-receiver) gives the same strengths, but counting its rows
  counts pathways, not L-R pairs - use the L-R table for `count`.
- **role** (signaling_role_plot): outgoing strength of a group for a pathway = sum of its
  significant interactions as sender (weighted out-degree), incoming = as receiver; overall = both.
  The heatmap divides each pathway row by its maximum (`row_scale: true`, "relative strength"),
  so colours compare groups *within* a pathway, not pathways with each other - the bars on the
  right give the raw pathway totals.
- Scatter point size = number of significant interactions the group takes part in (as sender or
  receiver, autocrine once). With a role table input there are no interaction counts, so size =
  total strength.

## Interpretation limits (say these in figure legends)

- Communication is **predicted from expression**. A link means "ligand and receptor are
  co-expressed above background in these groups", not that the groups touch, are in the same
  tissue niche, or signal. Spatial or functional data are needed for that.
- The p-value is a permutation test of group labels for **one sample pool**; it says nothing
  about reproducibility across animals or patients. With replicates, run the inference per sample
  and test differences across samples; the `differential` mode shows a descriptive difference,
  not a tested one. Do not write "significantly increased" from it.
- Communication probabilities with population-size weighting depend on group abundance: a group
  that doubles in cell number gains strength without any change per cell. Check the group sizes
  (`--group_sizes`) before attributing a change to signalling.
- Many links appear for abundant, transcriptionally rich groups (fibroblasts, macrophages) partly
  because more genes are detected; low-UMI groups (neutrophils, T cells) look quiet. Do not read
  "no edge" as "no signalling".
- Changes in **count** and **strength** can disagree (many weak new pairs vs one strong lost pair);
  show both, or say which one you use and why.
- Do not overinterpret single L-R pairs from the bubble plot; prefer pathways supported by
  several pairs and by expression of the ligand and receptor themselves (violin or dot plot).

## Data requirements and filters

- **Groups**: biologically meaningful cell types, not dozens of clusters. Use a reviewed
  annotation: re-annotating one population can change the result substantially.
- **Minimum cells per group** (`min_cells`, default 10, needs `--group_sizes`): a group with fewer
  cells in any shown condition is removed from every condition, so compared networks contain the
  same nodes (as `align.idents = "intersect"` upstream). 10 is a floor; 30-50 is safer for
  comparisons. The inference step usually applies its own minimum; use the same value here.
- **P-value threshold** (`pvalue_threshold`, default 0.05, raw permutation p). Rows above it are
  dropped and counted in `run.log`/`figure.json`. Exports are often already filtered at 0.05;
  export with a looser threshold (e.g. 1) if you want to vary it in the plugin. Permutation
  p-values are often exactly 0; bubble sizes therefore use classes, not -log10(p).
- **Different cell numbers between conditions**: (1) downsample to the same cells per group
  before inference (best; upstream `max.cells.per.group`), (2) keep `shared_scale: true` so widths
  and colours are comparable, (3) `normalize: total` divides each condition (or pathway panel) by
  its total, so the figure shows *shares* of communication and a global shift in total signal
  does not dominate the difference. State which one you used; `normalize: total` hides real
  global gain or loss, so also report the totals (`figure.json`, or the matrix bars).
- **Condition order**: `condition_order` selects and orders conditions; the **first is the
  reference** (differential = second minus first; arrows go from first to second).

## Input tables and how to make them

Interaction table columns (auto-detected; or map `source_column`, `target_column`,
`value_column`, `pvalue_column`, `pathway_column`, `interaction_column`, `ligand_column`,
`receptor_column`, `condition_column`):

```text
source,target,ligand,receptor,interaction_name_2,pathway_name,prob,pval,condition
Fibroblast,T cell,Cxcl12,Cxcr4,Cxcl12 - Cxcr4,CXCL,0.0138,0,Control
```

Group sizes: `group,n_cells[,condition]` (also accepts `Identity`, `n`, `Condition`).
Role table (signaling_role_plot, optional): `group,pathway,outgoing,incoming[,condition]`.

From CellChat objects (R, where CellChat is installed):

```r
library(CellChat)
obj <- readRDS("cellchat_out/cellchat_object_list.rds")       # named list, one object per condition
lr <- do.call(rbind, lapply(names(obj), function(nm) {
  d <- subsetCommunication(obj[[nm]], thresh = 1)               # all rows; filter in the plugin
  d$condition <- nm
  d
}))
write.csv(lr, "interactions.csv", row.names = FALSE)
sizes <- do.call(rbind, lapply(names(obj), function(nm) {
  n <- table(obj[[nm]]@idents)
  data.frame(group = names(n), n_cells = as.vector(n), condition = nm)
}))
write.csv(sizes, "group_sizes.csv", row.names = FALSE)
roles <- do.call(rbind, lapply(names(obj), function(nm) {        # optional role table
  ce <- obj[[nm]]@netP$centr
  do.call(rbind, lapply(names(ce), function(pw) data.frame(
    group = names(ce[[pw]]$outdeg), pathway = pw, outgoing = ce[[pw]]$outdeg,
    incoming = ce[[pw]]$indeg, condition = nm)))
}))
write.csv(roles, "signaling_roles.csv", row.names = FALSE)
```

From the project wrapper `runCellChatPipeline()` (no R object needed): row-bind the per-condition
`<prefix>_<condition>_LRpairs.tsv` files (they already carry a `dataset` column, detected as the
condition) and pass `<prefix>_cell_counts.tsv` (`Identity`, `n_cells`, `Condition`) as
`--group_sizes`. Note these exports are filtered at p <= 0.05. The other tools (CellPhoneDB,
LIANA, NicheNet) export different shapes: reshape to one row per sender, receiver and pair, with
a score in `value_column` (higher = stronger) and a p-value if available.

## Mapping from the project plotting functions

| Project call (plotCellChat / plotCellChatCompare) | Engine and parameters |
|---|---|
| `netVisual_circle(net$count / net$weight, vertex.weight = groupSize)` | network `circle`, `measure: count/strength`, `--group_sizes` |
| per-condition circles with `getMaxWeight` | network `circle` with a condition column, `shared_scale: true` |
| `netVisual_diffInteraction(measure = count/weight)` | network `differential` |
| `netVisual_aggregate(signaling = sig, layout = "circle")` | network `split_pathways: true`, `pathways_include: [sig]` |
| `netVisual_heatmap(...)`, `comparison = c(1, 2)` | heatmap `matrix` / `differential` |
| `netVisual_bubble(sources.use, targets.use, comparison)` | heatmap `bubble`, `sources_include`, `targets_include`, conditions |
| `netAnalysis_signalingRole_heatmap(pattern = outgoing/incoming)` (per condition, pathway union) | role `heatmap`, `pattern` |
| `netAnalysis_signalingRole_scatter` with shared `weight.MinMax` | role `scatter`, `comparison_layout: panels` |

Not reproduced (need the analysis object or extra statistics): `compareInteractions` totals bar
(read totals from `figure.json`), `rankNet` information-flow test, pathway embedding /
similarity, `netMappingDEG` up/down L-R selection (filter the table yourself, then use `bubble`),
`netAnalysis_signalingChanges_scatter`. Hierarchy plots and gene-expression violins belong to
other engines.

## Tuning guide

| Problem | Change | Range / note |
|---|---|---|
| Hairball network (many groups) | `edge_top_fraction` 0.2-0.5; `groups_include`; or switch to the heatmap | > 12 groups: prefer heatmap |
| Edges too thick/thin | `edge_width_max` 2-5, `edge_width_min` 0.2-0.6 | widths are linear in value |
| Conditions not comparable | keep `shared_scale: true` | false only for single-panel shape |
| Self-loops clutter | `self_loop_show: false` | autocrine values remain in `data_used.csv` |
| Arrow heads dominate | `arrow_size` 1-2, `edge_curvature` 0.1-0.3 | curvature separates A->B from B->A |
| Nodes too large/small | `node_size_max` 0.08-0.14, `node_size_min` 0.02-0.06 | area follows cells |
| Long group names | `label_wrap_width` 8-14, `label_size` 2.8-3.5 | the canvas grows labels room automatically |
| Many pathways in panels | `pathways_include` (explicit order) or `top_n` 2-6 | height ~ 3 in per pathway row |
| Heatmap rows/cols in a bad order | `group_order`; `cluster_rows`/`cluster_columns` | clustering uses the summed matrix so panels align |
| Bubble plot too tall/wide | `top_n` 10-40, `sources_include`, `targets_include`, `split_pathways` | > 30 sender->receiver columns is unreadable |
| Bubble colours | `heatmap_palette` auto (Spectral) or a sequential palette | colour = probability, size = p class |
| Role heatmap too long | `top_n` 15-30 pathways; `y_axis_text_size` 6-8 | height ~ 0.25 in per pathway |
| Raw vs relative roles | `row_scale` true (within-pathway comparison) / false (one scale) | say which in the legend |
| Scatter labels overlap | `label_size` 2.5-3; `groups_exclude` minor groups | labels repel all points |
| Show role shift | `comparison_layout: arrows` | two conditions; first = start |
| Colours of groups | `palette` (Distinct = the usual 26-colour cell palette), `group_colors` map | use the same map in all figures |

Sizes: network 6.5 x 5 in for one panel, + ~4 in width per extra condition; heatmap 6.5 x 5.5 in
for 9 groups, ~10-11 in wide for two conditions; role heatmap ~0.25 in per pathway.

## Render with the CLI

```bash
python -m omicscanvas plan --plugin cell_communication_network \
  --input input=interactions.csv --input group_sizes=group_sizes.csv \
  --set plot_type=differential --set measure=strength \
  --set 'condition_order=["Control","Mutant"]' --set min_cells=30 \
  --output plans/cc_diff.json
python -m omicscanvas validate --plan plans/cc_diff.json
python -m omicscanvas render --plan plans/cc_diff.json --output outputs/cc_diff

python -m omicscanvas plan --plugin signaling_role_plot --input input=interactions.csv \
  --set plot_type=heatmap --set pattern=incoming --set top_n=25 --output plans/roles_in.json
```

Direct: `Rscript plugins/<engine>/plot.R --input interactions.csv --group_sizes group_sizes.csv
--params params.json --output outdir`. Check `run.log` for dropped rows (p-value, minimum cells,
filters) and `figure.json` for the reference condition, totals and group colours.

## Examples (synthetic, `examples/make_example_data.py` in each engine)

Nine cell groups (stromal, endothelial and immune), 18 L-R pairs in 13 pathways, two conditions;
in "Mutant" macrophage SPP1/CCL2/TGFb signalling is raised and LEC CCL21 and macrophage VEGFC
lowered, and Neutrophil has 14-16 cells (dropped with `min_cells` >= 20).

- network: `basic` (counts by condition on one scale, node area = cells), `strength_single` (strength, strongest 60% of links),
  `differential`, `pathway_panels` (CCL/VEGF/SPP1 x condition), `chord`.
- heatmap: `basic` (counts by condition), `strength_single` (values in cells), `differential`, `lr_bubble` (by pathway),
  `lr_bubble_comparison` (macrophage signals, two conditions).
- roles: `basic` (outgoing, two conditions), `incoming_single`, `role_scatter`,
  `scatter_comparison` (arrows), `role_table` (pre-computed role table, overall pattern).
