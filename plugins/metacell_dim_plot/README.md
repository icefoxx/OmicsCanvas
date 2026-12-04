# Metacell Dim Plot

Cells on a 2-D embedding with metacell centroids on top: each centroid is sized by the number of
cells in the metacell and filled by its majority group or by its purity; metacells below a purity
threshold are outlined. Optional lines join each cell to its metacell.

## Input

`--input` (required), one row per cell:

| Column | Parameter | Default names tried |
|---|---|---|
| embedding x / y | `x_column`, `y_column` | `UMAP_1`/`UMAP_2`, `dim1`/`dim2`, `x`/`y` |
| cell group (cell type, cluster) | `group_column` | `cell_type`, `celltype`, `cluster`, `group` |
| metacell id | `metacell_column` | `metacell`, `metacell_id`, `SuperCell_id`, `SEACells_id` |

`--metacells` (optional), one row per metacell: id (`metacell_column`), centroid x/y (same names
as the cell table), `size_column`, `purity_column`, majority group (`group_column`). Every value
missing from this table is computed from the cells (centroid = mean of member cells, size = cell
count, purity = share of the majority group). Without `--metacells`, all of them are computed.

## Modes

| `metacell_color_by` | Shows |
|---|---|
| `group` (default) | centroid filled with the majority-group colour |
| `purity` | sequential purity scale (`low_color` → `high_color`) |
| `none` | hollow circles, as in the classic metacell overview |

`links_show = true` draws a line from every cell to its metacell centroid (`link_color_by`,
`link_width`, `link_alpha`). `cell_color_by = grey` keeps colour for the metacells only.

## Main parameters

| Group | Parameters |
|---|---|
| Data | `x_column`, `y_column`, `group_column`, `metacell_column`, `size_column`, `purity_column`, `groups_include`, `groups_exclude`, `group_order` |
| Metacells | `metacell_color_by`, `metacell_size_min`, `metacell_size_max`, `metacell_stroke`, `metacell_alpha`, `metacell_outline_color` |
| Cells / links | `cells_show`, `cell_color_by`, `point_size`, `point_alpha`, `links_show`, `link_color_by`, `link_width`, `link_alpha` |
| Purity | `purity_threshold` (0.8), `impure_highlight`, `highlight_color`, `low_color`, `high_color` |
| Labels / legend | `title`, `subtitle` (auto summary), `summary_show`, `xlab`, `ylab`, `legend_*`, `size_legend_title` |
| Export | `width`, `height` (in), `dpi`, `equal_aspect` |

## Examples

| Example | Shows |
|---|---|
| `basic` | majority-group fill, low-purity outlines |
| `purity_links` | purity scale with cell-to-metacell lines on grey cells |
| `precomputed_centroids` | `--metacells` table, hollow circles |
| `custom_style` | group subset, coloured links, bottom legend, larger centroids |

Example data: `examples/make_example_data.py` (synthetic, seeded).

## Run

```bash
Rscript plugins/metacell_dim_plot/plot.R \
  --input plugins/metacell_dim_plot/examples/precomputed_centroids/input/cells.csv \
  --metacells plugins/metacell_dim_plot/examples/precomputed_centroids/input/metacells.csv \
  --params plugins/metacell_dim_plot/examples/precomputed_centroids/params.json \
  --output /tmp/metacell_dim_plot_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json`, `run.log`, `data_used.csv`
(cells drawn), `metacells_used.csv` (centroids, size, purity, low-purity flag); `error.json` on failure.
