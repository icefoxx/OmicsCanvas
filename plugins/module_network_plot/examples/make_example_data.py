#!/usr/bin/env python3
"""Synthetic hub-gene co-expression tables for the module_network_plot examples.

Six modules named by colour, each with 15 marker-like genes of one immune cell programme.
Each gene gets a module membership (kME); the adjacency between two genes of one module is
|r|^6 with r close to kME_i * kME_j (soft-thresholded correlation, as in co-expression network
analysis). A few weak edges join the interferon (brown) and classical-monocyte (turquoise)
modules to show cross-module links.

Writes edges.csv (gene1, gene2, weight, module) and nodes.csv (gene, module, kME, connectivity).

    python plugins/module_network_plot/examples/make_example_data.py
"""
from itertools import combinations
from pathlib import Path

import numpy as np
import pandas as pd

HERE = Path(__file__).resolve().parent
RNG = np.random.default_rng(20241207)
POWER = 6

MODULES = {
    "turquoise": ["LYZ", "S100A8", "S100A9", "CD14", "VCAN", "FCN1", "S100A12", "CSF3R", "MNDA", "CTSS",
                  "SELL", "LGALS2", "CD36", "PLBD1", "CYBB"],
    "blue": ["MS4A1", "CD79A", "CD79B", "CD19", "BANK1", "PAX5", "CD22", "TCL1A", "FCRLA", "VPREB3",
             "BLK", "IGHM", "CD74", "HLA-DQA1", "FCER2"],
    "brown": ["ISG15", "IFI6", "IFIT1", "IFIT3", "MX1", "OAS1", "RSAD2", "IFI44L", "STAT1", "IRF7",
              "XAF1", "HERC5", "IFIT2", "OASL", "EPSTI1"],
    "yellow": ["NKG7", "GNLY", "GZMB", "PRF1", "KLRD1", "KLRF1", "CTSW", "GZMA", "FGFBP2", "SPON2",
               "CST7", "CCL5", "CD247", "TXK", "SH2D1B"],
    "green": ["C1QA", "C1QB", "C1QC", "APOE", "CD68", "MRC1", "SPP1", "CD163", "MAF", "LIPA",
              "SELENOP", "FOLR2", "MS4A7", "TREM2", "GPNMB"],
    "red": ["CD1C", "FCER1A", "CLEC10A", "HLA-DQB1", "HLA-DRA", "PKIB", "ENHO", "CLEC4A", "IRF4", "ZNF366",
            "CCR6", "LAMP3", "BATF3", "FLT3", "CD86"],
}


def make():
    nodes, edges = [], []
    for mod, genes in MODULES.items():
        kme = np.sort(RNG.uniform(0.55, 0.95, len(genes)))[::-1]
        for g, k in zip(genes, kme):
            nodes.append({"gene": g, "module": mod, "kME": round(float(k), 4)})
        for (i, a), (j, b) in combinations(enumerate(genes), 2):
            r = np.clip(kme[i] * kme[j] + RNG.normal(0, 0.05), -1, 1)
            edges.append({"gene1": a, "gene2": b, "weight": round(float(abs(r) ** POWER), 5), "module": mod})
    for a, b in [("STAT1", "CD14"), ("IRF7", "S100A9"), ("ISG15", "LYZ"), ("MX1", "FCN1")]:
        edges.append({"gene1": a, "gene2": b, "weight": round(float(RNG.uniform(0.03, 0.08)), 5), "module": "between"})
    nodes = pd.DataFrame(nodes)
    edges = pd.DataFrame(edges)
    conn = pd.concat([edges[["gene1", "weight"]].rename(columns={"gene1": "gene"}),
                      edges[["gene2", "weight"]].rename(columns={"gene2": "gene"})]).groupby("gene")["weight"].sum()
    nodes["connectivity"] = nodes["gene"].map(conn).round(4)
    return nodes, edges


def write(df, example, name):
    path = HERE / example / "input" / name
    path.parent.mkdir(parents=True, exist_ok=True)
    df.to_csv(path, index=False)


if __name__ == "__main__":
    nodes, edges = make()
    for ex in ("basic", "separate_modules", "connectivity_kk"):
        write(edges, ex, "edges.csv")
        write(nodes, ex, "nodes.csv")
    write(edges, "edges_only", "edges.csv")
    print(len(nodes), "genes", len(edges), "edges")
