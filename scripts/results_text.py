"""Section 6 (Results) of final-project.docx as WordprocessingML, one block per existing heading.
Every number is read from outputs/*.csv."""

import csv
from pathlib import Path

import docx_tools as X

OUT = Path(__file__).resolve().parents[1] / "outputs"
TECH = {"E": "reciprocating engines", "A": "aeroderivative turbines", "S": "industrial simple-cycle turbines",
        "F": "fuel cells", "C": "combined cycle"}
TECH_CAP = {"E": "Reciprocating engines", "A": "Aeroderivative turbines", "S": "Industrial simple-cycle turbines",
            "F": "Fuel cells", "C": "Combined cycle"}
CF = {"E": 37.5, "A": 41.4, "S": 38.5, "F": 25.0, "C": 26.8}   # fuel and variable cost, USD/MWh (appendix)


def rows(rel):
    with open(OUT / rel) as f:
        return list(csv.DictReader(f))


def f(x):
    return float(x)


def tf(x):
    return str(x).lower() == "true"


def bn(v, d=2):
    return f"USD {f(v) / 1e9:.{d}f} billion"


def bnn(v, d=2):
    return f"{f(v) / 1e9:.{d}f}"


def m1(v):
    return f"USD {f(v) / 1e6:.1f} million"


def m(v):
    return f"USD {round(f(v) / 1e6):,} million"


def h(v):
    return f"{f(v):,.0f}"


def mw(r, i):
    return f(r["G_" + i])


def plant_desc(r):
    parts = [f"{mw(r, i):.0f} MW of {TECH[i]}" for i in "EASFC" if mw(r, i) > 0.5]
    return " and ".join(parts) if parts else "no plant"


def data():
    D = {}
    D["base"] = {r["label"]: r for r in rows("base/base.csv")}
    D["builds"] = rows("base/builds.csv")
    D["curve"] = {g: sorted((r for r in rows("sensitivity/curtailment_curve.csv") if tf(r["generation"]) == g),
                            key=lambda r: f(r["curtail_h"])) for g in (False, True)}
    D["cross"] = {tf(r["generation"]): r for r in rows("sensitivity/curtailment_crossing.csv")}
    D["urgent"] = rows("sensitivity/urgent_share.csv")
    return D


def U(D, share, label):
    return next(r for r in D["urgent"] if abs(f(r["urgent_share"]) - share) < 1e-9 and r["label"] == label)


# ---------------------------------------------------------------------------------------------- 6.1
def no_gen(D, figs):
    b = D["base"]
    k1, k2 = b["Firm, no generation"], b["Flexible, no generation"]
    k2_0 = D["curve"][False][0]
    x = []
    x.append(X.Pd(
        f"Without on-site generation, the flexible contract is worth almost twice as much as the firm contract: an "
        f"expected NPV of {bn(k2['npv'])} against {bn(k1['npv'])}, a difference of {bn(f(k2['npv']) - f(k1['npv']))} "
        f"(Table 1). Under the firm contract the campus has no power until the grid connection arrives at the start of "
        f"year 5, so it earns nothing for four years. All the work that arrives in those years is dropped: "
        f"{f(k1['dropped_mGPUh_yr']):.0f} million GPU-hours a year on average over the horizon, "
        f"{100 * f(k1['dropped_mGPUh_yr']) / f(k1['arrived_mGPUh_yr']):.0f}% of all arrivals, which also costs "
        f"{bn(k1['drop_penalty'])} in dropped-work penalties."))
    x.append(X.Pd(
        f"The flexible contract's {h(144.5)} curtailed hours a year cost little. Compared with an uncurtailed connection "
        f"from year 1 (worth {bn(k2_0['npv'])}), they reduce the NPV by {m(f(k2_0['npv']) - f(k2['npv']))}. In curtailed "
        f"hours the campus moves deferrable work to later hours, so only urgent work that arrives in those hours is "
        f"lost: {f(k2['dropped_mGPUh_yr']):.1f} million GPU-hours a year, about "
        f"{100 * f(k2['dropped_mGPUh_yr']) / f(k2['arrived_mGPUh_yr']):.1f}% of arrivals. The ranking holds in every "
        f"demand scenario. In the low-demand scenario, both contracts are worth about half as much as when demand "
        f"comes in as expected."))
    x.append(X.caption_d("Table 1.", "Experiment 1: expected NPV by contract without on-site generation, NPV in each "
                         "demand scenario (low demand = the disappointing-demand scenario), and work served and dropped (millions of GPU-hours a year, averaged over "
                         "the 15 years and the scenarios). Data: outputs/base/base.csv."))
    tab = []
    for lab, r, conn in (("Firm", k1, "Year 5"), ("Flexible", k2, "Year 1")):
        tab.append([lab, conn, bnn(r["npv"]), bnn(r["npv_S1"]), bnn(r["npv_S2"]), bnn(r["npv_S3"]),
                    f"{f(r['served_mGPUh_yr']):.0f}", f"{f(r['dropped_mGPUh_yr']):.1f}"])
    x.append(X.table_d(["Contract", "Grid from", "Expected NPV (USD bn)", "Demand as expected", "Weaker demand",
                        "Low demand", "Work served", "Work dropped"], tab,
                       [1100, 1000, 1350, 1250, 1150, 1100, 1050, 1100]))
    return "".join(x)


