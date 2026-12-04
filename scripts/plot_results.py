"""Figures for Section 6 of final-project.docx. Every figure is drawn from a CSV in outputs/
(written by scripts/run_experiments.jl) and saved to outputs/figures/ (static PNGs, light mode;
categorical colours in the fixed order of the dataviz reference palette)."""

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
TCOL = {i: SLOTS[k] for k, (i, _) in enumerate(TECH)}
plt.rcParams.update({"font.family": "Arial", "font.size": 8})
FIRM, FLEX = SLOTS[0], SLOTS[1]


def rows(rel):
    with open(OUT / rel) as f:
        return list(csv.DictReader(f))


def f(x):
    return float(x)


def tf(x):
    return str(x).lower() == "true"


def style(ax, xlabel, ylabel):
    ax.set_xlabel(xlabel, fontsize=8.5, color=MUTED)
    ax.set_ylabel(ylabel, fontsize=8.5, color=MUTED)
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


# ------------------------------------------------------------------ 1. NPV of the four base runs
def fig_base():
    b = {r["label"]: r for r in rows("base/base.csv")}
    fig, ax = plt.subplots(figsize=(6.6, 2.9))
    groups = [("No generation", "Firm, no generation", "Flexible, no generation"),
              ("With generation", "Firm + generation", "Flexible + generation")]
    wdt = 0.36
    for g, (name, firm, flex) in enumerate(groups):
        for o, (lab, col) in enumerate(((firm, FIRM), (flex, FLEX))):
            v = f(b[lab]["npv"]) / 1e9
            x = g + (o - 0.5) * (wdt + 0.03)
            ax.bar(x, v, wdt, color=col, edgecolor="white", linewidth=1,
                   label=("Firm offer (grid from year 5)" if o == 0 else "Flexible offer (grid from year 1)") if g == 0 else None)
            ax.text(x, v + 0.3, f"{v:.1f}", ha="center", va="bottom", fontsize=7.5, color=INK)
    ax.set_xticks([0, 1])
    ax.set_xticklabels([g[0] for g in groups], fontsize=8, color=INK)
    ax.set_ylim(0, max(f(r["npv"]) for r in b.values()) / 1e9 * 1.18)
    ax.legend(frameon=False, fontsize=7.5, labelcolor=INK, loc="upper left", ncol=2)
    style(ax, "", "Expected NPV (USD bn)")
    save(fig, "fig1_base.png")


# ------------------------------------------------------------------ 2. NPV against curtailed hours
def fig_curtailment():
    cur = rows("sensitivity/curtailment_curve.csv")
    cross = {tf(r["generation"]): r for r in rows("sensitivity/curtailment_crossing.csv")}
    fig, ax = plt.subplots(figsize=(6.6, 3.2))
    for gen, ls, lab in ((False, "-", "no generation"), (True, (0, (4, 2)), "with generation")):
        pts = sorted((f(r["curtail_h"]), f(r["npv"]) / 1e9) for r in cur if tf(r["generation"]) == gen)
        ax.plot(*zip(*pts), color=FLEX, lw=2, ls=ls, label=f"Flexible, {lab}")
        ax.axhline(f(cross[gen]["firm_npv"]) / 1e9, color=FIRM, lw=2, ls=ls, label=f"Firm, {lab}")
        c = f(cross[gen]["crossing_h"])
        if 0 < c < 1e9:
            y = f(cross[gen]["firm_npv"]) / 1e9
            ax.plot([c], [y], "o", ms=7, color=INK, mec="white", mew=1.5, zorder=5)
            ax.annotate(f"{c:,.0f} h", (c, y), textcoords="offset points", xytext=(6, 6), fontsize=7.5, color=INK)
    # flexible without generation against firm with generation
    pts0 = sorted((f(r["curtail_h"]), f(r["npv"]) / 1e9) for r in cur if not tf(r["generation"]))
    fg = f(cross[True]["firm_npv"]) / 1e9
    for (x0, y0), (x1, y1) in zip(pts0[:-1], pts0[1:]):
        if y0 >= fg > y1:
            xc = x0 + (y0 - fg) / (y0 - y1) * (x1 - x0)
            ax.plot([xc], [fg], "o", ms=7, color=INK, mec="white", mew=1.5, zorder=5)
            ax.annotate(f"{xc:,.0f} h", (xc, fg), textcoords="offset points", xytext=(6, 7), fontsize=7.5, color=INK)
    ax.axvline(144.5, color=MUTED, lw=0.8, ls=":")
    ax.text(170, 13.0, "base case: 144 h", fontsize=7, color=MUTED)
    ax.set_xlim(0, 2200)
    ax.legend(frameon=False, fontsize=7, labelcolor=INK, loc="center right", bbox_to_anchor=(1.0, 0.36), ncol=2)
    style(ax, "Curtailed hours per year under the flexible offer", "Expected NPV (USD bn)")
    save(fig, "fig2_curtailment.png")


