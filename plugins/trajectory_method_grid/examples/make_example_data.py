#!/usr/bin/env python3
"""Synthetic method x root pseudotime table for the trajectory_method_grid examples.

Cells follow a branching trajectory (HSPC -> GMP, then cMoP -> Monocyte or
Promyelocyte -> Neutrophil). Four generic trajectory methods are "run" from two
chosen roots (HSPC and Monocyte). Pseudotime is the distance along the tree from the
root plus method-specific distortion and noise. Two deliberate problems are built in:
  * "Principal graph" started at Monocyte actually starts inside cMoP, so its panel is
    replaced by a note when drop_failed_root is on;
  * "Principal graph" from HSPC leaves late neutrophils without pseudotime (NA), as a
    graph method does for cells outside the root's partition.
The script writes all inputs, params.json, manifest.json and examples/index.json.

    python plugins/trajectory_method_grid/examples/make_example_data.py
"""
import json
from pathlib import Path

import numpy as np
import pandas as pd

HERE = Path(__file__).resolve().parent
PLUGIN = "trajectory_method_grid"
RNG = np.random.default_rng(20261205)
N_STEM, N_MONO, N_NEU = 300, 200, 200
METHODS = ["Principal curves", "Principal graph", "Cluster graph", "Waypoint walk"]
ROOTS = ["HSPC", "Monocyte"]
ORDER = ["HSPC", "GMP", "cMoP", "Monocyte", "Promyelocyte", "Neutrophil"]


def stem(t):
    return np.c_[-6.5 + 6.5 * t, 0.6 * np.sin(np.pi * t)]


def branch(s, sign):
    return np.c_[5.8 * s, sign * 4.6 * s ** 1.4]


def make_cells() -> pd.DataFrame:
    t_stem = RNG.uniform(0, 1, N_STEM)
    s_mono = RNG.uniform(0, 1, N_MONO) ** 0.9
    s_neu = RNG.uniform(0, 1, N_NEU) ** 0.9
    xy = np.vstack([stem(t_stem), branch(s_mono, 1), branch(s_neu, -1)]) + RNG.normal(0, 0.42, (700, 2))
    t = np.r_[t_stem, 1 + s_mono, 1 + s_neu]
    arm = np.r_[np.zeros(N_STEM), np.ones(N_MONO), 2 * np.ones(N_NEU)].astype(int)
    group = np.where(arm == 0, np.where(t < 0.45, "HSPC", "GMP"),
                     np.where(arm == 1, np.where(t < 1.45, "cMoP", "Monocyte"),
                              np.where(t < 1.45, "Promyelocyte", "Neutrophil")))
    return pd.DataFrame({"cell": [f"cell_{i:04d}" for i in range(t.size)], "UMAP_1": xy[:, 0], "UMAP_2": xy[:, 1],
                         "cell_type": group, "t": t, "arm": arm})


def geodesic(cells, root):
    t, arm = cells["t"].to_numpy(), cells["arm"].to_numpy()
    if root == "HSPC":
        return t.copy()
    return np.where(arm == 2, t, 2 - t)  # from the monocyte tip


def pseudotime(cells, method, root):
    d = geodesic(cells, root)
    t, arm = cells["t"].to_numpy(), cells["arm"].to_numpy()
    if method == "Principal curves":
        v = d + RNG.normal(0, 0.05, d.size)
    elif method == "Principal graph":
        if root == "Monocyte":  # the graph root lands inside cMoP
            d = np.where(arm == 2, 0.4 + (t - 1), np.abs(t - 1.35))
        v = d + RNG.normal(0, 0.1, d.size)
        if root == "HSPC":
            v[(arm == 2) & (t > 1.85)] = np.nan
    elif method == "Cluster graph":
        v = d ** 1.3 + RNG.normal(0, 0.08, d.size)
    else:
        v = np.sqrt(np.clip(d, 0, None)) + RNG.normal(0, 0.06, d.size)
    return np.clip(v, 0, None)


def make_long(cells) -> pd.DataFrame:
    parts = []
    for m in METHODS:
        for r in ROOTS:
            parts.append(pd.DataFrame({"method": m, "root": r, "cell": cells["cell"],
                                       "UMAP_1": cells["UMAP_1"].round(3), "UMAP_2": cells["UMAP_2"].round(3),
                                       "cell_type": cells["cell_type"], "pseudotime": np.round(pseudotime(cells, m, r), 4)}))
    return pd.concat(parts, ignore_index=True)


def make_curves() -> pd.DataFrame:
    rows = []
    to_mono = np.vstack([stem(np.linspace(0.03, 1, 25)), branch(np.linspace(0.04, 0.97, 25), 1)])
    to_neu = np.vstack([stem(np.linspace(0.03, 1, 25)), branch(np.linspace(0.04, 0.97, 25), -1)])
    lines = {("HSPC", "to Monocyte"): to_mono, ("HSPC", "to Neutrophil"): to_neu,
             ("Monocyte", "to HSPC"): to_mono[::-1],
             ("Monocyte", "to Neutrophil"): np.vstack([branch(np.linspace(0.97, 0.04, 25), 1), branch(np.linspace(0.04, 0.97, 25), -1)])}
    for (root, name), pts in lines.items():
        for i, (x, y) in enumerate(pts, start=1):
            rows.append({"method": "Principal curves", "root": root, "lineage": name, "order": i,
                         "x": round(x, 4), "y": round(y, 4)})
    return pd.DataFrame(rows)