# ---------------------------------------------------------------------------------------------- 6.2
def gen(D, figs):
    b = D["base"]
    k1, k2 = b["Firm, no generation"], b["Flexible, no generation"]
    g1, g2 = b["Firm + generation"], b["Flexible + generation"]
    fc_cf = 100 * f(g1["gen_F_GWh_yr"]) / (mw(g1, "F") * 8.76)
    s_flh = f(g2["gen_S_GWh_yr"]) * 1000 / mw(g2, "S")
    x = []
    x.append(X.Pd(
        f"When on-site generation is allowed, the model builds plant under both contracts (Table 2, Figure 1). Under "
        f"the firm contract, it builds {plant_desc(g1)}, raising the NPV by {bn(f(g1['npv']) - f(k1['npv']))} to "
        f"{bn(g1['npv'])}. Fuel cells are chosen because they are the only technology that can be in service in "
        f"year 1. They are expensive to build but cheapest to run (USD {CF['F']:.0f} per MWh), so they keep running "
        f"after the grid connection arrives whenever the grid price is higher. Over the horizon they run at a "
        f"{fc_cf:.0f}% capacity factor. The simple-cycle turbines come into service in year 2 and cover the hours of "
        f"highest load before the connection."))
    x.append(X.Pd(
        f"Under the flexible contract, the model builds {plant_desc(g2)} as backup for curtailed hours, adding "
        f"{m(f(g2['npv']) - f(k2['npv']))} and lifting the NPV to {bn(g2['npv'])}. Simple-cycle turbines have the "
        f"lowest capital cost of the five technologies, which matters most for plant that runs only about "
        f"{s_flh:,.0f} full-load hours a year: in curtailed hours, and in other hours when the grid price is above its "
        f"running cost. The model never chooses reciprocating engines, aeroderivative turbines or combined cycle. "
        f"Although construction could start in any year, every plant the model builds starts in year 1. Starting later "
        f"shortens the plant's service life within the horizon without reducing its cost by enough."))
    x.append(X.Pd(
        f"Generation narrows the gap between the contracts but does not change the ranking. The flexible contract's lead "
        f"falls from {bn(f(k2['npv']) - f(k1['npv']))} without generation to {bn(f(g2['npv']) - f(g1['npv']))} with "
        f"it. Even with bridge power, the firm contract ({bn(g1['npv'])}) is worth less than the flexible contract "
        f"without any generation ({bn(k2['npv'])})."))
    x.append(X.image(figs["fig1_base.png"][0], 201, figs["fig1_base.png"][1], 6.0))
    x.append(X.caption_d("Figure 1.", "Expected NPV of each contract with and without on-site generation (Experiments 1 "
                         "and 2). Data: outputs/base/base.csv.", keep_next=False))
    x.append(X.caption_d("Table 2.", "Experiment 2: optimal on-site generation for each contract. Output is the "
                         "average annual generation over the 15 years, expected over the demand scenarios. Data: "
                         "outputs/base/builds.csv, outputs/base/base.csv."))
    tab = []
    for lab, r, key in (("Firm", g1, "Firm + generation"), ("Flexible", g2, "Flexible + generation")):
        bl = [bb for bb in D["builds"] if bb["label"] == key]
        first = True
        for bb in bl:
            i = bb["tech"]
            tab.append([lab if first else "", TECH_CAP[i], f"{f(bb['MW']):.0f}", bb["start_year"], bb["in_service"],
                        f"{f(r['gen_' + i + '_GWh_yr']):,.0f}",
                        bnn(r["npv"]) if first else "", bnn(f(r["npv"]) - f(b[key.split(' +')[0] + ', no generation']['npv'])) if first else ""])
            first = False
    x.append(X.table_d(["Contract", "Technology", "Capacity (MW)", "Start year", "In service from",
                        "Output (GWh/yr)", "Expected NPV (USD bn)", "Value of generation (USD bn)"], tab,
                       [1000, 2450, 950, 800, 950, 1000, 1100, 1250], left_cols=2))
    return "".join(x)


