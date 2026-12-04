#!/usr/bin/env python3
"""Synthetic monocyte-to-macrophage trajectory for the pseudotime gene examples.

A shared trunk (Ly6C-hi monocytes, pseudotime 0-4) splits into a macrophage lineage
(Lineage1, up to 12) and a patrolling Ly6C-lo monocyte lineage (Lineage2, up to 10).
Every gene follows one expression programme along the lineages plus noise and dropout.
Deterministic (seeded); writes the example inputs of pseudotime_gene_heatmap and is
imported by plugins/pseudotime_curve_plot/examples/make_example_data.py.

    python plugins/pseudotime_gene_heatmap/examples/make_example_data.py
"""
from __future__ import annotations

import csv
import math
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
SEED = 20261204

# programme -> genes
PROGRAMMES = {
    "trunk_down": ["Ccr2", "Ly6c2", "Sell", "Chil3", "Plac8", "S100a4", "Lyz2", "F13a1", "Ms4a4c"],
    "transient_branch": ["Fos", "Egr1", "Ier3", "Klf4", "Il1b", "Cxcl2", "Nfkbia"],
    "mac_mid": ["Cd74", "H2-Aa", "H2-Ab1", "H2-Eb1", "Ccl12", "Arg1", "Spp1"],
    "mac_late": ["C1qa", "C1qb", "C1qc", "Apoe", "Mrc1", "Cd163", "Lyve1", "Folr2", "Timd4", "Selenop", "Maf"],
    "patrol_late": ["Nr4a1", "Itgal", "Ace", "Treml4", "Spn", "Ear2", "Cd36", "Pparg", "Cebpb", "Adgre4"],
    "shared_late": ["Cx3cr1", "Csf1r", "Mafb", "Ctss", "Lgals3", "Tgfbr1"],
    "flat": ["Actb", "B2m", "Gapdh", "Tmsb4x", "Rpl13", "Ftl1"],
}
LINEAGES = {"Lineage1": 12.0, "Lineage2": 10.0}
BRANCH_POINT = 4.0

GENE_SETS = {
    "Monocyte recruitment": ["Ccr2", "Ly6c2", "Sell", "Plac8", "Chil3", "Cxcl2", "Il1b", "S100a4", "Itgam", "Ccl2"],
    "Immediate early response": ["Fos", "Egr1", "Ier3", "Klf4", "Nfkbia", "Jun", "Junb", "Atf3", "Dusp1"],
    "MHC class II antigen presentation": ["Cd74", "H2-Aa", "H2-Ab1", "H2-Eb1", "H2-DMa", "Ctss"],
    "Complement cascade": ["C1qa", "C1qb", "C1qc", "C3", "C4b", "Cfh"],
    "Tissue-resident macrophage identity": ["Lyve1", "Folr2", "Timd4", "Mrc1", "Cd163", "Maf", "Selenop", "F13a1"],
    "Lipid handling": ["Apoe", "Cd36", "Pparg", "Lpl", "Lipa", "Trem2", "Spp1"],
    "Patrolling monocyte programme": ["Nr4a1", "Itgal", "Ace", "Treml4", "Spn", "Ear2", "Cebpb", "Adgre4"],
    "Macrophage survival signalling": ["Csf1r", "Mafb", "Cx3cr1", "Tgfbr1", "Lgals3"],
}

MARKS = {
    "TF": ["Klf4", "Maf", "Mafb", "Nr4a1", "Pparg", "Cebpb", "Fos", "Egr1"],
    "Surface": ["Ccr2", "Ly6c2", "Sell", "Cd74", "Mrc1", "Cd163", "Lyve1", "Folr2", "Timd4", "Itgal", "Spn",
                "Cd36", "Cx3cr1", "Csf1r", "Treml4", "Adgre4"],
}


def sigmoid(x: np.ndarray) -> np.ndarray:
    return 1.0 / (1.0 + np.exp(-x))


