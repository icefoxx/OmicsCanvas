#!/usr/bin/env python3
"""Synthetic, deterministic cell-cell communication tables for the example bundles.

The tables have the shape of a ligand-receptor communication export (one row per
sender, receiver and ligand-receptor pair): source, target, ligand, receptor,
interaction_name_2, pathway_name, prob, pval, condition. A second table gives the
number of cells per group and condition. Nothing here is real data: ligand and
receptor expression per group is drawn from fixed profiles plus seeded noise, and a
few pathways are changed on purpose in the "Mutant" condition so that the
comparison examples have something to show.

Run from the repository root:  python plugins/<plugin_id>/examples/make_example_data.py
The same generator is kept in each of the three cell-communication plugins; it writes
only the bundles of the plugin it lives in.
"""
from __future__ import annotations

import csv
import math
import random
from pathlib import Path

HERE = Path(__file__).resolve().parent
PLUGIN = HERE.parent.name

GROUPS = ["Fibroblast", "LEC", "BEC", "SMC", "Macrophage", "DC", "T cell", "B cell", "Neutrophil"]
CONDITIONS = ["Control", "Mutant"]
CELLS = {
    "Control": [820, 410, 530, 260, 640, 180, 470, 350, 14],
    "Mutant": [790, 290, 510, 240, 910, 210, 430, 330, 16],
}

# pathway, ligand, receptor, {group: ligand level}, {group: receptor level}
LR = [
    ("CXCL", "Cxcl12", "Cxcr4", {"Fibroblast": 1.0, "BEC": 0.5, "LEC": 0.3}, {"T cell": 0.9, "B cell": 1.0, "DC": 0.5, "Macrophage": 0.4, "Neutrophil": 0.6}),
    ("CXCL", "Cxcl12", "Ackr3", {"Fibroblast": 1.0, "BEC": 0.5}, {"LEC": 0.7, "BEC": 0.4, "SMC": 0.3}),
    ("CCL", "Ccl21a", "Ccr7", {"LEC": 1.0, "Fibroblast": 0.3}, {"T cell": 0.9, "DC": 1.0, "B cell": 0.6}),
    ("CCL", "Ccl19", "Ccr7", {"Fibroblast": 0.8, "LEC": 0.2}, {"T cell": 0.9, "DC": 1.0, "B cell": 0.6}),
    ("CCL", "Ccl2", "Ccr2", {"Macrophage": 0.7, "Fibroblast": 0.4, "SMC": 0.3}, {"Macrophage": 0.8, "DC": 0.5, "Neutrophil": 0.3}),
    ("TGFb", "Tgfb1", "Tgfbr1_Tgfbr2", {"Macrophage": 0.8, "T cell": 0.5, "DC": 0.4}, {"Fibroblast": 0.9, "SMC": 0.7, "LEC": 0.4, "BEC": 0.4}),
    ("VEGF", "Vegfc", "Flt4", {"Macrophage": 0.6, "Fibroblast": 0.4, "SMC": 0.3}, {"LEC": 1.0}),
    ("VEGF", "Vegfa", "Kdr", {"Fibroblast": 0.5, "SMC": 0.6, "Macrophage": 0.4}, {"BEC": 1.0, "LEC": 0.4}),
    ("MIF", "Mif", "Cd74_Cxcr4", {"T cell": 0.7, "B cell": 0.6, "Macrophage": 0.5, "Fibroblast": 0.3}, {"B cell": 1.0, "DC": 0.8, "Macrophage": 0.7}),
    ("SPP1", "Spp1", "Cd44", {"Macrophage": 0.5, "DC": 0.2}, {"Fibroblast": 0.6, "T cell": 0.5, "Macrophage": 0.4, "LEC": 0.3}),
    ("PDGF", "Pdgfb", "Pdgfrb", {"BEC": 0.8, "Macrophage": 0.3}, {"SMC": 1.0, "Fibroblast": 0.7}),
    ("ANGPT", "Angpt2", "Tek", {"BEC": 0.4, "LEC": 0.5}, {"LEC": 0.8, "BEC": 0.9}),
    ("SEMA3", "Sema3a", "Nrp1_Plxna1", {"Fibroblast": 0.6, "LEC": 0.4}, {"LEC": 0.5, "BEC": 0.4, "DC": 0.4}),
    ("GALECTIN", "Lgals9", "Cd44", {"Macrophage": 0.6, "LEC": 0.4, "BEC": 0.3}, {"T cell": 0.7, "Fibroblast": 0.5, "Macrophage": 0.4}),
    ("GALECTIN", "Lgals9", "Havcr2", {"Macrophage": 0.6, "LEC": 0.4}, {"T cell": 0.5, "DC": 0.6}),
    ("IL16", "Il16", "Cd4", {"T cell": 0.8, "B cell": 0.4}, {"T cell": 0.6, "DC": 0.5, "Macrophage": 0.5}),
    ("CSF", "Csf1", "Csf1r", {"Fibroblast": 0.6, "LEC": 0.3, "SMC": 0.3}, {"Macrophage": 1.0, "DC": 0.4}),
    ("BMP", "Bmp4", "Bmpr1a_Bmpr2", {"Fibroblast": 0.5, "SMC": 0.4}, {"LEC": 0.6, "BEC": 0.5, "SMC": 0.3}),
]

