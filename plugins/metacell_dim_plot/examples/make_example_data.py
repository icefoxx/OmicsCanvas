#!/usr/bin/env python3
"""Synthetic cells with metacell assignments for the metacell_dim_plot examples.

Six myeloid/lymphoid cell types on a 2-D embedding, four samples (two conditions).
Metacells are built within each sample by k-means on the embedding (about 20 cells
per metacell), so neighbouring cell types can share a metacell and lower its purity.

    python plugins/metacell_dim_plot/examples/make_example_data.py
"""
from pathlib import Path

import numpy as np
import pandas as pd

HERE = Path(__file__).resolve().parent
RNG = np.random.default_rng(20241204)

CELL_TYPES = {
    # name: (centre x, centre y, sd x, sd y, weight)
    "Classical monocytes": (-4.0, 1.0, 1.3, 0.9, 0.26),
    "Non-classical monocytes": (-1.6, 2.4, 0.9, 0.7, 0.14),
    "Macrophages": (-3.0, -2.2, 1.0, 0.9, 0.16),
    "cDC2": (1.4, 0.2, 0.8, 0.8, 0.12),
    "NK cells": (4.5, 3.0, 0.9, 1.1, 0.14),
    "B cells": (4.2, -2.8, 1.0, 0.8, 0.18),
}
SAMPLES = {"Control_1": "Control", "Control_2": "Control", "Mutant_1": "Mutant", "Mutant_2": "Mutant"}
CELLS_PER_SAMPLE = 300
GAMMA = 20


def kmeans(xy: np.ndarray, k: int, n_iter: int = 30) -> np.ndarray:
    centres = xy[RNG.choice(len(xy), size=k, replace=False)]
    for _ in range(n_iter):
        lab = np.argmin(((xy[:, None, :] - centres[None]) ** 2).sum(-1), axis=1)
        for j in range(k):
            if np.any(lab == j):
                centres[j] = xy[lab == j].mean(0)
    return lab


def make_cells() -> pd.DataFrame:
    names = list(CELL_TYPES)
    weights = np.array([CELL_TYPES[n][4] for n in names])
    rows = []
    for sample, condition in SAMPLES.items():
        types = RNG.choice(names, size=CELLS_PER_SAMPLE, p=weights / weights.sum())
        xy = np.array([[RNG.normal(CELL_TYPES[t][0], CELL_TYPES[t][2]),
                        RNG.normal(CELL_TYPES[t][1], CELL_TYPES[t][3])] for t in types])
        if condition == "Mutant":  # small shift of monocytes in the mutant
            xy[types == "Classical monocytes", 1] += 0.4
        lab = kmeans(xy.copy(), CELLS_PER_SAMPLE // GAMMA)
        for i in range(CELLS_PER_SAMPLE):
            rows.append({"cell": f"{sample}_cell{i + 1:04d}", "UMAP_1": round(xy[i, 0], 4),
                         "UMAP_2": round(xy[i, 1], 4), "cell_type": types[i], "sample": sample,
                         "condition": condition, "metacell": f"{sample}_mc{lab[i] + 1}"})
    return pd.DataFrame(rows)


def summarise(cells: pd.DataFrame) -> pd.DataFrame:
    out = []
    for mc, d in cells.groupby("metacell", sort=False):
        counts = d["cell_type"].value_counts()
        out.append({"metacell": mc, "UMAP_1": round(d["UMAP_1"].mean(), 4), "UMAP_2": round(d["UMAP_2"].mean(), 4),
                    "size": len(d), "purity": round(counts.iloc[0] / len(d), 4), "cell_type": counts.index[0],
                    "sample": d["sample"].iloc[0], "condition": d["condition"].iloc[0]})
    return pd.DataFrame(out)


def write(df: pd.DataFrame, example: str, name: str) -> None:
    path = HERE / example / "input" / name
    path.parent.mkdir(parents=True, exist_ok=True)
    df.to_csv(path, index=False)


if __name__ == "__main__":
    cells = make_cells()
    metacells = summarise(cells)
    for ex in ("basic", "purity_links", "custom_style"):
        write(cells, ex, "cells.csv")
    # Precomputed centroids (as exported from the metacell object) for one example.
    write(cells.drop(columns=["metacell"]).assign(metacell=cells["metacell"]), "precomputed_centroids", "cells.csv")
    write(metacells, "precomputed_centroids", "metacells.csv")
    print(f"{len(cells)} cells, {len(metacells)} metacells, median purity {metacells['purity'].median():.2f}")