def programme_mean(prog: str, t: np.ndarray, lineage: str, amp: float) -> np.ndarray:
    """Mean log-expression of a programme at pseudotime t on one lineage (trunk = t <= 4)."""
    on_l1 = (lineage == "Lineage1") & (t > BRANCH_POINT)
    on_l2 = (lineage == "Lineage2") & (t > BRANCH_POINT)
    if prog == "trunk_down":
        return amp * sigmoid(-(t - 3.0) * 1.6) + 0.15
    if prog == "transient_branch":
        return amp * np.exp(-((t - 4.2) ** 2) / 1.4) + 0.1
    if prog == "mac_mid":
        return np.where(on_l1, amp * np.exp(-((t - 7.0) ** 2) / 3.0), 0.0) + 0.3 * sigmoid((t - 3) * 2) * amp * 0.3
    if prog == "mac_late":
        return np.where(on_l1, amp * sigmoid((t - 8.5) * 1.3), 0.0) + 0.05
    if prog == "patrol_late":
        return np.where(on_l2, amp * sigmoid((t - 6.5) * 1.4), 0.0) + 0.05
    if prog == "shared_late":
        return amp * sigmoid((t - 5.0) * 1.0) * np.where(on_l1 | on_l2, 1.0, 0.7) + 0.2
    return np.full_like(t, amp)


def gene_table():
    rng = np.random.default_rng(SEED + 1)
    rows = []
    for prog, genes in PROGRAMMES.items():
        for g in genes:
            amp = float(rng.uniform(1.6, 3.0)) if prog != "flat" else float(rng.uniform(2.0, 3.5))
            rows.append((g, prog, amp))
    return rows


def simulate(n_trunk: int = 300, n_l1: int = 380, n_l2: int = 260):
    """Return (cells, genes, expr): cell records, gene names, cells x genes matrix (log scale)."""
    rng = np.random.default_rng(SEED)
    cells = []
    t_trunk = np.sort(rng.uniform(0, BRANCH_POINT, n_trunk))
    t_l1 = np.sort(rng.uniform(BRANCH_POINT, LINEAGES["Lineage1"], n_l1))
    t_l2 = np.sort(rng.uniform(BRANCH_POINT, LINEAGES["Lineage2"], n_l2))
    k = 0
    for t in t_trunk:
        k += 1
        ct = "Ly6C-hi monocyte" if t + rng.normal(0, 0.4) < 2.2 else "Transitional monocyte"
        cells.append({"cell": f"cell_{k:04d}", "branch": "trunk", "t": float(t), "cell_type": ct})
    for t in t_l1:
        k += 1
        tt = t + rng.normal(0, 0.6)
        ct = "Transitional monocyte" if tt < 5 else ("Monocyte-derived macrophage" if tt < 8.6 else "Resident-like macrophage")
        cells.append({"cell": f"cell_{k:04d}", "branch": "Lineage1", "t": float(t), "cell_type": ct})
    for t in t_l2:
        k += 1
        ct = "Transitional monocyte" if t + rng.normal(0, 0.6) < 5 else "Ly6C-lo monocyte"
        cells.append({"cell": f"cell_{k:04d}", "branch": "Lineage2", "t": float(t), "cell_type": ct})
    order = rng.permutation(len(cells))
    cells = [cells[i] for i in order]
    for i, c in enumerate(cells):
        c["sample"] = "Day 3" if (c["t"] < 6 and rng.uniform() < 0.7) or rng.uniform() < 0.25 else "Day 7"

    genes = gene_table()
    expr = np.zeros((len(cells), len(genes)))
    t = np.array([c["t"] for c in cells])
    lin = np.array([c["branch"] if c["branch"] != "trunk" else "trunk" for c in cells])
    for j, (g, prog, amp) in enumerate(genes):
        mu = np.where(lin == "Lineage2", programme_mean(prog, t, "Lineage2", amp),
                      programme_mean(prog, t, "Lineage1", amp))
        # on the trunk both lineages share the same mean
        mu = np.where(lin == "trunk", programme_mean(prog, t, "trunk", amp), mu)
        drop = rng.uniform(size=len(t)) < np.exp(-1.4 * mu)
        val = np.clip(mu + rng.normal(0, 0.35, len(t)), 0, None)
        val[drop] = 0.0
        expr[:, j] = np.round(val, 3)
    for c in cells:
        c["Lineage1"] = round(c["t"], 4) if c["branch"] in ("trunk", "Lineage1") else None
        c["Lineage2"] = round(c["t"], 4) if c["branch"] in ("trunk", "Lineage2") else None
    return cells, genes, expr


