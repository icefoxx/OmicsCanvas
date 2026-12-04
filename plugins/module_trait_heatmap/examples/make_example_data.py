#!/usr/bin/env python3
"""Synthetic metacell eigengene + trait tables for the module_trait_heatmap examples.

80 metacells from four samples (two conditions) and six cell types. Each co-expression
module eigengene (named by colour, as co-expression network tools do) follows one trait plus
noise: turquoise ~ classical monocytes, blue ~ B cells, yellow ~ NK cells, green ~
macrophages, red ~ cDC2, brown ~ Mutant condition (an interferon-like response), black ~
metacell size (a technical module), grey = unassigned genes.

    python plugins/module_trait_heatmap/examples/make_example_data.py
"""
from pathlib import Path

import numpy as np
import pandas as pd
from math import lgamma

HERE = Path(__file__).resolve().parent
RNG = np.random.default_rng(20241206)

CELL_TYPES = ["Classical monocytes", "Non-classical monocytes", "Macrophages", "cDC2", "NK cells", "B cells"]
SAMPLES = {"Control_1": "Control", "Control_2": "Control", "Mutant_1": "Mutant", "Mutant_2": "Mutant"}
MODULE_DRIVER = {"turquoise": "Classical monocytes", "blue": "B cells", "yellow": "NK cells",
                 "green": "Macrophages", "red": "cDC2", "brown": "Mutant", "black": "size", "grey": None}


def make_metacells(n=80):
    sample = RNG.choice(list(SAMPLES), size=n)
    ct = RNG.choice(CELL_TYPES, size=n, p=[0.26, 0.14, 0.16, 0.12, 0.14, 0.18])
    size = np.clip(RNG.normal(20, 7, n).round(), 6, 45).astype(int)
    df = pd.DataFrame({"metacell": [f"{s}_mc{i + 1}" for i, s in enumerate(sample)], "sample": sample,
                       "condition": [SAMPLES[s] for s in sample], "cell_type": ct, "size": size,
                       "log10_umi": np.round(3.2 + 0.012 * size + RNG.normal(0, 0.08, n), 3)})
    for mod, drv in MODULE_DRIVER.items():
        if drv is None:
            sig = np.zeros(n)
        elif drv == "Mutant":
            sig = (df["condition"] == "Mutant").to_numpy() * 1.0 + 0.6 * (df["cell_type"] == "Classical monocytes")
        elif drv == "size":
            sig = (size - size.mean()) / size.std()
        else:
            sig = (ct == drv) * 1.0
        me = sig + RNG.normal(0, 0.55 if drv else 1.0, n)
        df[f"ME{mod}"] = np.round((me - me.mean()) / (me.std() * np.sqrt(n)), 5)  # eigengenes: unit length
    return df


def pearson(x, y):
    """Pearson r and two-sided p (t test, df = n - 2) without scipy."""
    x = np.asarray(x, float); y = np.asarray(y, float)
    r = float(np.corrcoef(x, y)[0, 1])
    df = len(x) - 2
    t2 = r * r * df / max(1e-300, 1 - r * r)
    z = df / (df + t2)  # p = I_z(df/2, 1/2), regularised incomplete beta
    a, b = df / 2, 0.5
    u = np.linspace(0, z, 200001)[1:]
    logc = lgamma(a + b) - lgamma(a) - lgamma(b)
    dens = np.exp(logc + (a - 1) * np.log(u) + (b - 1) * np.log1p(-u))
    return r, float(((dens[1:] + dens[:-1]) * np.diff(u)).sum() / 2)


def bh(p):
    p = np.asarray(p); n = len(p); o = np.argsort(p)
    q = np.minimum.accumulate((p[o] * n / np.arange(1, n + 1))[::-1])[::-1]
    out = np.empty(n); out[o] = np.minimum(q, 1)
    return out


def long_table(df, traits):
    rows = []
    mods = [c for c in df.columns if c.startswith("ME") and c != "MEgrey"]
    for m in mods:
        for t, v in traits.items():
            r, p = pearson(df[m], v)
            rows.append({"module": m[2:], "trait": t, "r": round(r, 4), "p_val": float(f"{p:.4g}")})
    out = pd.DataFrame(rows)
    out["p_val_adj"] = [float(f"{x:.4g}") for x in bh(out["p_val"].to_numpy())]
    return out


def write(df, example, name):
    path = HERE / example / "input" / name
    path.parent.mkdir(parents=True, exist_ok=True)
    df.to_csv(path, index=False)


if __name__ == "__main__":
    mc = make_metacells()
    for ex in ("basic", "r_and_p_values", "group_mean_z"):
        write(mc, ex, "metacell_eigengenes.csv")
    traits = {"Mutant vs Control": (mc["condition"] == "Mutant").astype(float), "Cells per metacell": mc["size"],
              **{ct: (mc["cell_type"] == ct).astype(float) for ct in CELL_TYPES}}
    write(long_table(mc, traits), "precomputed_long", "module_trait_correlations.csv")
    print(mc.shape)
