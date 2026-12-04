"""Figures for the results section. Every figure is drawn from a CSV in outputs/ (written by
scripts/run_experiments.jl) and saved to outputs/figures/.

Static PNGs for the Word report (light mode). Categorical colours in the fixed order of the
dataviz reference palette.
"""

import csv
from collections import defaultdict
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "outputs"
FIG = OUT / "figures"
FIG.mkdir(parents=True, exist_ok=True)
SLOTS = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"]
INK, MUTED, GRID = "#191919", "#666666", "#e4e3de"
TECH = [("E", "Reciprocating engines"), ("A", "Aeroderivative turbines"), ("S", "Industrial simple-cycle"),
        ("F", "Fuel cells"), ("C", "Combined cycle")]
plt.rcParams.update({"font.family": "Arial", "font.size": 8})


def rows(rel):
    with open(OUT / rel) as f:
        return list(csv.DictReader(f))


def f(x):
    return float(x)


def style(ax, xlabel, ylabel, ygrid=True):
    ax.set_xlabel(xlabel, fontsize=8.5, color=MUTED)
    ax.set_ylabel(ylabel, fontsize=8.5, color=MUTED)
    if ygrid:
        ax.grid(axis="y", color=GRID, lw=0.8)
    ax.set_axisbelow(True)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    for s in ("left", "bottom"):
        ax.spines[s].set_color(GRID)
    ax.tick_params(colors=MUTED, labelsize=7.5, length=0)


def save(fig, name):
    fig.tight_layout()
    fig.savefig(FIG / name, dpi=220, facecolor="white")
    plt.close(fig)
    print("wrote", FIG / name)


# ------------------------------------------------------------------ 1. NPV of each offer against curtailment hours
def fig_values():
    curve = sorted((f(r["curtail_h"]), f(r["K2_npv"]) / 1e9) for r in rows("breakeven/flexible_curve.csv"))
    gen = sorted((f(r["curtail_h"]), f(r["npv"]) / 1e9) for r in rows("generation/backup_by_curtailment.csv"))
    base = {(r["offer"], r["generation"]): f(r["npv"]) / 1e9 for r in rows("base/base.csv")}
    xmax = 2100
    fig, ax = plt.subplots(figsize=(7.0, 3.3))
    xs, ys = zip(*[p for p in curve if p[0] <= xmax])
    ax.plot(xs, ys, color=SLOTS[1], lw=2, label="Flexible, no generation")
    xs, ys = zip(*[p for p in gen if p[0] <= xmax])
    ax.plot(xs, ys, color=SLOTS[1], lw=2, ls=(0, (4, 2)), label="Flexible + generation (backup)")
    ax.axhline(base[("K1", "false")], color=SLOTS[0], lw=2, label="Firm (year 5), no generation")
    ax.axhline(base[("K1", "true")], color=SLOTS[0], lw=2, ls=(0, (4, 2)), label="Firm (year 5) + generation (bridge)")
    ax.axvline(144.5, color=MUTED, lw=0.8, ls=":")
    ax.set_xlim(0, xmax)
    ax.text(160, 15.0, "base case: 144 h", fontsize=7, color=MUTED)
    ax.legend(frameon=False, fontsize=7, labelcolor=INK, loc="center right")
    style(ax, "Curtailed hours per year under the flexible offer", "Expected NPV (USD bn)")
    save(fig, "fig1_values.png")


# ------------------------------------------------------------------ 2. break-even curve (+ urgent-share sensitivity)
def fig_breakeven():
    base = sorted((int(r["firm_year"]), f(r["breakeven_h"])) for r in rows("breakeven/breakeven.csv"))
    sens = defaultdict(list)
    for r in rows("sensitivity/breakeven_by_case.csv"):
        if r["group"] == "Urgent share" and "base" not in r["case"]:
            sens[r["case"]].append((int(r["firm_year"]), f(r["breakeven_h"])))
    fig, ax = plt.subplots(figsize=(7.0, 3.2))
    cols = {"40%": SLOTS[2], "50%": SLOTS[3], "70%": SLOTS[4], "80%": SLOTS[5]}
    for c in ("40%", "50%", "70%", "80%"):
        pts = sorted(sens[c])
        ax.plot([p[0] for p in pts], [max(1, min(p[1], 8760)) for p in pts], color=cols[c], lw=1.4, marker="o", ms=4,
                mec="white", mew=1, label=f"Urgent share {c}")
    ax.plot([p[0] for p in base], [max(1, min(p[1], 8760)) for p in base], color=SLOTS[0], lw=2.4, marker="o", ms=6,
            mec="white", mew=1.4, label="Base case (urgent share 60%)", zorder=4)
    for y, v in base:
        ax.annotate(f"{v:,.0f} h", (y, max(1, v)), textcoords="offset points", xytext=(0, 8), ha="center", fontsize=7, color=INK)
    ax.set_yscale("log")
    ax.set_xticks(range(1, 7))
    ax.set_xlim(0.7, 6.3)
    ax.text(0.01, 0.97, "Below a line, flexible service is worth more; above it, firm service is.",
            transform=ax.transAxes, ha="left", va="top", fontsize=7, color=MUTED)
    ax.legend(frameon=False, fontsize=7, labelcolor=INK, loc="lower right")
    style(ax, "Year the firm connection arrives", "Break-even curtailed hours per year (log)")
    save(fig, "fig2_breakeven.png")


# ------------------------------------------------------------------ 3. generation built: backup and bridge
def fig_generation():
    bk = sorted(rows("generation/backup_by_curtailment.csv"), key=lambda r: f(r["curtail_h"]))
    bk = [r for r in bk if f(r["curtail_h"]) <= 2100]
    br = sorted(rows("generation/bridge_by_firm_year.csv"), key=lambda r: int(r["firm_year"]))
    fig, (a1, a2) = plt.subplots(1, 2, figsize=(7.0, 3.0), gridspec_kw={"width_ratios": [1.25, 1]}, sharey=True)
    xs = [f(r["curtail_h"]) for r in bk]
    used = [(i, n) for i, n in TECH if any(f(r[f"G_{i}"]) > 0.5 for r in bk + br)]
    colors = {i: SLOTS[k] for k, (i, _) in enumerate(TECH)}
    a1.stackplot(xs, *[[f(r[f"G_{i}"]) for r in bk] for i, _ in used], colors=[colors[i] for i, _ in used],
                 labels=[n for _, n in used], edgecolor="white", linewidth=0.5)
    a1.set_xlim(0, 2050)
    a1.set_title("Flexible offer: backup by curtailed hours", fontsize=8.5, color=INK)
    style(a1, "Curtailed hours per year", "Capacity built (MW)")
    yrs = [int(r["firm_year"]) for r in br]
    bottom = [0.0] * len(br)
    for i, n in used:
        h = [f(r[f"G_{i}"]) for r in br]
        a2.bar(yrs, h, 0.62, bottom=bottom, color=colors[i], edgecolor="white", linewidth=1)
        bottom = [a + b for a, b in zip(bottom, h)]
    a2.set_xticks(yrs)
    a2.set_title("Firm offer: generation by connection year", fontsize=8.5, color=INK)
    style(a2, "Year the firm connection arrives", "")
    a1.legend(frameon=False, fontsize=7, labelcolor=INK, loc="upper left")
    save(fig, "fig3_generation.png")


for fn in (fig_values, fig_breakeven, fig_generation):
    try:
        fn()
    except FileNotFoundError as e:
        print("skip", fn.__name__, "-", e)