# Deliberate condition effects (multiplier on the ligand level of one sender).
MUTANT = {
    ("Ccl21a", "LEC"): 0.35, ("Vegfc", "Macrophage"): 0.4, ("Spp1", "Macrophage"): 2.6,
    ("Ccl2", "Macrophage"): 1.9, ("Tgfb1", "Macrophage"): 1.5, ("Lgals9", "Macrophage"): 1.4,
    ("Cxcl12", "Fibroblast"): 0.8, ("Csf1", "Fibroblast"): 1.4,
}


def simulate(condition: str, rng: random.Random) -> list[dict]:
    rows = []
    for pathway, lig, rec, lig_prof, rec_prof in LR:
        for s in GROUPS:
            for t in GROUPS:
                a = lig_prof.get(s, 0.0)
                b = rec_prof.get(t, 0.0)
                if condition == "Mutant":
                    a *= MUTANT.get((lig, s), 1.0)
                if a <= 0 or b <= 0:
                    continue
                prob = 0.012 * a * b * math.exp(rng.gauss(0, 0.25))
                # Larger probability -> smaller permutation p-value; a few borderline rows.
                z = prob / 0.0007 + rng.gauss(0, 0.8)
                pval = 0.0 if z > 5 else round(min(1.0, math.exp(-z) * 0.9), 4)
                if pval > 0.2:
                    continue
                rows.append({
                    "source": s, "target": t, "ligand": lig, "receptor": rec,
                    "interaction_name_2": f"{lig} - {rec.replace('_', '+')}",
                    "pathway_name": pathway, "prob": round(prob, 6), "pval": pval,
                    "condition": condition,
                })
    return rows


def write(path: Path, rows: list[dict], columns: list[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=columns, extrasaction="ignore")
        w.writeheader()
        w.writerows(rows)


def size_rows(conditions: list[str]) -> list[dict]:
    return [{"group": g, "n_cells": CELLS[c][i], "condition": c}
            for c in conditions for i, g in enumerate(GROUPS)]


def role_rows(rows: list[dict]) -> list[dict]:
    """Pre-computed role table (group, pathway, outgoing, incoming, condition)."""
    acc: dict[tuple, list[float]] = {}
    for r in rows:
        if r["pval"] > 0.05:
            continue
        k_out = (r["condition"], r["source"], r["pathway_name"])
        k_in = (r["condition"], r["target"], r["pathway_name"])
        acc.setdefault(k_out, [0.0, 0.0])[0] += r["prob"]
        acc.setdefault(k_in, [0.0, 0.0])[1] += r["prob"]
    return [{"group": g, "pathway": p, "outgoing": round(v[0], 6), "incoming": round(v[1], 6), "condition": c}
            for (c, g, p), v in sorted(acc.items())]


LR_COLS = ["source", "target", "ligand", "receptor", "interaction_name_2", "pathway_name", "prob", "pval", "condition"]

BUNDLES = {
    "cell_communication_network": {
        "basic": "both", "strength_single": "single", "differential": "both",
        "pathway_panels": "both", "chord": "single",
    },
    "cell_communication_heatmap": {
        "basic": "both", "strength_single": "single", "differential": "both",
        "lr_bubble": "single", "lr_bubble_comparison": "both",
    },
    "signaling_role_plot": {
        "basic": "both", "incoming_single": "single", "role_scatter": "single",
        "scatter_comparison": "both", "role_table": "roles",
    },
}


def main() -> None:
    rng = random.Random(20261204)
    data = {c: simulate(c, rng) for c in CONDITIONS}
    for example, kind in BUNDLES[PLUGIN].items():
        inp = HERE / example / "input"
        if kind == "single":
            rows = [dict(r) for r in data["Control"]]
            write(inp / "interactions.csv", rows, [c for c in LR_COLS if c != "condition"])
            write(inp / "group_sizes.csv", size_rows(["Control"]), ["group", "n_cells"])
        elif kind == "both":
            rows = data["Control"] + data["Mutant"]
            write(inp / "interactions.csv", rows, LR_COLS)
            write(inp / "group_sizes.csv", size_rows(CONDITIONS), ["group", "n_cells", "condition"])
        else:
            rows = role_rows(data["Control"] + data["Mutant"])
            write(inp / "signaling_roles.csv", rows, ["group", "pathway", "outgoing", "incoming", "condition"])
        print(f"{PLUGIN}/{example}: {len(rows)} rows")


if __name__ == "__main__":
    main()