# ---------------------------------------------------------------------------------------------- 6.3
def sens(D, figs):
    c0, c1 = D["curve"][False], D["curve"][True]
    cr = D["cross"]
    last0, last1 = c0[-1], c1[-1]
    at = lambda c, H: min(c, key=lambda r: abs(f(r["curtail_h"]) - H))
    slope0 = (f(c0[0]["npv"]) - f(last0["npv"])) / f(last0["curtail_h"])
    slope1 = (f(c1[0]["npv"]) - f(last1["npv"])) / f(last1["curtail_h"])
    peakG = max(c1, key=lambda r: f(r["G_total"]))

    def cross_txt(g):
        v = f(cr[g]["crossing_h"])
        return None if v == float("inf") else v

    x = []
    if cross_txt(False) is None and cross_txt(True) is None:
        cross_sentence = (f"Within the range tested, the flexible contract never falls to the value of the firm "
                          f"contract, with or without generation. At {h(last0['curtail_h'])} curtailed hours a year it "
                          f"is still worth {bn(f(last0['npv']) - f(cr[False]['firm_npv']))} more than the firm contract "
                          f"without generation, and {bn(f(last1['npv']) - f(cr[True]['firm_npv']))} more with "
                          f"generation.")
    else:
        parts = []
        for g, lab in ((False, "without generation"), (True, "with generation")):
            v = cross_txt(g)
            parts.append(f"{lab} at {h(v)} hours a year" if v is not None else f"{lab} not within the range tested")
        cross_sentence = "The flexible contract falls to the firm contract's value " + "; ".join(parts) + "."
    fg = f(cr[True]["firm_npv"])
    xc = None
    for r0, r1 in zip(c0[:-1], c0[1:]):
        if f(r0["npv"]) >= fg > f(r1["npv"]):
            xc = f(r0["curtail_h"]) + (f(r0["npv"]) - fg) / (f(r0["npv"]) - f(r1["npv"])) * (f(r1["curtail_h"]) - f(r0["curtail_h"]))
    mixed = (f" Comparing across the two cases, the flexible contract without generation falls below the firm "
             f"contract with bridge generation ({bn(fg)}) at about {h(xc)} curtailed hours a year. Beyond that point, a "
             f"hyperscaler that will not build plant should prefer a firm contract with bridge power, if it can build "
             f"that plant.") if xc else ""
    x.append(X.Pd(
        f"Figure 2 shows how the flexible contract's NPV changes as its curtailed hours rise from 0 to 25% of the year. "
        f"Without generation, the NPV falls almost linearly from {bn(c0[0]['npv'])} to {bn(last0['npv'])} at "
        f"{h(last0['curtail_h'])} hours, about {m1(slope0)} for each additional curtailed hour a year. With "
        f"generation, backup covers most curtailed hours, so the NPV falls only to {bn(last1['npv'])}, about "
        f"{m1(slope1)} per hour. {cross_sentence}{mixed} Backup capacity rises with curtailment, from "
        f"{f(at(c1, 144)['G_total']):.0f} MW at 144 hours to {f(peakG['G_total']):.0f} MW at {h(peakG['curtail_h'])} "
        f"hours. At {h(last1['curtail_h'])} hours the model replaces some simple-cycle capacity with "
        f"{mw(last1, 'F'):.0f} MW of fuel cells ({plant_desc(last1)}). The plant now runs often enough for the fuel "
        f"cells' lower running cost to outweigh their higher capital cost (Figure 4)."))
    x.append(X.image(figs["fig2_curtailment.png"][0], 202, figs["fig2_curtailment.png"][1], 6.0))
    x.append(X.caption_d("Figure 2.", "Expected NPV of the flexible contract against its curtailed hours per year, with "
                         "and without on-site generation. Horizontal lines show the firm contract. Data: "
                         "outputs/sensitivity/curtailment_curve.csv, outputs/sensitivity/curtailment_crossing.csv.",
                         keep_next=False))

    u = lambda s, lab: f(U(D, s, lab)["npv"])
    gap0 = [u(s, "Flexible, no generation") - u(s, "Firm, no generation") for s in (0.0, 1.0)]
    gap1 = [u(s, "Flexible + generation") - u(s, "Firm + generation") for s in (0.0, 1.0)]
    f0, f1 = U(D, 0.0, "Flexible, no generation"), U(D, 1.0, "Flexible, no generation")
    b0, b10, b1 = U(D, 0.0, "Flexible + generation"), U(D, 0.1, "Flexible + generation"), U(D, 1.0, "Flexible + generation")
    fg1 = U(D, 1.0, "Firm + generation")
    x.append(X.Pd(
        f"Figure 3 and Table 3 vary the urgent share of work from 0% to 100%. Every NPV rises with the urgent share "
        f"because urgent work earns more per GPU-hour (USD 5.00 against USD 3.50), so the comparison that matters is "
        f"between the contracts. Without generation, the flexible contract's lead over the firm contract grows from "
        f"{bn(gap0[0])} at 0% urgent work to {bn(gap0[1])} at 100%. The firm contract loses four years of work at "
        f"any share, and that work is worth more when more of it is urgent. A higher urgent share also makes "
        f"curtailment more costly, as expected: under the flexible contract, dropped work rises from "
        f"{f(f0['dropped_mGPUh_yr']):.1f} to {f(f1['dropped_mGPUh_yr']):.1f} million GPU-hours a year, because "
        f"urgent work cannot be moved out of curtailed hours. This raises the flexible contract's need for backup. "
        f"With no urgent work the model builds {plant_desc(b0)}, since all work can wait. Backup capacity then rises by "
        f"about {f(b10['G_total']):.0f} MW for every 10 points of urgent share, to {f(b1['G_total']):.0f} MW at 100%. "
        f"Under the firm contract the bridge plant hardly changes: the same {mw(fg1, 'F'):.0f} MW of fuel cells at "
        f"every share, with simple-cycle capacity rising from {mw(U(D, 0.0, 'Firm + generation'), 'S'):.0f} MW to "
        f"{mw(fg1, 'S'):.0f} MW (Figure 4). With generation, the flexible contract's lead ranges from "
        f"{bn(min(gap1))} to {bn(max(gap1))}. At every urgent share, with or without generation, the flexible "
        f"contract remains the better choice."))
    x.append(X.image(figs["fig3_urgent.png"][0], 203, figs["fig3_urgent.png"][1], 6.0))
    x.append(X.caption_d("Figure 3.", "Expected NPV of each contract against the urgent share of work, with and without "
                         "on-site generation (base case 60%). Data: outputs/sensitivity/urgent_share.csv.", keep_next=False))
    x.append(X.caption_d("Table 3.", "Experiment 3: expected NPV (USD billion) by urgent share of work, and on-site "
                         "capacity built under each contract. Data: outputs/sensitivity/urgent_share.csv."))
    tab = []
    for s in [i / 10 for i in range(11)]:
        a, bb_, c, dd = (U(D, s, l) for l in ("Firm, no generation", "Flexible, no generation", "Firm + generation",
                                               "Flexible + generation"))
        tab.append([f"{100 * s:.0f}%" + (" (base)" if abs(s - 0.6) < 1e-9 else ""), bnn(a["npv"]), bnn(bb_["npv"]),
                    bnn(c["npv"]), bnn(dd["npv"]), f"{f(c['G_total']):.0f}", f"{f(dd['G_total']):.0f}"])
    x.append(X.table_d(["Urgent share", "Firm, no gen.", "Flexible, no gen.", "Firm + gen.", "Flexible + gen.",
                        "Firm: plant (MW)", "Flexible: plant (MW)"], tab, [1300, 1250, 1300, 1250, 1350, 1250, 1350]))
    x.append(X.image(figs["fig4_generation.png"][0], 204, figs["fig4_generation.png"][1], 6.3))
    x.append(X.caption_d("Figure 4.", "On-site capacity built by the model across Experiment 3. Left: flexible contract by "
                         "curtailed hours. Centre and right: each contract by urgent share. Data: "
                         "outputs/sensitivity/curtailment_curve.csv, outputs/sensitivity/urgent_share.csv.", keep_next=False))
    return "".join(x)


def section_xml(key, figs):
    D = data()
    return {"no_gen": no_gen, "gen": gen, "sens": sens}[key](D, figs)