# ------------------------------------------------------------------ 3. NPV against the urgent share
def fig_urgent():
    ur = rows("sensitivity/urgent_share.csv")
    fig, ax = plt.subplots(figsize=(6.6, 3.2))
    for lab, col, ls in (("Firm, no generation", FIRM, "-"), ("Flexible, no generation", FLEX, "-"),
                         ("Firm + generation", FIRM, (0, (4, 2))), ("Flexible + generation", FLEX, (0, (4, 2)))):
        pts = sorted((100 * f(r["urgent_share"]), f(r["npv"]) / 1e9) for r in ur if r["label"] == lab)
        ax.plot(*zip(*pts), color=col, lw=2, ls=ls, marker="o", ms=4, mec="white", mew=1, label=lab)
    ax.axvline(60, color=MUTED, lw=0.8, ls=":")
    ax.set_xticks(range(0, 101, 10))
    ax.text(61, 9.5, "base case: 60%", fontsize=7, color=MUTED)
    ax.legend(frameon=False, fontsize=7, labelcolor=INK, loc="center right", bbox_to_anchor=(1.0, 0.42), ncol=2)
    style(ax, "Urgent share of work (%)", "Expected NPV (USD bn)")
    save(fig, "fig3_urgent.png")


# ------------------------------------------------------------------ 4. generation built across the sensitivities
def fig_generation():
    cur = sorted((r for r in rows("sensitivity/curtailment_curve.csv") if tf(r["generation"])), key=lambda r: f(r["curtail_h"]))
    ur = rows("sensitivity/urgent_share.csv")
    fig, axs = plt.subplots(1, 3, figsize=(7.0, 2.9), sharey=True, gridspec_kw={"width_ratios": [1.2, 1, 1]})
    used = [(i, n) for i, n in TECH if any(f(r[f"G_{i}"]) > 0.5 for r in cur + ur)]
    xs = [f(r["curtail_h"]) for r in cur]
    axs[0].stackplot(xs, *[[f(r[f"G_{i}"]) for r in cur] for i, _ in used], colors=[TCOL[i] for i, _ in used],
                     labels=[n for _, n in used], edgecolor="white", linewidth=0.5)
    axs[0].set_xlim(0, 2190)
    axs[0].set_title("Flexible offer, by curtailed hours", fontsize=8, color=INK)
    style(axs[0], "Curtailed hours per year", "Capacity built (MW)")
    for ax, lab, title in ((axs[1], "Flexible + generation", "Flexible offer, by urgent share"),
                           (axs[2], "Firm + generation", "Firm offer, by urgent share")):
        rr = sorted((r for r in ur if r["label"] == lab), key=lambda r: f(r["urgent_share"]))
        xs = [100 * f(r["urgent_share"]) for r in rr]
        bottom = [0.0] * len(rr)
        for i, _ in used:
            h = [f(r[f"G_{i}"]) for r in rr]
            ax.bar(xs, h, 7.0, bottom=bottom, color=TCOL[i], edgecolor="white", linewidth=0.8)
            bottom = [a + b for a, b in zip(bottom, h)]
        ax.set_xticks(range(0, 101, 20))
        ax.set_title(title, fontsize=8, color=INK)
        style(ax, "Urgent share (%)", "")
    fig.legend(*axs[0].get_legend_handles_labels(), frameon=False, fontsize=7, labelcolor=INK, loc="lower center",
               ncol=len(used), bbox_to_anchor=(0.5, -0.01))
    fig.tight_layout(rect=(0, 0.07, 1, 1))
    fig.savefig(FIG / "fig4_generation.png", dpi=220, facecolor="white")
    plt.close(fig)
    print("wrote", FIG / "fig4_generation.png")


for fn in (fig_base, fig_curtailment, fig_urgent, fig_generation):
    try:
        fn()
    except FileNotFoundError as e:
        print("skip", fn.__name__, "-", e)