def make_graph() -> pd.DataFrame:
    stem_nodes = stem(np.linspace(0.02, 1, 9)) + RNG.normal(0, 0.15, (9, 2))
    stem_nodes[-1] = [0, 0]
    rows = [(*stem_nodes[i], *stem_nodes[i + 1]) for i in range(8)]
    for sign in (1, -1):
        nodes = branch(np.linspace(0, 0.97, 7), sign) + RNG.normal(0, 0.15, (7, 2))
        nodes[0] = [0, 0]
        rows += [(*nodes[i], *nodes[i + 1]) for i in range(6)]
    g = pd.DataFrame(np.round(rows, 4), columns=["x", "y", "xend", "yend"])
    g.insert(0, "method", "Principal graph")
    return g


def make_group_edges() -> pd.DataFrame:
    edges = [("HSPC", "GMP", 0.86), ("GMP", "cMoP", 0.58), ("GMP", "Promyelocyte", 0.55), ("cMoP", "Monocyte", 0.72),
             ("Promyelocyte", "Neutrophil", 0.77), ("cMoP", "Promyelocyte", 0.09), ("HSPC", "cMoP", 0.02)]
    return pd.DataFrame([("Cluster graph", *e) for e in edges], columns=["method", "from", "to", "weight"])


EXAMPLES = [
    {
        "id": "basic", "label": "Four methods, two roots", "mode": "panel_scale",
        "inputs": {"input": "pseudotime_long", "curves": "curves", "graph": "graph", "group_edges": "group_edges"},
        "params": {"title": "Trajectory methods and roots", "dpi": 150},
        "blurb": "Rows are methods, columns the group reference plus one pseudotime panel per root; a panel whose root group does not have the lowest median is replaced by a note.",
        "howto": "long table (method, root, cell, UMAP_1, UMAP_2, cell_type, pseudotime) · curves, graph, group_edges per method · width/height 0 = automatic",
    },
    {
        "id": "shared_scale", "label": "Shared pseudotime scale", "mode": "shared_scale",
        "inputs": {"input": "pseudotime_long", "curves": "curves"},
        "params": {"methods_include": ["Principal curves", "Waypoint walk"], "pseudotime_scale": "none",
                   "drop_failed_root": False, "pseudotime_palette": "viridis",
                   "title": "Raw pseudotime on one colour scale", "dpi": 200},
        "blurb": "Two methods on one unscaled colour bar, so the range of each method can be compared; nothing is hidden.",
        "howto": "pseudotime_scale=none · methods_include · drop_failed_root=false",
    },
    {
        "id": "method_scale_custom", "label": "Scaled per method, custom layout", "mode": "custom",
        "inputs": {"input": "pseudotime_long", "group_edges": "group_edges"},
        "params": {"methods_include": ["Cluster graph", "Principal graph"], "method_order": ["Cluster graph", "Principal graph"],
                   "root_order": ["Monocyte", "HSPC"], "pseudotime_scale": "method", "reference_column_show": False,
                   "outline_show": False, "median_subtitle_show": False, "palette": "Set2", "point_size": 0.9,
                   "xlab": "Embedding 1", "ylab": "Embedding 2", "width": 8, "height": 9, "dpi": 200},
        "blurb": "Pseudotime rescaled once per method (both roots share the range), reference column, outlines and median subtitles off, roots reordered.",
        "howto": "pseudotime_scale=method · reference_column_show=false · outline_show=false · root_order · width/height set",
    },
]


def main() -> None:
    cells = make_cells()
    tables = {"pseudotime_long": make_long(cells), "curves": make_curves(), "graph": make_graph(),
              "group_edges": make_group_edges()}
    index = []
    for ex in EXAMPLES:
        bundle = HERE / ex["id"]
        (bundle / "input").mkdir(parents=True, exist_ok=True)
        inputs = {}
        for key, table in ex["inputs"].items():
            name = f"{table}.csv"
            tables[table].to_csv(bundle / "input" / name, index=False)
            inputs[key] = f"input/{name}"
        params = {"method_column": "method", "root_column": "root", "id_column": "cell", "x_column": "UMAP_1",
                  "y_column": "UMAP_2", "group_column": "cell_type", "value_column": "pseudotime",
                  "group_order": ORDER, **ex["params"]}
        (bundle / "params.json").write_text(json.dumps(params, indent=2) + "\n")
        flags = " ".join(f"--{k} plugins/{PLUGIN}/examples/{ex['id']}/{v}" for k, v in inputs.items() if k != "input")
        command = (f"Rscript plugins/{PLUGIN}/plot.R --input plugins/{PLUGIN}/examples/{ex['id']}/{inputs['input']} "
                   f"{flags + ' ' if flags else ''}--params plugins/{PLUGIN}/examples/{ex['id']}/params.json "
                   f"--output /tmp/{PLUGIN}_{ex['id']}")
        manifest = {"id": ex["id"], "label": ex["label"], "plugin_id": PLUGIN, "plot_type": ex["id"],
                    "mode": ex["mode"], "params": "params.json", "inputs": inputs,
                    "expected": "expected/result.png", "reproduce": {"command": command}}
        (bundle / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
        entry = dict(manifest)
        entry.update({"params": f"{ex['id']}/params.json",
                      "inputs": {k: f"{ex['id']}/{v}" for k, v in inputs.items()},
                      "expected": f"{ex['id']}/expected/result.png",
                      "blurb": ex["blurb"], "howto": ex["howto"]})
        index.append(entry)
    (HERE / "index.json").write_text(json.dumps({"plugin_id": PLUGIN, "examples": index}, indent=2) + "\n")


if __name__ == "__main__":
    main()
