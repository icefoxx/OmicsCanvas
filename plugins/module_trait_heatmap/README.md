# Module-Trait Heatmap

Co-expression modules (rows) against traits (columns): each cell holds the correlation of the
module eigengene with the trait on a diverging scale centred at 0, with r, p or significance stars
written in the cell. Modules are drawn with a colour strip (module names that are colours are used
as colours) and can be clustered.

## Input

`input_mode = samples` (one row per metacell or sample):

- eigengene columns: numeric columns whose name starts with `module_prefix` (`ME`, also matches
  `WGCNA_MEblue`) or an explicit `module_columns` list; `grey` is dropped (`grey_drop`);
- `trait_columns`: numeric traits are used as they are; a two-level category becomes one indicator
  (`Mutant vs Control`, the first level in `group_order`/alphabetical is the reference); a category with
  more levels becomes one indicator per level (level against all other rows).

`input_mode = long` (precomputed): `module_column`, `trait_column`, `value_column` (r), optional
`pvalue_column` and `padj_column`.

## Statistics

`statistic = correlation`: `correlation_method` (`pearson`, `spearman`, `kendall`, via `cor.test`),
`p_adjust_method` (`BH`, `bonferroni`, `holm`, `none`) over all cells, `p_value_type` (`adjusted`/`raw`)
for stars and p text. Stars: * < 0.05, ** < 0.01, *** < 0.001. `statistic = group_mean_z` reproduces
the mean-eigengene-per-group heatmap (Z-score across the groups of `group_column`, no test).
P values treat every row as independent; metacells of one sample are not (see the skill).

## Main parameters

| Group | Parameters |
|---|---|
| Data | `input_mode`, `module_prefix`, `module_columns`, `trait_columns`, `group_column`, long-mode columns, `grey_drop`, `features_include/exclude` (modules), `groups_include/exclude` (traits), `group_order` |
| Statistics | `statistic`, `correlation_method`, `p_adjust_method`, `p_value_type` |
| Cell text | `cell_text` (`r_stars`, `r_p`, `stars`, `r`, `none`), `nonsig_text_hide`, `cell_text_size` |
| Layout | `cluster_rows`, `cluster_columns`, `row_order`, `column_order`, `module_annotation_show`, `square_cells`, `cell_size`, `cell_border_*` |
| Colours | `low_color`, `mid_color`, `high_color`, `color_limits`, `na_color` |
| Labels / legend | `title`, `caption` (auto method note), `x/y_axis_text_size`, `x_axis_text_angle`, `legend_*` |
| Export | `width`, `height`, `dpi` |

## Examples

| Example | Shows |
|---|---|
| `basic` | Pearson r with BH stars, clustered modules |
| `r_and_p_values` | Spearman r with adjusted p, fixed module order, clustered traits |
| `group_mean_z` | mean eigengene per cell type, Z-scored |
| `precomputed_long` | long table input, text only where adjusted p < 0.05 |

Example data: `examples/make_example_data.py` (synthetic, seeded).

## Run

```bash
Rscript plugins/module_trait_heatmap/plot.R \
  --input plugins/module_trait_heatmap/examples/basic/input/metacell_eigengenes.csv \
  --params plugins/module_trait_heatmap/examples/basic/params.json --output /tmp/module_trait_heatmap_out
```

Outputs: `result.svg`, `result.pdf`, `result.png`, `figure.json` (method, correction, trait
encoding, module order), `run.log`, `data_used.csv` (module, trait, r, p, adjusted p, n);
`error.json` on failure.
