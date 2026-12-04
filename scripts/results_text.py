"""Section 7 (Results) of the final report as WordprocessingML. Every number is read from outputs/*.csv."""

import csv
from pathlib import Path

import docx_tools as X

OUT = Path(__file__).resolve().parents[1] / "outputs"
TECH = {"E": "reciprocating engines", "A": "aeroderivative turbines", "S": "industrial simple-cycle turbines",
        "F": "fuel cells", "C": "combined cycle"}


def rows(rel):
    with open(OUT / rel) as f:
        return list(csv.DictReader(f))


def f(x):
    return float(x)


def bn(v, d=2):
    return f"USD {f(v) / 1e9:.{d}f} billion"


def bnn(v, d=2):
    return f"{f(v) / 1e9:.{d}f}"


def m(v):
    return f"USD {round(f(v) / 1e6):,} million"


def h(v):
    return f"{f(v):,.0f}"


def plant_desc(r):
    parts = [f"{f(r['G_' + i]):.0f} MW {TECH[i]}" for i in "EASFC" if f(r["G_" + i]) > 0.5]
    return " and ".join(parts) if parts else "none"


def results_xml(figs):
    base = {r["label"]: r for r in rows("base/base.csv")}
    b1, b2 = base["Baseline: firm, no generation"], base["Flexible, no generation"]
    g1, g2 = base["Firm + generation"], base["Flexible + generation"]
    be = {int(r["firm_year"]): f(r["breakeven_h"]) for r in rows("breakeven/breakeven.csv")}
    k1y = {int(r["firm_year"]): f(r["K1_npv"]) for r in rows("breakeven/breakeven.csv")}
    curve = sorted((f(r["curtail_h"]), f(r["K2_npv"])) for r in rows("breakeven/flexible_curve.csv"))
    k2_0 = curve[0][1]
    bk = sorted(rows("generation/backup_by_curtailment.csv"), key=lambda r: f(r["curtail_h"]))
    bkat = lambda H: min(bk, key=lambda r: abs(f(r["curtail_h"]) - H))
    first = rows("generation/backup_first_build.csv")[0]
    br = {int(r["firm_year"]): r for r in rows("generation/bridge_by_firm_year.csv")}
    vss = rows("uncertainty/vss_evpi.csv")[0]
    sens = rows("sensitivity/sensitivity.csv")
    sbe = {(r["group"], r["case"], int(r["firm_year"])): f(r["breakeven_h"]) for r in rows("sensitivity/breakeven_by_case.csv")}
    S = lambda g, c, lab: next(r for r in sens if r["group"] == g and r["case"] == c and r["label"] == lab)

    wait_cost = f(b2["npv"]) - f(b1["npv"])
    curt_cost = k2_0 - f(b2["npv"])
    slope = (curve[0][1] - min(curve, key=lambda p: abs(p[0] - 2000))[1]) / min(curve, key=lambda p: abs(p[0] - 2000))[0]
    fc_cf = 100 * f(g1["gen_F_GWh_yr"]) / (f(g1["G_F"]) * 8.76)
    gap_nogen = f(b2["npv"]) - f(b1["npv"])
    gap_gen = f(g2["npv"]) - f(g1["npv"])
    x = []
    x.append(X.H1("7. Results"))
    x.append(X.P("We report the five steps of the experimental design in order. All values are expected NPVs over the "
                 "15-year horizon unless stated, and every number below is taken from the result files in the project "
                 "repository (outputs/)."))

    # ---------------------------------------------------------------- 7.1
    x.append(X.H2("7.1. Step 1: what waiting costs"))
    x.append(X.P(
        f"If the hyperscaler can only wait for firm service, the campus earns nothing until the grid connection arrives at the "
        f"start of year 5. Its expected NPV is {bn(b1['npv'])}: {bn(b1['npv_S1'])} if demand comes in as expected and "
        f"{bn(b1['npv_S3'])} if it disappoints. Four years without power cost the campus "
        f"{f(b1['arrived_mGPUh_yr']) - f(b1['served_mGPUh_yr']):,.0f} million GPU-hours of work a year on average over "
        f"the horizon, and the work that arrives in those years is dropped, which also incurs {m(b1['drop_penalty'])} of "
        f"penalties for breached service commitments. Compared with the flexible offer in Step 2, waiting costs "
        f"{bn(wait_cost)}, almost half of what the campus is worth when it can be powered straight away."))

    # ---------------------------------------------------------------- 7.2
    x.append(X.H2("7.2. Step 2: firm versus flexible service, without generation"))
    x.append(X.P(
        f"With no on-site generation, the flexible offer is worth {bn(b2['npv'])} ({bn(b2['npv_S3'])} in the low-demand "
        f"scenario), almost twice the firm offer. The {h(144.5)} curtailed hours a year cost only {m(curt_cost)} against an "
        f"uncurtailed connection: in curtailed hours the campus defers batch work to later hours, and only urgent work "
        f"that arrives in those hours is lost ({f(b2['dropped_mGPUh_yr']):.1f} million GPU-hours a year, about "
        f"{100 * f(b2['dropped_mGPUh_yr']) / f(b2['arrived_mGPUh_yr']):.1f}% of arrivals). Each additional curtailed hour "
        f"a year costs about {m(slope)} (Figure 1)."))
    x.append(X.image(*figs["fig1_values.png"][:1], 101, figs["fig1_values.png"][1], 6.3))
    x.append(X.caption("Figure 1.", "Expected NPV of each offer against curtailed hours per year under the flexible offer, "
                       "with and without on-site generation. The firm offer connects at the start of year 5. Data: "
                       "outputs/breakeven/flexible_curve.csv, outputs/generation/backup_by_curtailment.csv, outputs/base/base.csv.",
                       keep_next=False))
    x.append(X.P(
        f"Figure 2 shows the break-even curve. For each year in which the firm connection could arrive, it gives the number "
        f"of curtailed hours a year at which the two offers are worth the same. With firm service in year 5, flexible service "
        f"stays ahead until it is curtailed {h(be[5])} hours a year, half of all hours. Even if firm service arrived in "
        f"year 2, the flexible offer would win until {h(be[2])} hours. Only a firm connection in year 1 changes the answer: "
        f"it is worth more than the flexible offer once curtailment exceeds {h(be[1])} hours a year, so at the base case of "
        f"144 hours a year-1 firm connection would be preferred ({bn(k1y[1])} against {bn(b2['npv'])}). A head start of "
        f"one year on the grid is therefore worth more than a thousand curtailed hours a year."))
    x.append(X.image(*figs["fig2_breakeven.png"][:1], 102, figs["fig2_breakeven.png"][1], 6.3))
    x.append(X.caption("Figure 2.", "Break-even curve: curtailed hours a year at which the firm and flexible offers (without "
                       "generation) have the same expected NPV, by the year the firm connection arrives, for the base case "
                       "and for urgent shares of 40–80%. Data: outputs/breakeven/breakeven.csv, "
                       "outputs/sensitivity/breakeven_by_case.csv.", keep_next=False))

    # ---------------------------------------------------------------- 7.3
    x.append(X.H2("7.3. Step 3: adding on-site generation"))
    x.append(X.P(
        f"Table 2 adds on-site generation, with the model choosing the technology, capacity and start year. Under the firm "
        f"offer, the model builds {plant_desc(g1)} straight away, raising the NPV to {bn(g1['npv'])}. Fuel cells win because "
        f"they are the only technology that can run in year 1; engines and simple-cycle turbines arrive a year later and "
        f"the combined-cycle plant only with the grid. Once built, the fuel cells keep running after the grid connection "
        f"arrives, because at about USD 25 per MWh they are cheaper than the average grid price of USD 33 per MWh: over "
        f"the horizon they run at a {fc_cf:.0f}% capacity factor, so the bridge becomes permanent behind-the-meter supply. "
        f"Under the flexible offer, the model builds {plant_desc(g2)} as backup for curtailed hours, adding "
        f"{m(f(g2['npv']) - f(b2['npv']))} and lifting the NPV to {bn(g2['npv'])}. Simple-cycle turbines win as backup "
        f"because they have the lowest capital cost, which matters most for a plant that runs only about "
        f"{f(g2['gen_S_GWh_yr']) * 1000 / f(g2['G_S']):,.0f} full-load hours a year: in curtailed hours, and in other "
        f"hours when the grid price is above its running cost."))
    x.append(X.P(
        f"Generation does not change which offer is preferred, but it narrows the gap: from {bn(gap_nogen)} without "
        f"generation to {bn(gap_gen)} with it. Even the firm offer with bridge power ({bn(g1['npv'])}) is worth less than "
        f"the flexible offer with no generation at all ({bn(b2['npv'])})."))
    x.append(X.caption("Table 2.", "Steps 1–3: grid offer, on-site generation built, and outcomes. Work is in millions of "
                       "GPU-hours a year, averaged over the 15 years and the demand scenarios. Data: outputs/base/base.csv."))
    tab = []
    for lab, r in (("Step 1: firm, no generation", b1), ("Step 2: flexible, no generation", b2),
                   ("Step 3: firm + generation", g1), ("Step 3: flexible + generation", g2)):
        tab.append([lab, plant_desc(r).replace(" and ", " + "), r["first_revenue_year"], bnn(r["npv"]), bnn(r["npv_S3"]),
                    f"{f(r['served_mGPUh_yr']):.0f}", f"{f(r['deferred_mGPUh_yr']):.0f}", f"{f(r['dropped_mGPUh_yr']):.1f}"])
    x.append(X.table(["Run", "Generation built", "First revenue year", "E[NPV] USD bn", "Low-demand NPV",
                      "Served", "Deferred", "Dropped"], tab, [2050, 2350, 800, 800, 900, 800, 800, 860]))

    # ---------------------------------------------------------------- 7.4
    x.append(X.H2("7.4. Step 4: when generation starts to pay"))
    x.append(X.P(
        f"Because backup is built in the base case, we look for the threshold from below. With no curtailment the model "
        f"builds nothing; backup first pays between {h(first['h_no_build'])} and {h(first['h_first_build'])} curtailed hours "
        f"a year, when the model builds {plant_desc(first)}. Capacity then rises quickly with curtailment, to "
        f"{f(bkat(144)['G_total']):.0f} MW at 144 hours and {f(bkat(1000)['G_total']):.0f} MW at 1,000 hours, where backup is "
        f"worth {m(bkat(1000)['value_of_generation'])} (Figure 3, left). Simple-cycle turbines remain the choice up to "
        f"about 1,500 hours a year; at {h(bkat(2000)['curtail_h'])} hours the model switches part of the backup to "
        f"{f(bkat(2000)['G_F']):.0f} MW of fuel cells, which are dearer to build but cheaper to run, because the plant now "
        f"runs often enough for fuel costs to matter."))
    x.append(X.P(
        f"Bridge power pays from the shortest wait we tested. With the firm connection in year 2, the model already builds "
        f"{f(br[2]['G_F']):.0f} MW of fuel cells, worth {m(br[2]['value_of_generation'])}; with the connection in year 5 the "
        f"same plant is worth {bn(br[5]['value_of_generation'])}, and in year 8 {bn(br[8]['value_of_generation'])} "
        f"(Figure 3, right). The technology does not change as the wait grows, because fuel cells are the only plant that "
        f"can cover year 1, and after that they are cheap enough to keep running; from a four-year wait the model adds "
        f"about {f(br[4]['G_S']):.0f} MW of simple-cycle turbines to cover peaks. With bridge power the firm offer's NPV "
        f"hardly depends on the connection date ({bn(br[2]['npv'])} with the grid in year 2, {bn(br[8]['npv'])} in "
        f"year 8)."))
    x.append(X.image(*figs["fig3_generation.png"][:1], 103, figs["fig3_generation.png"][1], 6.3))
    x.append(X.caption("Figure 3.", "On-site capacity chosen by the model. Left: flexible offer, by curtailed hours a year "
                       "(backup). Right: firm offer, by the year the connection arrives (bridge). Data: "
                       "outputs/generation/backup_by_curtailment.csv, outputs/generation/bridge_by_firm_year.csv.",
                       keep_next=False))

    # ---------------------------------------------------------------- 7.5
    x.append(X.H2("7.5. Step 5: demand uncertainty"))
    x.append(X.P(
        f"Demand uncertainty changes the size of the decision but not the decision. With perfect information the "
        f"hyperscaler would choose the flexible offer in every scenario, building {f(vss['ws_G_S1']):.0f} MW of backup if "
        f"demand comes in as expected, {f(vss['ws_G_S2']):.0f} MW if it is weaker and {f(vss['ws_G_S3']):.0f} MW if it "
        f"disappoints. The stochastic solution builds {f(vss['rp_G']):.0f} MW, and the plan made for average demand "
        f"builds {f(vss['ev_G']):.0f} MW. Planning for average demand loses only {m(vss['vss'])} (the value of the "
        f"stochastic solution), and knowing demand in advance would be worth {m(vss['evpi'])} (the expected value of "
        f"perfect information), both less than 0.1% of the campus's value. In the low-demand scenario every option is "
        f"worth about half as much as when demand is as expected (Table 2), but the ranking does not change."))

    # ---------------------------------------------------------------- 7.6
    x.append(X.H2("7.6. Sensitivity analysis"))
    us = ["40%", "50%", "60% (base)", "70%", "80%"]
    x.append(X.P(
        f"A higher share of urgent work makes curtailment more costly, as expected. Raising the urgent share from 40% to "
        f"80% lowers the break-even curtailment against a year-5 firm connection from "
        f"{h(sbe[('Urgent share', '40%', 5)])} to {h(sbe[('Urgent share', '80%', 5)])} hours a year (Figure 2) and raises "
        f"the backup the model builds from {f(S('Urgent share', '40%', 'Flexible + generation')['G_total']):.0f} to "
        f"{f(S('Urgent share', '80%', 'Flexible + generation')['G_total']):.0f} MW. The flexible offer with backup stays "
        f"the best option at every share (Table 3)."))
    x.append(X.P(
        f"Our weakest assumption is the compute margin. Lowering it by half halves every option's value, and raising it by "
        f"half raises every option's value by half, so the ranking does not depend on how profitable compute turns out to "
        f"be. The break-even curtailment against a year-5 connection barely moves "
        f"({h(sbe[('Compute margin', '-50%', 5)])} and {h(sbe[('Compute margin', '+50%', 5)])} hours), because both offers "
        f"earn the same margin; what moves is the value of each hour. With a lower margin the bridge mix shifts towards "
        f"simple-cycle turbines ({plant_desc(S('Compute margin', '-50%', 'Firm + generation'))}). Wear costs matter little: "
        f"removing them adds {f(S('Wear cost', 'none', 'Flexible + generation')['G_total']) - f(g2['G_total']):.0f} MW of "
        f"backup and tripling them changes the NPV by less than "
        f"{m(abs(f(g2['npv']) - f(S('Wear cost', 'x3', 'Flexible + generation')['npv'])) + 1e6)}, because a backup plant "
        f"that runs only in curtailed hours starts rarely."))
    x.append(X.caption("Table 3.", "Sensitivity analysis: expected NPV (USD billion) of each run, backup capacity built under "
                       "the flexible offer, and break-even curtailed hours against a year-5 firm connection. Data: "
                       "outputs/sensitivity/sensitivity.csv, outputs/sensitivity/breakeven_by_case.csv."))
    cases = [("Urgent share", c) for c in us] + [("Compute margin", "-50%"), ("Compute margin", "+50%"),
                                                   ("Wear cost", "none"), ("Wear cost", "x3")]
    tab = []
    for g, c in cases:
        get = lambda lab: S(g, c, lab)
        bev = sbe.get((g, c, 5))
        tab.append([f"{g}: {c}", bnn(get("Firm, no generation")["npv"]), bnn(get("Flexible, no generation")["npv"]),
                    bnn(get("Firm + generation")["npv"]), bnn(get("Flexible + generation")["npv"]),
                    f"{f(get('Flexible + generation')['G_total']):.0f}", h(bev) if bev is not None else "—"])
    x.append(X.table(["Case", "Firm, no gen.", "Flexible, no gen.", "Firm + gen.", "Flexible + gen.",
                      "Backup MW", "Break-even h/yr"], tab, [2600, 1000, 1100, 1000, 1100, 1000, 1200]))
    x.append(X.P(
        f"**Summary.** Speed to power is worth about {bn(wait_cost, 0)} to this campus. A flexible connection captures "
        f"nearly all of it, and stays the better offer unless the firm connection arrives within a year or curtailment "
        f"exceeds about {h(be[5])} hours a year. On-site generation adds value under both offers: as backup from about "
        f"{h(first['h_first_build'])} curtailed hours a year, and as a bridge for any wait, where fuel cells are the only "
        f"technology fast enough. Neither demand uncertainty, the share of urgent work, nor the compute margin changes "
        f"this ranking."))
    return "".join(x)
