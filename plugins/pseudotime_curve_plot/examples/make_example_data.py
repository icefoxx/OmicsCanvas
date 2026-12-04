#!/usr/bin/env python3
"""Example inputs for pseudotime_curve_plot.

Uses the same seeded synthetic monocyte-to-macrophage trajectory as
plugins/pseudotime_gene_heatmap/examples/make_example_data.py (imported from there),
so both plugins show the same cells and genes.

    python plugins/pseudotime_curve_plot/examples/make_example_data.py
"""
from __future__ import annotations

import importlib.util
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE = HERE.parents[1] / "pseudotime_gene_heatmap" / "examples" / "make_example_data.py"


def load_generator():
    spec = importlib.util.spec_from_file_location("pseudotime_example_data", SOURCE)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def main():
    gen = load_generator()
    cells, genes, expr = gen.simulate()
    for ex in ("basic", "genes_by_lineage", "module_trends"):
        gen.write_wide(HERE / ex / "input" / "cells_wide.csv", cells, genes, expr)
    curve_genes = ["Ccr2", "Ly6c2", "Egr1", "Cd74", "C1qa", "Lyve1", "Nr4a1", "Treml4", "Cx3cr1", "Csf1r"]
    gen.write_fitted(HERE / "fitted_curves" / "input" / "fitted_curves.csv", genes, gene_names=curve_genes)
    print("wrote curve example inputs")


if __name__ == "__main__":
    main()
