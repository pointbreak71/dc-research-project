"""Charts for the final results report (outputs/final/*.png).

Run with the project venv:  .venv/bin/python scripts/plot_final.py
Static PNGs for a Word document, so light mode only; colours from the dataviz reference
palette (categorical slots in fixed order: blue, orange, aqua, yellow).
"""

import csv
from collections import defaultdict
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "outputs" / "final"
FIRM, FLEX, ENG, FC = "#257de0", "#f47230", "#00b894", "#f2a600"
INK, MUTED, GRID = "#191919", "#666666", "#e4e3de"


def rows(name):
    return list(csv.DictReader(open(OUT / name)))


def f(x):
    return float(x)


def style(ax, xlabel, ylabel):
    ax.set_xlabel(xlabel, fontsize=9, color=MUTED)
    ax.set_ylabel(ylabel, fontsize=9, color=MUTED)
    ax.grid(axis="y", color=GRID, lw=0.8)
    ax.set_axisbelow(True)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    for s in ("left", "bottom"):
        ax.spines[s].set_color(GRID)
    ax.tick_params(colors=MUTED, labelsize=8, length=0)


def save(fig, name):
    fig.tight_layout()
    fig.savefig(OUT / name, dpi=200, facecolor="white")
    plt.close(fig)
    print("wrote", OUT / name)


# ---------------------------------------------------------------- 1. prices: actual vs modelled
def fig_prices():
    hub = "HB_HUBAVG"
    actual = sorted((f(r[hub]) for r in csv.DictReader(open(ROOT / "data" / "ercot_dam_2025.csv"))), reverse=True)
    hrs = rows_data("hours.csv")
    pts = sorted(((f(r["lambda"]), f(r["w"])) for r in hrs), reverse=True)
    xs, ys, cum = [], [], 0.0
    for p, w in pts:
        xs += [cum, cum + w]
        ys += [p, p]
        cum += w
    fig, ax = plt.subplots(figsize=(7.0, 3.4))
    ax.plot(range(1, len(actual) + 1), actual, color=FIRM, lw=2, label="ERCOT 2025, all 8,760 hours")
    ax.plot(xs, ys, color=FLEX, lw=2, label="Model: 5 weeks, weighted")
    ax.set_yscale("symlog", linthresh=100)
    ax.set_yticks([0, 25, 50, 75, 100, 200, 500, 1000])
    ax.set_yticklabels(["0", "25", "50", "75", "100", "200", "500", "1,000"])
    ax.set_xlim(0, 8760)
    ax.legend(frameon=False, fontsize=8, labelcolor=INK)
    style(ax, "Hours of the year, ranked by price", "Day-ahead price, HB_HUBAVG (USD/MWh)")
    save(fig, "fig_prices.png")


def rows_data(name):
    return list(csv.DictReader(open(ROOT / "data" / name)))


# ---------------------------------------------------------------- 2. layer 1: K2 curve vs K1 lines
def fig_layer1():
    curve = sorted((f(r["curtail_h"]), f(r["profit"]) / 1e9) for r in rows("L1_K2_curve.csv"))
    k1 = {int(r["firm_year"]): f(r["profit"]) / 1e9 for r in rows("L1_K1_by_year.csv")}
    thr = {int(r["firm_year"]): f(r["X"]) for r in rows("L1_threshold_by_firm_year.csv")}
    fig, ax = plt.subplots(figsize=(7.0, 3.9))
    xs, ys = zip(*curve)
    ax.plot(xs, ys, color=FLEX, lw=2, label="Flexible (K2), connects year 1")
    xmax = 6000
    for y, p in k1.items():
        ax.axhline(p, color=FIRM, lw=1, ls=(0, (4, 3)), alpha=0.8)
        ax.text(xmax, p, f" firm, year {y}", va="center", ha="left", fontsize=7.5, color=INK)
        if thr[y] < xmax:
            ax.plot([thr[y]], [p], "o", ms=6, color=FIRM, mec="white", mew=1.5, zorder=3)
    ax.plot([], [], color=FIRM, lw=1, ls=(0, (4, 3)), label="Firm (K1) by connection year")
    ax.set_xlim(0, xmax)
    vis = [p for x, p in curve if x <= xmax] + list(k1.values())
    ax.set_ylim(min(vis) - 1, max(vis) + 1)
    ax.legend(frameon=False, fontsize=8, loc="lower left", labelcolor=INK)
    style(ax, "K2 curtailment (hours per year)", "Expected NPV profit (USD bn)")
    save(fig, "fig_layer1.png")


