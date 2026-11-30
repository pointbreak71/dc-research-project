"""Figures for the final report. Every figure is drawn from a CSV in outputs/ (written by
scripts/run_experiments.jl) and saved to outputs/figures/.

Static PNGs for a Word document (light mode). Categorical colours in the fixed order of the
dataviz reference palette: blue, orange, aqua, yellow, magenta, green.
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


# ------------------------------------------------------------------ 1. NPV breakdown by configuration
def fig_breakdown():
    br = rows("configs/npv_breakdown.csv")
    cfg = [r["config"] for r in rows("configs/config_table.csv")]
    comps = [
        ("Compute margin, net of penalties", lambda r: f(r["revenue"]) - f(r["overdue_penalty"]) - f(r["drop_penalty"]), 1),
        ("Grid energy", lambda r: f(r["grid_energy"]), -1),
        ("Grid charges (fixed + upfront)", lambda r: f(r["fixed_charges"]) + f(r["upfront"]), -1),
        ("Onsite plant capital and O&M", lambda r: f(r["plant_capital"]), -1),
        ("Onsite fuel and VOM", lambda r: f(r["fuel"]), -1),
    ]
    by = defaultdict(dict)
    for r in br:
        by[r["config"]][r["scenario"]] = r
    exp = {}
    for c in cfg:
        p = {s: f(r["p"]) for s, r in by[c].items()}
        exp[c] = {name: sum(p[s] * fn(by[c][s]) for s in p) for name, fn, _ in comps}
    low = {c: {name: fn(by[c]["S3"]) for name, fn, _ in comps} for c in cfg}

    fig, ax = plt.subplots(figsize=(7.0, 3.5))
    x = list(range(len(cfg)))
    wbar = 0.36
    for k, (vals, off, alpha, lab) in enumerate(((exp, -0.2, 1.0, "expected"), (low, 0.2, 0.55, "low demand (S3)"))):
        pos_bottom = [0.0] * len(cfg)
        neg_bottom = [0.0] * len(cfg)
        for ci, (name, _, sign) in enumerate(comps):
            h = [vals[c][name] / 1e9 for c in cfg]
            if sign > 0:
                ax.bar([xi + off for xi in x], h, wbar, bottom=pos_bottom, color=SLOTS[ci], alpha=alpha,
                       edgecolor="white", linewidth=0.6, label=name if k == 0 else None)
                pos_bottom = [a + b for a, b in zip(pos_bottom, h)]
            else:
                hn = [-v for v in h]
                ax.bar([xi + off for xi in x], hn, wbar, bottom=neg_bottom, color=SLOTS[ci], alpha=alpha,
                       edgecolor="white", linewidth=0.6, label=name if k == 0 else None)
                neg_bottom = [a + b for a, b in zip(neg_bottom, hn)]
        npv = [sum(vals[c][n] * s for n, _, s in comps) / 1e9 for c in cfg]
        ax.scatter([xi + off for xi in x], npv, s=14, color=INK, zorder=4, marker="o" if k == 0 else "D",
                   edgecolors="white", linewidths=0.8, label=f"NPV, {lab}")
    ax.axhline(0, color=MUTED, lw=0.8)
    ax.set_xticks(x)
    ax.set_xticklabels(cfg)
    ax.text(0.0, 1.02, "Left bar of each pair: expected over scenarios. Right (lighter): low-demand scenario S3.",
            transform=ax.transAxes, fontsize=7, color=MUTED)
    ax.legend(frameon=False, fontsize=6.8, ncol=3, loc="upper center", bbox_to_anchor=(0.5, -0.13), labelcolor=INK)
    style(ax, "", "NPV component (USD bn)")
    save(fig, "fig1_npv_breakdown.png")


# ------------------------------------------------------------------ 2. frontier: NPV vs interconnection wait
def fig_frontier():
    fr = rows("frontier/frontier.csv")
    cfg = {r["config"]: r for r in rows("configs/config_table.csv")}
    series = [
        ("Firm, no plant", "Firm, wait (no plant)"),
        ("Firm + bridge", "Firm + bridge (best technology)"),
        ("Firm + owned bridge", "Firm + owned bridge only"),
        ("Split, all plant roles", "Split firm + conditional firm"),
    ]
    fig, ax = plt.subplots(figsize=(7.0, 3.3))
    for k, (key, lab) in enumerate(series):
        pts = sorted((int(r["T_firm"]), f(r["npv"]) / 1e9, r) for r in fr if r["strategy"] == key)
        xs, ys = [p[0] for p in pts], [p[1] for p in pts]
        ax.plot(xs, ys, color=SLOTS[k], lw=2, marker="o", ms=5, mec="white", mew=1.2, label=lab)
        # mark where the chosen plant technology changes
        prev = None
        for T, v, r in pts:
            names = {"E": "engines", "F": "fuel cells", "A": "aeroderivatives", "C": "CCGT", "R": "rented"}
            techs = " + ".join(names[i] for i in "EFACR" if f(r[f"G_{i}_keep"]) + f(r[f"G_{i}_ret"]) > 0.5) or "none"
            if prev is not None and techs != prev:
                ax.annotate(techs, (T, v), textcoords="offset points", xytext=(4, -11 if k >= 2 else 6),
                            ha="left", fontsize=6.5, color=INK)
            prev = techs
    flex = f(cfg["C-All"]["best_K2"]) / 1e9      # flexible offer, all plant roles available
    isl = f(cfg["C-All"]["best_K0"]) / 1e9
    ax.axhline(flex, color=SLOTS[4], lw=1.6, ls=(0, (5, 3)), label="Flexible from year 1 (+ backup)")
    ax.axhline(isl, color=SLOTS[5], lw=1.6, ls=(0, (2, 2)), label="Islanded behind the meter")
    ax.set_xticks(range(1, 7))
    ax.legend(frameon=False, fontsize=7, labelcolor=INK, loc="lower left")
    style(ax, "Year the firm grid connection arrives (campus ready at start of year 1)", "Expected NPV (USD bn)")
    save(fig, "fig2_frontier.png")


# ------------------------------------------------------------------ 3. WTP for one year of acceleration
def fig_wtp():
    w = rows("frontier/wtp_acceleration.csv")
    series = [("Firm, no plant", "No bridge available"), ("Firm + bridge", "Bridge generation available")]
    fig, ax = plt.subplots(figsize=(7.0, 2.8))
    width = 0.38
    for k, (key, lab) in enumerate(series):
        pts = sorted((int(r["from_year"]), f(r["wtp"]) / 1e6) for r in w if r["strategy"] == key)
        xs = [p[0] + (k - 0.5) * width for p in pts]
        ax.bar(xs, [p[1] for p in pts], width * 0.92, color=SLOTS[k], label=lab)
        for x, (_, v) in zip(xs, pts):
            ax.text(x, v, f"{v:,.0f}", ha="center", va="bottom", fontsize=6.5, color=INK)
    years = sorted({int(r["from_year"]) for r in w})
    ax.set_xticks(years)
    ax.set_xticklabels([f"{y}→{y-1}" for y in years])
    ax.legend(frameon=False, fontsize=7, labelcolor=INK)
    style(ax, "Firm connection moved one year earlier (from year → to year)", "Max. willingness to pay (USD m)")
    save(fig, "fig3_wtp.png")


# ------------------------------------------------------------------ 4. sensitivity
def fig_sensitivity():
    s = rows("sensitivity/sensitivity.csv")
    base = {r["config"]: r for r in rows("configs/config_table.csv")}["C-All"]
    offers = [("K2", "Flexible (K2)"), ("K3", "Split (K3)"), ("K1", "Firm + plant (K1)"), ("K0", "Islanded (K0)")]
    labels = ["Base case"] + [f'{r["group"]}: {r["case"]}' for r in s]
    data = [base] + s
    fig, ax = plt.subplots(figsize=(7.0, 4.2))
    ys = list(range(len(data)))
    for k, (key, lab) in enumerate(offers):
        xs = []
        for r in data:
            best = max(f(r[f"best_{o}"]) for o, _ in offers if r[f"best_{o}"] not in ("", "NaN"))
            v = r[f"best_{key}"]
            xs.append((f(v) - best) / 1e6 if v not in ("", "NaN") else None)
        pts = [(x, y) for x, y in zip(xs, ys) if x is not None]
        ax.scatter([p[0] for p in pts], [p[1] for p in pts], s=26, color=SLOTS[[1, 3, 0, 5][k]], edgecolors="white",
                   linewidths=0.8, zorder=3, label=lab)
    ax.axvline(0, color=MUTED, lw=0.8)
    ax.set_yticks(ys)
    ax.set_yticklabels(labels, fontsize=7)
    ax.invert_yaxis()
    ax.set_xlim(-900, 40)
    ax.set_xticks(range(-800, 1, 200))
    ax.set_xticklabels([f"{v:,}" for v in range(-800, 1, 200)])
    ax.grid(axis="x", color=GRID, lw=0.8)
    ax.legend(frameon=False, fontsize=7, labelcolor=INK, loc="lower center", bbox_to_anchor=(0.5, 1.0), ncol=4)
    style(ax, "Expected NPV relative to the best option in that case (USD m; 0 = chosen)", "", ygrid=False)
    save(fig, "fig4_sensitivity.png")


# ------------------------------------------------------------------ A1. prices: actual vs modelled
def fig_prices():
    actual = sorted((f(r["HB_HUBAVG"]) for r in csv.DictReader(open(ROOT / "data" / "ercot_dam_2025.csv"))), reverse=True)
    hrs = list(csv.DictReader(open(ROOT / "data" / "hours.csv")))
    pts = sorted(((f(r["lambda"]), f(r["w"])) for r in hrs), reverse=True)
    xs, ys, cum = [], [], 0.0
    for p, w in pts:
        xs += [cum, cum + w]
        ys += [p, p]
        cum += w
    fig, ax = plt.subplots(figsize=(7.0, 2.8))
    ax.plot(range(1, len(actual) + 1), actual, color=SLOTS[0], lw=2, label="ERCOT 2025, all 8,760 hours (HB_HUBAVG)")
    ax.plot(xs, ys, color=SLOTS[1], lw=2, label="Model: 5 representative weeks, weighted")
    ax.set_yscale("symlog", linthresh=100)
    ax.set_yticks([0, 25, 50, 75, 100, 200, 500, 1000])
    ax.set_yticklabels(["0", "25", "50", "75", "100", "200", "500", "1,000"])
    ax.set_xlim(0, 8760)
    ax.legend(frameon=False, fontsize=7, labelcolor=INK)
    style(ax, "Hours of the year, ranked by price", "Day-ahead price (USD/MWh)")
    save(fig, "figA1_prices.png")


for fn in (fig_breakdown, fig_frontier, fig_wtp, fig_sensitivity, fig_prices):
    try:
        fn()
    except FileNotFoundError as e:
        print("skip", fn.__name__, "-", e)
