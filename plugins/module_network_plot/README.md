# Module Hub Network

The top hub genes of each co-expression module and the strongest co-expression edges between them.
Nodes are filled by module and sized by module membership (kME), connectivity or the number of edges
drawn; edges are drawn with width and opacity by weight.

## Input

`--input` (required), one row per gene pair: `source_column` (`gene1`, `from`), `target_column`
(`gene2`, `to`), `weight_column` (`weight`, `adjacency`, `TOM`; adjacency |r|^power or topological
overlap), optional `edge_group_column` (`module`).

`--nodes` (optional), one row per gene: `node_id_column` (`gene`), `group_column` (`module`),
`kme_column` (`kME`), `connectivity_column` (`connectivity`, `kWithin`). Without it, a gene's module is
its most frequent edge module and connectivity is the summed weight of its within-module edges.

## Selection

1. modules: `grey_drop`, `groups_include`, `groups_exclude`;
2. hubs: the `top_n` genes per module by `hub_rank_by` (`kme` or `connectivity`), plus `selected_labels`;
3. edges: between hubs only, within modules unless `cross_module_edges`, `edge_weight_min`, then the
   strongest `top_edges`.

## Layout

`module_layout = together` (one graph) or `separate` (one sub-network per module in a grid, module
name above). `layout_algorithm`: `fr` (weighted force-directed), `kk`, `stress`, `circle`. Every
layout starts from a circle, so the figure does not depend on a random seed; with `kk`/`stress`,
disconnected modules are packed in a grid.

## Main parameters

| Group | Parameters |
|---|---|
| Data | edge/node column mappings, `grey_drop`, `groups_include`, `groups_exclude`, `group_order` |
| Selection | `hub_rank_by`, `top_n`, `top_edges`, `edge_weight_min`, `cross_module_edges`, `isolated_show` |
| Layout | `module_layout`, `layout_algorithm`, `facet_ncol` |
| Nodes / edges | `node_size_by`, `node_size_min`, `node_size_max`, `node_stroke`, `node_stroke_color`, `edge_color_by`, `edge_color`, `edge_width_min/max`, `edge_alpha_min`, `edge_alpha` |
| Labels | `label_show`, `label_top_n`, `selected_labels`, `label_size`, `label_color`, `label_italic`, `label_repel` |
| Colours / legend | `palette` (`module_names` uses colour-named modules), `group_colors`, `legend_*`, `size_legend_title`, `edge_legend_*` |
| Export | `width`, `height`, `dpi` |

## Examples

| Example | Shows |
|---|---|
| `basic` | top 10 hubs per module by kME, force-directed |
| `separate_modules` | one panel per module, module-coloured edges, top 5 labelled |
| `connectivity_kk` | three modules by connectivity, Kamada-Kawai, cross-module edges |
| `edges_only` | edge table only, stress layout |

Example data: `examples/make_example_data.py` (synthetic, seeded).

## Run

```bash
Rscript plugins/module_network_plot/plot.R \
  --input plugins/module_network_plot/examples/basic/input/edges.csv \
  --nodes plugins/module_network_plot/examples/basic/input/nodes.csv \
  --params plugins/module_network_plot/examples/basic/params.json --output /tmp/module_network_plot_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json`, `run.log`, `data_used.csv` (edges
drawn), `nodes_used.csv` (hub coordinates, module, kME, connectivity, rank); `error.json` on failure.