# ---------------------------------------------------------------- 3. thresholds: no plant vs plant
def fig_thresholds():
    t0 = {int(r["firm_year"]): f(r["X"]) for r in rows("L1_threshold_by_firm_year.csv")}
    t2 = defaultdict(dict)
    for r in rows("L2_threshold_by_firm_year.csv"):
        t2[r["K1_mode"]][int(r["firm_year"])] = f(r["X"])
    fig, ax = plt.subplots(figsize=(7.0, 3.6))
    series = [
        ("No onsite plant (layer 1)", t0, FIRM),
        ("Plant optimised; firm's plant held only until connection", t2["bridge"], FLEX),
    ]
    for label, t, c in series:
        ys = sorted(t.items())
        ax.plot([y for y, _ in ys], [min(v, 8760) for _, v in ys], color=c, lw=2, marker="o", ms=6,
                mec="white", mew=1.5, label=label)
    ax.set_yscale("log")
    ax.set_xticks(range(1, 7))
    ax.text(0.99, 0.03, "Plant owned for 15 years: firm never wins from year 2 on\n(flexible can build the same plant and pays lower grid charges)",
            transform=ax.transAxes, ha="right", va="bottom", fontsize=7.5, color=MUTED)
    ax.legend(frameon=False, fontsize=8, labelcolor=INK)
    style(ax, "Year the firm (K1) connection arrives", "Curtailment above which firm wins (h/yr, log)")
    save(fig, "fig_thresholds.png")


# ---------------------------------------------------------------- 4. flexible: plant vs curtailment
def fig_flex_plant():
    r = sorted(rows("L2_K2_curve.csv"), key=lambda x: f(x["curtail_h"]))
    r = [x for x in r if f(x["curtail_h"]) <= 3000]
    xs = [f(x["curtail_h"]) for x in r]
    e = [f(x["G_E"]) for x in r]
    fc = [f(x["G_F"]) for x in r]
    fig, ax = plt.subplots(figsize=(7.0, 3.4))
    ax.stackplot(xs, e, fc, colors=[ENG, FC], labels=["Reciprocating engines", "Fuel cells"], step="post",
                 edgecolor="white", linewidth=0.5)
    ax.set_xlim(0, 3000)
    ax.legend(frameon=False, fontsize=8, loc="upper left", labelcolor=INK)
    style(ax, "K2 curtailment (hours per year)", "Optimal onsite capacity (MW)")
    save(fig, "fig_flex_plant.png")


# ---------------------------------------------------------------- 5. firm: plant by connection year
def fig_firm_plant():
    r = rows("L2_firm_by_year.csv")
    fig, axes = plt.subplots(1, 2, figsize=(7.0, 3.3), sharey=True)
    for ax, mode, title in zip(axes, ("own", "bridge"), ("Owned for 15 years", "Held only until connection")):
        sub = sorted((x for x in r if x["mode"] == mode), key=lambda x: int(x["firm_year"]))
        yrs = [int(x["firm_year"]) for x in sub]
        e = [f(x["G_E"]) for x in sub]
        fc = [f(x["G_F"]) for x in sub]
        ax.bar(yrs, fc, width=0.6, color=FC, label="Fuel cells", edgecolor="white", linewidth=1)
        ax.bar(yrs, e, width=0.6, bottom=fc, color=ENG, label="Reciprocating engines", edgecolor="white", linewidth=1)
        ax.set_title(title, fontsize=9, color=INK)
        ax.set_xticks(yrs)
        style(ax, "Firm connection year", "Optimal onsite capacity (MW)" if mode == "own" else "")
    axes[0].legend(frameon=False, fontsize=8, loc="upper left", labelcolor=INK)
    save(fig, "fig_firm_plant.png")


# ---------------------------------------------------------------- 6. scenario analysis
def fig_scenarios():
    r = rows("L3_scenarios.csv")
    labels = [x["label"].split(" (")[0] for x in r]
    g0 = [(f(x["K2_G0"]) - f(x["K1_G0"])) / 1e9 for x in r]
    pl = [(f(x["K2"]) - max(f(x["K1_own"]), f(x["K1_bridge"]))) / 1e6 for x in r]
    fig, axes = plt.subplots(1, 2, figsize=(7.0, 3.0), sharey=True)
    ys = list(range(len(r)))
    for ax, vals, c, title, unit in ((axes[0], g0, FIRM, "No onsite plant", "USD bn"),
                                     (axes[1], pl, FLEX, "Onsite plant optimised", "USD m")):
        ax.barh(ys, vals, height=0.55, color=c)
        for y, v in zip(ys, vals):
            ax.text(v, y, f" {v:,.1f}" if unit == "USD bn" else f" {v:,.0f}", va="center", fontsize=7.5, color=INK)
        ax.set_title(title, fontsize=9, color=INK)
        ax.set_xlim(0, max(vals) * 1.25)
        style(ax, f"Flexible minus firm ({unit})", "")
        ax.grid(axis="y", visible=False)
        ax.grid(axis="x", color=GRID, lw=0.8)
    axes[0].set_yticks(ys)
    axes[0].set_yticklabels(labels)
    axes[0].invert_yaxis()
    save(fig, "fig_scenarios.png")


for fn in (fig_prices, fig_layer1, fig_thresholds, fig_flex_plant, fig_firm_plant, fig_scenarios):
    try:
        fn()
    except FileNotFoundError as e:
        print("skip", fn.__name__, "-", e)
