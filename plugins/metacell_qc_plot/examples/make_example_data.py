#!/usr/bin/env python3
"""Synthetic metacell QC tables for the metacell_qc_plot examples.

Cells of six cell types in four samples (two conditions) on a 2-D embedding; metacells
are built within each sample by k-means (about 20 cells each). The script writes
  - a metacell table (size, purity, compactness, separation, majority cell type), and
  - the cell table it came from (for input_mode = cells).
Compactness = mean distance of member cells to their centroid; separation = distance from
a centroid to the nearest other centroid of the same sample (the plugin uses the same rules).

    python plugins/metacell_qc_plot/examples/make_example_data.py
"""
from pathlib import Path

import numpy as np
import pandas as pd

HERE = Path(__file__).resolve().parent
RNG = np.random.default_rng(20241205)

CELL_TYPES = {
    "Classical monocytes": (-4.0, 1.0, 1.3, 0.9, 0.26),
    "Non-classical monocytes": (-1.6, 2.4, 0.9, 0.7, 0.14),
    "Macrophages": (-3.0, -2.2, 1.0, 0.9, 0.16),
    "cDC2": (1.4, 0.2, 0.8, 0.8, 0.12),
    "NK cells": (4.5, 3.0, 0.9, 1.1, 0.14),
    "B cells": (4.2, -2.8, 1.0, 0.8, 0.18),
}
# Mutant_2 has fewer cells and a larger gamma -> bigger, less pure metacells (a QC finding to show).
SAMPLES = {"Control_1": ("Control", 320, 20), "Control_2": ("Control", 300, 20),
           "Mutant_1": ("Mutant", 310, 20), "Mutant_2": ("Mutant", 220, 32)}


def kmeans(xy, k, n_iter=30):
    centres = xy[RNG.choice(len(xy), size=k, replace=False)].copy()
    for _ in range(n_iter):
        lab = np.argmin(((xy[:, None, :] - centres[None]) ** 2).sum(-1), axis=1)
        for j in range(k):
            if np.any(lab == j):
                centres[j] = xy[lab == j].mean(0)
    return lab


def make_cells():
    names = list(CELL_TYPES)
    w = np.array([CELL_TYPES[n][4] for n in names])
    rows = []
    for sample, (condition, n, gamma) in SAMPLES.items():
        types = RNG.choice(names, size=n, p=w / w.sum())
        xy = np.array([[RNG.normal(CELL_TYPES[t][0], CELL_TYPES[t][2]),
                        RNG.normal(CELL_TYPES[t][1], CELL_TYPES[t][3])] for t in types])
        lab = kmeans(xy, max(2, n // gamma))
        for i in range(n):
            rows.append({"cell": f"{sample}_cell{i + 1:04d}", "UMAP_1": round(xy[i, 0], 4), "UMAP_2": round(xy[i, 1], 4),
                         "cell_type": types[i], "sample": sample, "condition": condition,
                         "metacell": f"{sample}_mc{lab[i] + 1}"})
    return pd.DataFrame(rows)


def summarise(cells):
    out = []
    for mc, d in cells.groupby("metacell", sort=False):
        xy = d[["UMAP_1", "UMAP_2"]].to_numpy()
        c = xy.mean(0)
        counts = d["cell_type"].value_counts()
        out.append({"metacell": mc, "sample": d["sample"].iloc[0], "condition": d["condition"].iloc[0],
                    "cell_type": counts.index[0], "size": len(d), "purity": round(counts.iloc[0] / len(d), 4),
                    "compactness": round(float(np.sqrt(((xy - c) ** 2).sum(1)).mean()), 4),
                    "cx": c[0], "cy": c[1]})
    m = pd.DataFrame(out)
    sep = []
    for _, r in m.iterrows():
        o = m[(m["sample"] == r["sample"]) & (m["metacell"] != r["metacell"])]
        sep.append(round(float(np.sqrt((o["cx"] - r["cx"]) ** 2 + (o["cy"] - r["cy"]) ** 2).min()), 4))
    m["separation"] = sep
    return m.drop(columns=["cx", "cy"])


def write(df, example, name):
    path = HERE / example / "input" / name
    path.parent.mkdir(parents=True, exist_ok=True)
    df.to_csv(path, index=False)


if __name__ == "__main__":
    cells = make_cells()
    mcs = summarise(cells)
    for ex in ("basic", "by_cell_type_violin", "histogram_thresholds"):
        write(mcs, ex, "metacells.csv")
    write(cells, "from_cells", "cells.csv")
    print(f"{len(cells)} cells, {len(mcs)} metacells")
    print(mcs.groupby("sample")[["size", "purity", "compactness", "separation"]].median())
