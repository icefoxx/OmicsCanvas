#!/usr/bin/env python3
"""Synthetic branching trajectory for the trajectory_dim_plot examples.

A myeloid-like differentiation: a progenitor stem (HSPC -> GMP) that splits into a
monocyte branch (cMoP -> Monocyte) and a neutrophil branch (Promyelocyte -> Neutrophil)
on a 2-D embedding. The script writes every example bundle (inputs, params.json,
manifest.json) and examples/index.json. Expected images are written afterwards by
``python scripts/smoke_plugins.py trajectory_dim_plot --update-baseline``.

    python plugins/trajectory_dim_plot/examples/make_example_data.py
"""
import json
from pathlib import Path

import numpy as np
import pandas as pd

HERE = Path(__file__).resolve().parent
PLUGIN = "trajectory_dim_plot"
RNG = np.random.default_rng(20261204)

N_STEM, N_MONO, N_NEU = 520, 340, 340


def stem(t):
    return np.c_[-6.5 + 6.5 * t, 0.6 * np.sin(np.pi * t)]


def branch(s, sign):
    return np.c_[5.8 * s, sign * 4.6 * s ** 1.4]


def tangent(points_fn, u, eps=1e-3):
    a, b = points_fn(np.clip(u - eps, 0, 1)), points_fn(np.clip(u + eps, 0, 1))
    d = b - a
    return d / np.linalg.norm(d, axis=1, keepdims=True)


def make_cells() -> pd.DataFrame:
    t_stem = RNG.uniform(0, 1, N_STEM)
    s_mono = RNG.uniform(0, 1, N_MONO) ** 0.9
    s_neu = RNG.uniform(0, 1, N_NEU) ** 0.9
    xy = np.vstack([stem(t_stem), branch(s_mono, 1), branch(s_neu, -1)])
    xy += RNG.normal(0, 0.42, xy.shape)
    t = np.r_[t_stem, 1 + s_mono, 1 + s_neu]
    arm = np.r_[np.zeros(N_STEM), np.ones(N_MONO), 2 * np.ones(N_NEU)]
    group = np.where(arm == 0, np.where(t < 0.45, "HSPC", "GMP"),
                     np.where(arm == 1, np.where(t < 1.45, "cMoP", "Monocyte"),
                              np.where(t < 1.45, "Promyelocyte", "Neutrophil")))
    pseudotime = np.clip(t + RNG.normal(0, 0.06, t.size), 0, None)
    lin_mono = np.where(arm != 2, pseudotime, np.nan)
    lin_neu = np.where(arm != 1, pseudotime, np.nan)
    # Velocity: tangent of the path, slower at the start and at the terminal states.
    tan = np.vstack([tangent(stem, t_stem), tangent(lambda u: branch(u, 1), s_mono),
                     tangent(lambda u: branch(u, -1), s_neu)])
    speed = 0.6 + 0.8 * np.sin(np.pi * np.clip(t / 2, 0, 1))
    vel = tan * speed[:, None] + RNG.normal(0, 0.25, tan.shape)
    cells = pd.DataFrame({
        "cell": [f"cell_{i:04d}" for i in range(t.size)],
        "UMAP_1": xy[:, 0].round(4), "UMAP_2": xy[:, 1].round(4),
        "cell_type": group,
        "pseudotime": pseudotime.round(4),
        "monocyte_pseudotime": np.round(lin_mono, 4),
        "neutrophil_pseudotime": np.round(lin_neu, 4),
        "velocity_1": vel[:, 0].round(4), "velocity_2": vel[:, 1].round(4),
    })
    return cells.sample(frac=1, random_state=7).reset_index(drop=True)


def make_curves() -> pd.DataFrame:
    rows = []
    for name, sign in (("Monocyte lineage", 1), ("Neutrophil lineage", -1)):
        pts = np.vstack([stem(np.linspace(0.03, 1, 30)), branch(np.linspace(0.03, 0.97, 30), sign)])
        for i, (x, y) in enumerate(pts, start=1):
            rows.append({"lineage": name, "order": i, "x": round(x, 4), "y": round(y, 4)})
    return pd.DataFrame(rows)


def make_graph() -> pd.DataFrame:
    """Principal-graph-like tree: jittered nodes along the paths, consecutive nodes joined."""
    stem_nodes = stem(np.linspace(0.02, 1, 11)) + RNG.normal(0, 0.12, (11, 2))
    stem_nodes[-1] = [0, 0]
    rows = [(*stem_nodes[i], *stem_nodes[i + 1]) for i in range(10)]
    for sign in (1, -1):
        nodes = branch(np.linspace(0, 0.97, 9), sign) + RNG.normal(0, 0.12, (9, 2))
        nodes[0] = [0, 0]
        rows += [(*nodes[i], *nodes[i + 1]) for i in range(8)]
    return pd.DataFrame(np.round(rows, 4), columns=["x", "y", "xend", "yend"])


CONNECTIVITY = [("HSPC", "GMP", 0.86), ("GMP", "cMoP", 0.58), ("GMP", "Promyelocyte", 0.55),
                ("cMoP", "Monocyte", 0.72), ("Promyelocyte", "Neutrophil", 0.77),
                ("cMoP", "Promyelocyte", 0.09), ("HSPC", "cMoP", 0.006)]