def write_csv(path: Path, header, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh)
        w.writerow(header)
        for r in rows:
            w.writerow(["NA" if v is None else v for v in r])


def write_wide(path: Path, cells, genes, expr, gene_names=None):
    names = [g for g, _, _ in genes]
    keep = [i for i, g in enumerate(names) if gene_names is None or g in gene_names]
    header = ["cell", "cell_type", "sample", "Lineage1", "Lineage2"] + [names[i] for i in keep]
    rows = []
    for ci, c in enumerate(cells):
        rows.append([c["cell"], c["cell_type"], c["sample"], c["Lineage1"], c["Lineage2"]] + [expr[ci, i] for i in keep])
    write_csv(path, header, rows)


def write_long(path: Path, cells, genes, expr, gene_names, every: int = 2):
    """One row per cell, lineage and gene (the shape of a tidy per-cell export); every n-th cell."""
    names = [g for g, _, _ in genes]
    rows = []
    for ci, c in enumerate(cells):
        if ci % every:
            continue
        for lin in LINEAGES:
            if c[lin] is None:
                continue
            for g in gene_names:
                rows.append([c["cell"], lin, c[lin], c["cell_type"], g, expr[ci, names.index(g)]])
    write_csv(path, ["cell", "lineage", "pseudotime", "cell_type", "gene", "expression"], rows)


def write_fitted(path: Path, genes, n_bins: int = 60, gene_names=None):
    """Noise-free programme means on a pseudotime grid, as a pre-fitted curve table."""
    rng = np.random.default_rng(SEED + 2)
    rows = []
    for lin, tmax in LINEAGES.items():
        grid = np.linspace(0, tmax, n_bins)
        for g, prog, amp in genes:
            if gene_names is not None and g not in gene_names:
                continue
            mu = programme_mean(prog, grid, lin, amp)
            # expected value after dropout, as a GAM on the cells would estimate it
            fit = mu * (1 - np.exp(-1.4 * mu))
            se = 0.04 + 0.03 * rng.uniform() + 0.02 * grid / tmax
            span = float(fit.max() - fit.min())
            dev = round(min(0.85, 0.05 + 0.25 * span), 3) if prog != "flat" else 0.01
            padj = 1e-30 * math.exp(-50 * dev) if prog != "flat" else 0.6
            for b, (x, y) in enumerate(zip(grid, fit), start=1):
                rows.append([g, lin, b, round(float(x), 4), round(float(y), 4), round(float(se[b - 1]), 4),
                             f"{padj:.3g}", dev])
    write_csv(path, ["gene", "lineage", "bin", "pseudotime", "fit", "se", "p_val_adj", "dev_expl"], rows)


def write_gene_sets(path: Path):
    rows = [[term, g] for term, gs in GENE_SETS.items() for g in gs]
    write_csv(path, ["term", "gene"], rows)


def main():
    cells, genes, expr = simulate()
    ex = HERE
    write_wide(ex / "basic" / "input" / "cells_wide.csv", cells, genes, expr)
    write_wide(ex / "branches" / "input" / "cells_wide.csv", cells, genes, expr)
    write_gene_sets(ex / "branches" / "input" / "gene_sets.csv")
    write_fitted(ex / "fitted_curves" / "input" / "fitted_curves.csv", genes)
    long_genes = ["Ccr2", "Ly6c2", "Plac8", "Egr1", "Il1b", "Cd74", "H2-Aa", "C1qa", "Lyve1", "Mrc1",
                  "Nr4a1", "Treml4", "Cx3cr1", "Csf1r"]
    write_long(ex / "long_input" / "input" / "cells_long.csv", cells, genes, expr, long_genes)
    print("wrote heatmap example inputs")


if __name__ == "__main__":
    main()
