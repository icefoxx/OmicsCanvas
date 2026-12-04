#!/usr/bin/env python3
"""Synthetic, deterministic inputs for the composition_test_dotplot examples.

1. cells_by_condition.csv  one row per cell: cell_id, cell_type, condition, sample.
   Three conditions x three replicate samples. Built-in effects:
     - Treated_A: Neutrophil and Inflammatory monocyte expanded in every sample (real).
     - Treated_B: B cell depleted in every sample (real).
     - Treated_B: Plasmacytoid DC expanded in ONE sample only (TB_2) -> per-cell Fisher
       calls it, sample-level tests do not (pseudo-replication demo).
   Samples have unequal cell numbers and extra sample-to-sample variation.
2. cluster_tissue_counts.csv  count matrix: clusters (rows) x tissues (columns).

  python plugins/composition_test_dotplot/examples/make_example_data.py
"""
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
rng = np.random.default_rng(20241211)

cell_types = ["CD4 T cell", "CD8 T cell", "NK cell", "B cell", "Classical monocyte",
              "Inflammatory monocyte", "Neutrophil", "Conventional DC", "Plasmacytoid DC", "Macrophage"]
base = np.array([0.20, 0.14, 0.08, 0.15, 0.13, 0.05, 0.08, 0.05, 0.03, 0.09])
conditions = ["Control", "Treated_A", "Treated_B"]
fold = {
    "Control": {},
    "Treated_A": {"Neutrophil": 2.4, "Inflammatory monocyte": 2.2, "CD8 T cell": 0.8},
    "Treated_B": {"B cell": 0.35, "Macrophage": 1.4},
}
sample_sizes = {"Control": [820, 540, 690], "Treated_A": [610, 930, 470], "Treated_B": [720, 650, 560]}
prefix = {"Control": "CT", "Treated_A": "TA", "Treated_B": "TB"}

rows = []
cid = 0
for cond in conditions:
    for rep, n in enumerate(sample_sizes[cond], start=1):
        sample = f"{prefix[cond]}_{rep}"
        p = base.copy()
        for ct, f in fold[cond].items():
            p[cell_types.index(ct)] *= f
        # sample-to-sample variation (biological replicates are not identical)
        p = p * rng.lognormal(0.0, 0.18, size=p.size)
        if sample == "TB_2":
            p[cell_types.index("Plasmacytoid DC")] *= 4.5
        p = p / p.sum()
        counts = rng.multinomial(n, p)
        for ct, k in zip(cell_types, counts):
            for _ in range(k):
                cid += 1
                rows.append((f"cell_{cid:05d}", ct, cond, sample))
order = rng.permutation(len(rows))
cells_path = HERE / "basic" / "input" / "cells_by_condition.csv"
cells_path.parent.mkdir(parents=True, exist_ok=True)
with cells_path.open("w") as fh:
    fh.write("cell_id,cell_type,condition,sample\n")
    for i in order:
        fh.write(",".join(rows[i]) + "\n")

# the replicate and styling examples use the same cells (bundles copy their inputs)
for bundle in ("stars_percent", "sample_replicates"):
    dest = HERE / bundle / "input" / "cells_by_condition.csv"
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(cells_path.read_bytes())

# count matrix: clusters x tissues
clusters = [f"C{i}" for i in range(1, 13)]
tissues = ["Blood", "Bone marrow", "Spleen", "Lymph node", "Lung", "Liver"]
tissue_n = [3200, 2100, 2600, 1800, 1500, 1200]
mat = []
cl_base = rng.dirichlet(np.full(len(clusters), 4.0))
enrich = {("C3", "Lung"): 4.0, ("C7", "Liver"): 5.0, ("C1", "Blood"): 1.8, ("C9", "Lymph node"): 3.0,
          ("C9", "Spleen"): 2.2, ("C5", "Bone marrow"): 3.5, ("C11", "Bone marrow"): 2.5,
          ("C1", "Liver"): 0.3, ("C3", "Blood"): 0.4}
for t, n in zip(tissues, tissue_n):
    p = cl_base.copy()
    for (c, tt), f in enrich.items():
        if tt == t:
            p[clusters.index(c)] *= f
    p = p * rng.lognormal(0.0, 0.1, size=p.size)
    p = p / p.sum()
    mat.append(rng.multinomial(n, p))
mat = np.array(mat).T
mpath = HERE / "count_matrix" / "input" / "cluster_tissue_counts.csv"
mpath.parent.mkdir(parents=True, exist_ok=True)
with mpath.open("w") as fh:
    fh.write("cluster," + ",".join(tissues) + "\n")
    for c, r in zip(clusters, mat):
        fh.write(c + "," + ",".join(str(int(v)) for v in r) + "\n")
print(f"wrote {cells_path} ({len(rows)} cells) and {mpath}")