TRANSITIONS = [("HSPC", "GMP", 0.91), ("GMP", "cMoP", 0.48), ("GMP", "Promyelocyte", 0.44),
               ("cMoP", "Monocyte", 0.83), ("Promyelocyte", "Neutrophil", 0.86), ("cMoP", "GMP", 0.06)]

ORDER = ["HSPC", "GMP", "cMoP", "Monocyte", "Promyelocyte", "Neutrophil"]

EXAMPLES = [
    {
        "id": "basic", "label": "Pseudotime with lineage curves", "mode": "pseudotime",
        "inputs": {"input": "cells", "curves": "curves"},
        "params": {"color_by": "pseudotime", "value_column": "pseudotime",
                   "root_groups": ["HSPC"], "terminal_groups": ["Monocyte", "Neutrophil"],
                   "title": "Myeloid differentiation"},
        "blurb": "Cells coloured by pseudotime, two fitted lineage curves with arrows, root and terminal states marked.",
        "howto": "color_by=pseudotime · curves table (lineage, order, x, y) · root_groups · terminal_groups",
    },
    {
        "id": "group_graph", "label": "Group connectivity graph", "mode": "group_graph",
        "inputs": {"input": "cells", "group_edges": "connectivity"},
        "params": {"color_by": "group", "label_show": True, "group_graph_label_show": True,
                   "group_graph_label_min": 0.1, "title": "Group connectivity"},
        "blurb": "Cell types as nodes at their median position, edges weighted by connectivity, weights above 0.1 printed.",
        "howto": "group_edges table (from, to, weight) · group_graph_threshold · group_graph_label_show",
    },
    {
        "id": "velocity_grid", "label": "Velocity arrows on a grid", "mode": "velocity",
        "inputs": {"input": "cells", "velocity": "velocity"},
        "params": {"color_by": "group", "velocity_mode": "grid", "velocity_grid_n": 20, "velocity_min_mass": 6,
                   "outline_show": True, "label_show": True, "point_alpha": 0.6,
                   "title": "Velocity field"},
        "blurb": "Per-cell velocity averaged on a 20 x 20 grid; grid points with kernel mass below 6 are left empty (Gaussian kernel), with density outlines and names of the cell types.",
        "howto": "velocity table (cell, velocity_1, velocity_2) · velocity_mode=grid · outline_show",
    },
    {
        "id": "loess_lineages", "label": "Lineages fitted through pseudotime", "mode": "lineage_loess",
        "inputs": {"input": "cells"},
        "params": {"color_by": "group", "lineage_columns": ["monocyte_pseudotime", "neutrophil_pseudotime"],
                   "whiskers": True, "whiskers_alpha": 0.25, "span": 0.6, "outline_show": True, "label_show": False,
                   "title": "Loess lineages with whiskers"},
        "blurb": "A loess curve through the cells of each pseudotime column, whiskers join each cell to its fitted position.",
        "howto": "lineage_columns · span · trim · whiskers",
    },
    {
        "id": "principal_graph", "label": "Principal graph on pseudotime", "mode": "graph",
        "inputs": {"input": "cells", "graph": "graph"},
        "params": {"color_by": "pseudotime", "value_column": "pseudotime", "pseudotime_palette": "viridis",
                   "pseudotime_scale": "minmax", "root_groups": ["HSPC"], "title": "Principal graph"},
        "blurb": "Edges of a learned tree drawn as segments over cells coloured by pseudotime scaled to 0-1.",
        "howto": "graph table (x, y, xend, yend) · pseudotime_scale=minmax · pseudotime_palette",
    },
    {
        "id": "transitions_custom", "label": "Directed transitions and cell arrows", "mode": "custom",
        "inputs": {"input": "cells", "group_edges": "transitions", "velocity": "velocity"},
        "params": {"color_by": "group", "group_graph_directed": True, "velocity_mode": "cell",
                   "velocity_n_cells": 350, "velocity_color": "#3A3A3A", "velocity_scale": 1.5,
                   "velocity_arrow_length_mm": 1, "palette": "Set2",
                   "legend_position": "bottom", "point_size": 1, "group_graph_node_fill": "#FFF7E0",
                   "title": "Directed transitions", "xlab": "Embedding 1", "ylab": "Embedding 2",
                   "width": 6.5, "height": 7.2},
        "blurb": "Transition probabilities drawn as arrows between cell types, 350 per-cell velocity arrows, legend below.",
        "howto": "group_graph_directed=true · velocity_mode=cell · legend_position=bottom",
    },
]


def main() -> None:
    cells = make_cells()
    tables = {
        "cells": cells.drop(columns=["velocity_1", "velocity_2"]),
        "velocity": cells[["cell", "velocity_1", "velocity_2"]],
        "curves": make_curves(),
        "graph": make_graph(),
        "connectivity": pd.DataFrame(CONNECTIVITY, columns=["from", "to", "weight"]),
        "transitions": pd.DataFrame(TRANSITIONS, columns=["from", "to", "weight"]),
    }
    index = []
    for ex in EXAMPLES:
        bundle = HERE / ex["id"]
        (bundle / "input").mkdir(parents=True, exist_ok=True)
        inputs = {}
        for key, table in ex["inputs"].items():
            name = f"{table}.csv"
            tables[table].to_csv(bundle / "input" / name, index=False)
            inputs[key] = f"input/{name}"
        params = {"id_column": "cell", "x_column": "UMAP_1", "y_column": "UMAP_2",
                  "group_column": "cell_type", "group_order": ORDER, **ex["params"]}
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
