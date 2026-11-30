// Builds reports/final_results.docx from outputs/final/ (run solve_final.jl and plot_final.py first).
// Usage: node scripts/make_final_report.js
const fs = require("fs");
const path = require("path");
const {
  Document, Packer, Paragraph, TextRun, Table, TableRow, TableCell, ImageRun,
  AlignmentType, WidthType, BorderStyle, ShadingType, LevelFormat, HeadingLevel, PageBreak,
} = require("docx");

const PROJ = path.resolve(__dirname, "..");
const RES = path.join(PROJ, "outputs", "final");
const OUTDOCX = path.join(PROJ, "reports", "final_results.docx");

// ---------- data ----------
function readCsv(file) {
  const [h, ...rows] = fs.readFileSync(file, "utf8").trim().split("\n");
  const keys = h.split(",");
  return rows.map((r) => {
    // simple CSV with optional quoted fields
    const vals = r.match(/("([^"]|"")*"|[^,]*)(,|$)/g).map((v) => v.replace(/,$/, "").replace(/^"|"$/g, ""));
    return Object.fromEntries(keys.map((k, i) => [k, vals[i]]));
  });
}
const R = (f) => readCsv(path.join(RES, f));
const D = (f) => readCsv(path.join(PROJ, "data", f));
const num = (v) => (v === "Inf" ? Infinity : Number(v));
const bn = (v) => `$${(num(v) / 1e9).toFixed(2)}bn`;
const m0 = (v) => `$${Math.round(num(v) / 1e6).toLocaleString("en-US")}m`;
const mw = (v) => `${num(v).toFixed(1)} MW`;
const h0 = (v) => (num(v) === Infinity ? "never" : `${Math.round(num(v)).toLocaleString("en-US")} h/yr`);

const L1 = Object.fromEntries(R("L1_base.csv").map((r) => [r.offer, r]));
const L1thr = R("L1_threshold_by_firm_year.csv");
const L1y = R("L1_firm_year_by_curtailment.csv");
const L2 = R("L2_base.csv");
const L2b = (k, mode) => L2.find((r) => r.offer === k && r.mode === mode);
const L2firm = R("L2_firm_by_year.csv");
const L2thr = R("L2_threshold_by_firm_year.csv");
const flexFirst = R("L2_flex_first_build.csv")[0];
const vss = R("L2_vss.csv")[0];
const ws = R("L2_wait_and_see.csv");
const L3 = R("L3_scenarios.csv");
const opsK2 = R("L1_operations_K2.csv");
const opsBr = R("L2_operations_K1_bridge.csv");
const tech = Object.fromEntries(D("technologies.csv").map((r) => [r.i, r]));
const offers = Object.fromEntries(D("offers.csv").map((r) => [r.k, r]));
const hours = D("hours.csv");
const curt = D("curtailment.csv").filter((r) => r.k === "K2" && num(r.E) > 0).map((r) => num(r.t));

const k1 = L1.K1, k2 = L1.K2;
const gapL1 = num(k2.profit) - num(k1.profit);
const thr = (y) => L1thr.find((r) => num(r.firm_year) === y);
const thr2 = (y, mode) => L2thr.find((r) => num(r.firm_year) === y && r.K1_mode === mode);
const k1own = L2b("K1", "own"), k1br = L2b("K1", "bridge"), k2pl = L2b("K2", "own");
const curtH = curt.reduce((s, t) => s + num(hours[t - 1].w), 0);
const lostU = 100 - num(opsK2.find((r) => r.scenario === "S1").served_U_pct);

// representative weeks
const weeks = ["winter", "spring", "summer", "fall", "stress"].map((wk) => {
  const hs = hours.filter((r) => r.week === wk);
  const p = hs.map((r) => num(r.lambda));
  return {
    wk, start: hs[0].week_start, w: num(hs[0].w),
    mean: p.reduce((a, b) => a + b, 0) / p.length, max: Math.max(...p),
    ncurt: curt.filter((t) => hours[t - 1].week === wk).length,
  };
});
const wmean = hours.reduce((s, r) => s + num(r.lambda) * num(r.w), 0) / 8760;

// ---------- helpers ----------
const FONT = "Arial";
const border = { style: BorderStyle.SINGLE, size: 4, color: "CCCCCC" };
const borders = { top: border, bottom: border, left: border, right: border };
function runs(text, size) {
  return String(text).split(/(\*\*[^*]+\*\*)/).filter(Boolean).map((s) =>
    s.startsWith("**") ? new TextRun({ font: FONT, text: s.slice(2, -2), bold: true, size }) : new TextRun({ font: FONT, text: s, size }));
}
const P = (text, opts = {}) => new Paragraph({ spacing: { after: 120 }, ...opts, children: runs(text) });
const B = (text) => new Paragraph({ numbering: { reference: "bul", level: 0 }, spacing: { after: 80 }, children: runs(text) });
const EQ = (text) => new Paragraph({ spacing: { before: 60, after: 100 }, indent: { left: 540 }, children: [new TextRun({ font: "Cambria Math", text, size: 21 })] });
const H1 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_1, children: [new TextRun(t)] });
const H2 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_2, children: [new TextRun(t)] });
const Cap = (t) => new Paragraph({ spacing: { before: 60, after: 220 }, children: [new TextRun({ font: FONT, text: t, italics: true, size: 18, color: "555555" })] });
const Fig = (file, h = 300) => new Paragraph({
  alignment: AlignmentType.CENTER, spacing: { before: 120 },
  children: [new ImageRun({ type: "png", data: fs.readFileSync(path.join(RES, file)), transformation: { width: 600, height: h } })],
});

function table(header, rows, widths, { leftCols = 1 } = {}) {
  const total = widths.reduce((a, b) => a + b, 0);
  const cell = (txt, i, isHead) => new TableCell({
    borders,
    width: { size: widths[i], type: WidthType.DXA },
    shading: isHead ? { fill: "E8EEF6", type: ShadingType.CLEAR } : undefined,
    margins: { top: 50, bottom: 50, left: 90, right: 90 },
    children: [new Paragraph({
      alignment: i < leftCols ? AlignmentType.LEFT : AlignmentType.RIGHT,
      children: isHead ? [new TextRun({ font: FONT, text: String(txt), bold: true, size: 17 })] : runs(String(txt), 17),
    })],
  });
  return new Table({
    width: { size: total, type: WidthType.DXA },
    columnWidths: widths,
    rows: [
      new TableRow({ tableHeader: true, children: header.map((h, i) => cell(h, i, true)) }),
      ...rows.map((r) => new TableRow({ cantSplit: true, children: r.map((v, i) => cell(v, i, false)) })),
    ],
  });
}

// ---------- tables ----------
const tCampus = table(["Parameter", "Base case", "Source"], [
  ["IT capacity", "200 MW", "Final proposal, table 3"],
  ["GPUs, C", "117,600 (GB200 NVL72)", "200 MW ÷ 1.7 kW"],
  ["Power per busy GPU, e", "1.7 kW (120 kW rack ÷ 72 GPUs)", "Rack specification"],
  ["Power per idle GPU, e0", "0.5 kW (~30% of busy)", "Assumption"],
  ["PUE", "1.15 (facility peak 230 MW)", "Hyperscale average (Uptime Institute)"],
], [2600, 3600, 3160]);

const tWork = table(["Parameter", "Base case"], [
  ["Workload classes", "Urgent inference/agentic, 60% of volume; deferrable batch/training, 40%"],
  ["Deadline D", "Urgent 0 h; deferrable 12 h"],
  ["Revenue r per GPU-hour", "Urgent $5.00; deferrable $3.50"],
  ["Overdue penalty ρ", "10% of r per GPU-hour per hour late"],
  ["Dropped-work penalty φ", "25% of r per GPU-hour, on top of the lost revenue"],
  ["Arrivals A", "Urgent peaks at 16:00 (±35%), 10% lower at weekends; deferrable near-flat (±10%, peak 03:00). Scaled to 75% average utilisation at θ = 1 (made up)"],
  ["Demand scenarios", "S1 expected θ = 1.0 (p = 0.5); S2 weaker θ = 0.7 (p = 0.3); S3 disappointing θ = 0.5 (p = 0.2); θ constant over the 15 years"],
], [2600, 6760]);

const tOffers = table(["Term", "K1 Firm", "K2 Flexible"], [
  ["Connection year", offers.K1.ycon, offers.K2.ycon],
  ["Import limit", `${offers.K1.P} MW`, `${offers.K2.P} MW`],
  ["Curtailment", "None", `100% shed in the ~0.5% highest-price hours (${curtH.toFixed(1)} h/yr modelled)`],
  ["Energy price", "Hourly ERCOT day-ahead price", "Same"],
  ["Fixed charges", m0(offers.K1.F) + "/yr", m0(offers.K2.F) + "/yr"],
  ["Upfront cost", m0(offers.K1.U), m0(offers.K2.U)],
], [2600, 3380, 3380]);

const tTech = table(["Parameter", "Reciprocating engines (E)", "Solid oxide fuel cells (F)"], [
  ["Unit", "~10 MW (e.g. Wärtsilä 34SG)", "~300 kW modules (e.g. Bloom)"],
  ["Installed cost; fixed O&M", `$${num(tech.E.capex_per_kW).toLocaleString()}/kW; $${tech.E.fom_per_kW_yr}/kW-yr`, `$${num(tech.F.capex_per_kW).toLocaleString()}/kW; $${tech.F.fom_per_kW_yr}/kW-yr`],
  ["Annualised cost I (CRF ~0.10 + FOM)", `$${num(tech.E.IG).toLocaleString()}/MW-yr`, `$${num(tech.F.IG).toLocaleString()}/MW-yr`],
  ["Heat rate; variable O&M", `${(num(tech.E.heat_rate_MMBtu_per_MWh) * 1000).toLocaleString()} Btu/kWh; $${tech.E.vom}/MWh`, `${(num(tech.F.heat_rate_MMBtu_per_MWh) * 1000).toLocaleString()} Btu/kWh; $${tech.F.vom}/MWh`],
  ["Running cost c (gas $3.75/MMBtu)", `$${num(tech.E.cG).toFixed(2)}/MWh`, `$${num(tech.F.cG).toFixed(2)}/MWh`],
  ["Availability α (normal / hot hours)", `${tech.E.alpha_normal} / ${tech.E.alpha_hot}`, `${tech.F.alpha_normal} / ${tech.F.alpha_hot}`],
  ["Ramp limit R", "None", `${num(tech.F.ramp) * 100}% of capacity per hour`],
  ["First year available", `Year ${tech.E.yG}`, `Year ${tech.F.yG}`],
  ["Combined cap", "G_E + G_F ≤ 300 MW", ""],
], [3000, 3180, 3180]);

const tWeeks = table(["Block", "Week starting", "Weight (weeks/yr)", "Mean price", "Max price", "Curtailed hours"],
  weeks.map((w) => [w.wk[0].toUpperCase() + w.wk.slice(1), w.start, w.w.toFixed(2), `$${w.mean.toFixed(1)}`, `$${Math.round(w.max)}`, String(w.ncurt)]),
  [1500, 1700, 1600, 1500, 1500, 1560]);

const tL1 = table(["", "K1 Firm (year 4)", "K2 Flexible (year 1)", "K2 − K1"], [
  ["Compute revenue", m0(k1.revenue), m0(k2.revenue), m0(num(k2.revenue) - num(k1.revenue))],
  ["Dropped-work penalty", m0(-num(k1.drop_penalty)), m0(-num(k2.drop_penalty)), m0(num(k1.drop_penalty) - num(k2.drop_penalty))],
  ["Grid energy", m0(-num(k1.grid_energy)), m0(-num(k2.grid_energy)), m0(num(k1.grid_energy) - num(k2.grid_energy))],
  ["Fixed charges", m0(-num(k1.fixed_charges)), m0(-num(k2.fixed_charges)), m0(num(k1.fixed_charges) - num(k2.fixed_charges))],
  ["Upfront cost", m0(-num(k1.upfront)), m0(-num(k2.upfront)), m0(num(k1.upfront) - num(k2.upfront))],
  ["**Expected profit**", `**${bn(k1.profit)}**`, `**${bn(k2.profit)}**`, `**${bn(gapL1)}**`],
  ["Profit if S1 (θ = 1.0)", bn(k1.profit_S1), bn(k2.profit_S1), ""],
  ["Profit if S2 (θ = 0.7)", bn(k1.profit_S2), bn(k2.profit_S2), ""],
  ["Profit if S3 (θ = 0.5)", bn(k1.profit_S3), bn(k2.profit_S3), ""],
], [3000, 2120, 2120, 2120]);

const tL1thr = table(["Firm connects in year", "Firm expected profit", "Flexible wins unless curtailment exceeds"],
  L1thr.map((r) => [r.firm_year, bn(r.K1_profit), h0(r.X)]), [3000, 3000, 3360]);

const tL1y = table(["K2 curtailment", "K2 expected profit", "Firm wins only if it connects by", "Firm in year 1 minus K2"],
  L1y.map((r) => [h0(r.curtail_h), bn(r.K2_profit), num(r.latest_firm_year_that_wins) === 0 ? "never (not even year 1)" : `year ${r.latest_firm_year_that_wins}`, m0(r.K1y1_minus_K2)]),
  [2200, 2200, 2700, 2260]);

const firmRow = (y, mode) => L2firm.find((r) => num(r.firm_year) === y && r.mode === mode);
const tFirm = table(["Firm connects in", "Owned 15 yrs: G_E / G_F", "Profit (plant adds)", "Held until connection: G_E / G_F", "Profit (plant adds)"],
  [1, 2, 3, 4, 5, 6].map((y) => {
    const o = firmRow(y, "own"), b = firmRow(y, "bridge");
    return [`Year ${y}`, `${num(o.G_E).toFixed(0)} / ${num(o.G_F).toFixed(0)} MW`, `${bn(o.profit)} (+${m0(o.value_of_plant)})`,
      `${num(b.G_E).toFixed(0)} / ${num(b.G_F).toFixed(0)} MW`, `${bn(b.profit)} (+${m0(b.value_of_plant)})`];
  }), [1500, 1900, 2020, 1920, 2020]);

const tL2 = table(["Plan (base case: firm year 4, 45 h/yr curtailment)", "Engines G_E", "Fuel cells G_F", "Expected profit", "Value of plant"], [
  ["K1 firm, plant owned 15 years", mw(k1own.G_E), mw(k1own.G_F), bn(k1own.profit), m0(k1own.value_of_plant)],
  ["K1 firm, plant held only until connection", mw(k1br.G_E), mw(k1br.G_F), bn(k1br.profit), m0(k1br.value_of_plant)],
  ["**K2 flexible**", mw(k2pl.G_E), mw(k2pl.G_F), `**${bn(k2pl.profit)}**`, m0(k2pl.value_of_plant)],
], [3560, 1350, 1350, 1550, 1550]);

const tThr2 = table(["Firm connects in", "No plant (layer 1)", "Plant optimised, firm's plant owned 15 yrs", "Plant optimised, firm's plant held until connection"],
  [1, 2, 3, 4, 5, 6].map((y) => [`Year ${y}`, h0(thr(y).X), h0(thr2(y, "own").X), h0(thr2(y, "bridge").X)]),
  [1700, 2100, 2780, 2780]);

const tL3 = table(["Case", "No plant: K1 / K2", "X, no plant", "Plant: K1 best / K2", "K1 plant (fuel cells)", "X, plant (bridge)"],
  L3.map((r) => [r.label, `${bn(r.K1_G0)} / ${bn(r.K2_G0)}`, h0(r.X_G0),
    `${bn(Math.max(num(r.K1_own), num(r.K1_bridge)))} / ${bn(r.K2)}`, `${Math.round(num(r.K1_bridge_G_E) + num(r.K1_bridge_G_F))} MW`, h0(r.X_plant_bridge)]),
  [2460, 1600, 1150, 1600, 1250, 1300]);

const tVss = table(["Scenario known in advance", "Best offer", "Engines", "Fuel cells", "Profit"],
  ws.map((r) => [r.scenario, r.offer, mw(r.G_E), mw(r.G_F), bn(r.profit)]), [2800, 1500, 1600, 1600, 1860]);

// ---------- text values ----------
const y4 = thr(4), y1 = thr(1);
const br4 = thr2(4, "bridge");
const brS1 = opsBr.find((r) => r.scenario === "S1" && r.years.startsWith("1"));
const l3 = Object.fromEntries(L3.map((r) => [r.variant, r]));
const gapBr = num(k2pl.profit) - num(k1br.profit);
const gapOwn = num(k2pl.profit) - num(k1own.profit);

// ---------- document ----------
const children = [
  new Paragraph({ heading: HeadingLevel.TITLE, children: [new TextRun("How to commit to capacity when the data centre is blind on demand")] }),
  new Paragraph({ spacing: { after: 60 }, children: [new TextRun({ font: FONT, text: "Results: firm vs flexible grid service, onsite gas, and demand uncertainty for a 200 MW AI campus in ERCOT", size: 24 })] }),
  new Paragraph({ spacing: { after: 300 }, children: [new TextRun({ font: FONT, text: "15.S09 Optimization of Energy Systems · Max Glanville and Andres Garcia Angulo · November 2026", color: "555555" })] }),

  H1("Summary"),
  P("A hyperscaler building a 200 MW AI campus in Texas must choose, before it knows how much compute demand will arrive, between a firm grid connection that arrives in year 4 (K1) and a flexible connection available in year 1 that is cut off in the highest-price hours of the year (K2), and how much onsite gas generation to build. We solve this as a two-stage stochastic program using 2025 ERCOT day-ahead prices. Main findings:"),
  B(`**Speed to power dominates.** With no onsite plant, flexible is worth ${bn(k2.profit)} against ${bn(k1.profit)} for firm, a gap of ${bn(gapL1)}. Firm arriving in year 4 only wins if flexible is curtailed for more than about ${h0(y4.X)} (${(num(y4.X) / 87.6).toFixed(0)}% of the year). Even if firm arrived in year 1, flexible wins unless curtailment exceeds about ${h0(y1.X)}.`),
  B(`**For firm, onsite plant is a very valuable bridge.** The optimal bridge is ${mw(k1br.G_F)} of fuel cells (${mw(k1own.G_F)} if owned for 15 years), adding about ${m0(k1br.value_of_plant)} of value. Fuel cells win because they are the only technology available in year 1; once they are built, engines (available from year 2) add nothing.`),
  B(`**For flexible, backup plant only pays at much higher curtailment.** At the base case's ${h0(curtH)} the optimal plant is zero. Backup first pays between ${h0(flexFirst.h_no_plant)} and ${h0(flexFirst.h_plant)} of curtailment, starting with about ${mw(flexFirst.G_E)} of reciprocating engines; above roughly 400 h/yr the mix shifts towards fuel cells.`),
  B(`**Plant narrows the gap but does not change the winner.** With plant optimised on both sides, flexible still wins at the base case, by ${m0(gapBr)} if firm's bridging plant is held only until connection and by ${m0(gapOwn)} if it is owned for 15 years. Firm with a bridging plant now wins once curtailment exceeds about ${h0(br4.X)}; if firm must own its plant for 15 years it never wins, because flexible could build the same plant and pays lower grid charges.`),
  B(`**The conclusion holds across demand and workload cases.** Flexible wins in all five cases tested. What moves is the curtailment threshold: it falls to about ${h0(l3.high_demand.X_plant_bridge)} with 25% higher demand and ${h0(l3.urgent80.X_plant_bridge)} with an 80% urgent share, and rises to ${h0(l3.low_demand.X_plant_bridge)} with 40% lower demand.`),
  B(`**Demand uncertainty does not change the decision in this setting.** The same plan (flexible, no plant) is best in every demand scenario, so the value of the stochastic solution is zero. This is partly by construction: the scenarios scale demand up and down but do not change its timing or mix.`),

  H1("1. Question and approach"),
  P("Grid connection queues for large loads average around four years, while AI compute is estimated to earn $10–12m per MW per year, so every year without power is expensive. A campus can connect sooner by accepting curtailment, build its own generation, or wait for firm service. These commitments are made years ahead and are hard to reverse, while the value of compute is uncertain."),
  P("**Research question:** how should a profit-maximising hyperscaler secure power for a new AI campus (firm but late grid service, flexible but early grid service, onsite generation, or a mix) when it must commit before it knows how much computing work will arrive, what kind, and what it will earn?"),
  P("We answer it in three layers:"),
  B("**Layer 1, contract only.** With no onsite plant, which contract is better, and how much curtailment (or how late a firm connection) would reverse that?"),
  B("**Layer 2, contract plus onsite plant.** Under firm, the plant can bridge the years before connection; under flexible, it can back up curtailment hours. How much should be built in each case, and does it change the answer or the thresholds?"),
  B("**Layer 3, scenario analysis.** Do the conclusions survive much lower or higher demand, or a different mix of urgent and deferrable work?"),

  H1("2. The optimisation model"),
  P("The model is a two-stage stochastic mixed-integer linear program. Stage 1 decisions are made before demand is known and are shared by every scenario. Stage 2 decisions are made hour by hour once a demand scenario is revealed, with a separate copy for each scenario."),
  H2("Sets"),
  B("Grid offers k ∈ K = {K1 firm, K2 flexible}; onsite technologies i ∈ I = {E reciprocating engines, F fuel cells}."),
  B("Workload classes j ∈ J = {U urgent, D deferrable}, with J_U = {U} the classes that cannot wait."),
  B("Demand scenarios ω ∈ Ω = {S1, S2, S3} with probabilities p_ω; years y = 1, …, 15; representative weeks b, each a block T_b of 168 consecutive hours t."),
  H2("Decisions"),
  B("Stage 1: z_k ∈ {0, 1}, which offer is signed (exactly one); G_i ≥ 0, MW of each onsite technology built."),
  B("Stage 2, for each ω, y, t: x_j (work processed, GPU-h), u_j (work dropped, GPU-h), o_j (overdue stock, GPU-h), g_i (plant output, MW), q_k (grid imports, MW), and s (idle GPUs switched off, see below)."),
  H2("Objective"),
  P("Maximise expected discounted profit: operating profit in each scenario, weighted by its probability, less the stage-1 costs that are paid whatever happens."),
  EQ("max  Σω pω Σy δy Σt wt [ Σj ( rj xj − ρj oj − φj uj ) − Σi ci gi − Σk λt qk ]"),
  EQ("        − Σk Uk zk − Σy δy Σk Fk zk − Σi Σy≤yi_end δy Ii Gi"),
  P("Here δ_y = 1/1.08^y discounts year y at the 8% WACC, and w_t is the number of real hours each modelled hour stands for (the weights sum to 8,760). GPU and building costs are left out because the campus size is fixed and the same under every plan, so profit is relative to that investment."),
  H2("Constraints"),
  P("**Work (C1–C4).** Work cannot be processed or dropped before it arrives (C1). Once work passes its deadline it must be done, dropped, or counted as overdue (C2). Urgent work cannot be overdue (C3), so it is served in the hour it arrives or lost. All work arriving in a representative week is resolved by the end of that week (C4). With θ_ω the demand multiplier and A_j,t the arrivals:"),
  EQ("(C1)  Στ≤t ( xj,τ + uj,τ ) ≤ θω Στ≤t Aj,τ"),
  EQ("(C2)  Στ≤t ( xj,τ + uj,τ ) + oj,t ≥ θω Στ≤t−Dj Aj,τ"),
  EQ("(C3)  oj,t = 0 for j ∈ JU          (C4)  Στ∈Tb ( xj,τ + uj,τ ) = θω Στ∈Tb Aj,τ"),
  P("**Compute capacity (C5).** No more GPUs can be busy than exist: Σ_j x_j,t + s_t ≤ C. Because each time step is one hour, x (GPU-hours in the hour) is numerically the number of busy GPUs, so it can be compared with C (GPUs)."),
  P("**Power balance (C6).** Campus load, including idle GPUs and cooling, equals onsite output plus grid imports:"),
  EQ("(C6)  PUE · [ e Σj xj,t + e0 ( C − Σj xj,t − st ) ] = Σi gi,t + Σk qk,t"),
  P("**Onsite plant (C7, C8).** Each technology's output is limited by the capacity built and its availability, and is zero until it is available: g_i,t ≤ α_i,t · G_i, and g_i,t = 0 before year y_i. Combined capacity is capped: G_E + G_F ≤ 300 MW. Fuel cells can change output by at most 10% of capacity per hour within a week (C8); engines have no binding ramp limit."),
  P("**Grid imports (C9).** Imports are allowed only under the signed offer, only after its connection year (a_k,y = 1 once y ≥ y_k), up to its import limit, and reduced during curtailment: q_k,t ≤ P_k (1 − E_k,t) a_k,y z_k. This stays linear because P, E and a are data."),
  H2("Modelling choices"),
  B("**Idle GPUs can be switched off when there is no grid supply.** As written, C6 makes idle GPUs always draw power, so the model has no solution when no power source exists (firm before connection; flexible during a full curtailment with no plant). We add s, the number of idle GPUs switched off, allowed only in hours when the signed offer's grid supply is unavailable: s_t ≤ C · Σ_k z_k · min(1, E_k,t + 1 − a_k,y). In normal hours idle GPUs draw power exactly as specified."),
  B("**Plant payment window.** Following the proposal's objective, plant cost is paid from year 1. By default the plant runs, and is paid for, until year 15 (\"owned\"). As a sensitivity, firm's plant can instead be held only until the year before connection (\"bridge\", e.g. leased or resold), paid for over the same years at the same annual cost."),
  B("**Plant size is continuous.** Engines (~10 MW) and fuel cells (~300 kW) are small units, so a continuous size is a reasonable approximation."),

  H1("3. Methodology"),
  H2("Solving the model"),
  B("**Extensive form.** All three scenarios are solved together in one program, using Gurobi through JuMP (Julia). With 840 modelled hours, three scenarios and three year groups the model has roughly 100,000 variables and solves in 5–15 seconds."),
  B("**Each offer solved separately.** Fixing z to one offer makes the model a linear program. We solve it once per offer to see how much each is worth, then solve the full model with binary z as a check: it always picks the same offer and profit."),
  B("**Identical years solved once.** Years with the same connection status, plant availability and demand level have the same operating problem, so each group is solved once and weighted by the sum of its discount factors (base case: year 1, years 2–3, years 4–15). This is exact, and was checked against the full 15-year model."),
  H2("Finding the thresholds"),
  P("To find the curtailment level at which firm overtakes flexible, the modelled hours are ranked by price once. Flexible's curtailment is the top N hours of that ranking, so more curtailment only ever adds hours, and flexible's profit falls as N rises. Firm's profit does not depend on N. For each firm connection year we find, by bisection on N, the first N at which flexible's profit falls below firm's, and interpolate between the two neighbouring curtailment levels. The same search is used with no plant (layer 1) and with plant optimised on both sides (layer 2)."),
  H2("Value of uncertainty"),
  P("The value of the stochastic solution (VSS) compares the stochastic plan with a plan made for average demand (θ̄ = 0.81), evaluated across all three scenarios. We also solve each scenario on its own (perfect foresight) to see whether the best plan differs by scenario."),
  H2("Checks"),
  B("With flexible and no plant, nothing is computed in curtailment hours, only urgent work is lost, and all deferrable work is shifted."),
  B("With flexible and 300 MW of engines, no work is lost once the engines are available."),
  B("With firm and no plant, nothing is served before year 4 and everything is served from year 4."),
  B("Year aggregation gives the same objective as solving all 15 years."),

  H1("4. Data"),
  H2("Campus"),
  tCampus,
  Cap("Table 1. Campus parameters (final proposal, table 3)."),
  H2("Workloads and demand scenarios"),
  tWork,
  Cap("Table 2. Workload and scenario parameters (final proposal, table 4). Arrival shapes are made up pending public cluster traces."),
  H2("Grid offers"),
  tOffers,
  Cap("Table 3. Grid-service offers (final proposal, table 2). Terms are stylised, not one utility's actual menu."),
  H2("Onsite plant"),
  P("The final proposal replaces the earlier gas turbine with a hybrid plant: fast-starting reciprocating gas engines for flexible or peaking duty, and solid oxide fuel cells for baseload. The two are sized separately."),
  tTech,
  Cap("Table 4. Onsite plant parameters (final proposal, table 5). Hot hours (afternoons 12:00–19:59 in June–September weeks) are a made-up proxy."),
  H2("Grid prices: ERCOT 2025"),
  P(`Grid energy is priced at the hourly ERCOT day-ahead settlement point price for 2025 at the ERCOT Hub Average (HB_HUBAVG), downloaded from ERCOT report NP4-180-ER ("Historical DAM Load Zone and Hub Prices"). Over 2025 the hub averaged $33.5/MWh, ranged from −$2 to $813/MWh, and exceeded $156/MWh in only 44 hours.`),
  P("Each modelled year uses five representative weeks of 168 hours taken from the 2025 price year:"),
  B("**Stress week:** the Monday-start week containing the most of the year's 100 highest-price hours. It stands for itself (weight 1)."),
  B("**Four seasonal weeks:** for each season, the week whose price duration curve and average daily price shape are closest to that season's. Each stands for the rest of its season."),
  B("Weeks containing a daylight-saving change are excluded so that every week has 168 hours."),
  tWeeks,
  Cap(`Table 5. Representative weeks. The weighted modelled year averages $${wmean.toFixed(1)}/MWh against $33.5/MWh for the actual year.`),
  Fig("fig_prices.png", 290),
  Cap("Figure 1. Price duration curve: all 8,760 hours of 2025 against the five weighted modelled weeks."),
  H2("Curtailment"),
  P(`Flexible's curtailment is placed in the highest-price modelled hours, as a stand-in for the highest-stress hours. Hours are taken in price order while each one brings the weighted total closer to 44 h/yr (~0.5% of the year). This gives ${curt.length} modelled hours, or ${curtH.toFixed(1)} h/yr: four events of one to four hours: a four-hour winter-morning event and a two-hour event in the February stress week, a two-hour summer evening and a one-hour spring evening. This matches 2025, when the 44 highest-price hours fell on 19 different days in runs of one to four hours. Curtailment timing is assumed known in advance.`),

  new Paragraph({ children: [new PageBreak()] }),
  H1("5. Layer 1: firm or flexible, with no onsite plant"),
  P(`With no onsite plant, flexible is worth ${bn(k2.profit)} and firm ${bn(k1.profit)}: flexible wins by ${bn(gapL1)}, and wins in every demand scenario. Table 6 shows where the gap comes from. Flexible earns ${bn(num(k2.revenue) - num(k1.revenue))} more revenue because it runs in years 1–3 while firm sits dark, and avoids ${m0(num(k1.drop_penalty) - num(k2.drop_penalty))} of penalties on work turned away in those years. Its cost is small: about ${lostU.toFixed(1)}% of urgent work is lost in curtailment hours, while deferrable work is simply moved to the hours after each event.`),
  tL1,
  Cap("Table 6. Expected NPV of each profit component with no onsite plant (USD; negative values are costs)."),
  P(`Figure 2 shows how flexible's profit falls as its curtailment rises, against firm's profit for each possible connection year. Each crossing point is a threshold. **If firm connects in year 4 as in the base case, flexible wins unless it is curtailed for more than about ${h0(y4.X)}, about ${(num(y4.X) / 87.6).toFixed(0)}% of the year.** Each year that firm arrives sooner lowers the threshold by roughly 700–1,200 hours. Only if firm connects in year 1, the same year as flexible, does the threshold fall to a realistic level, about ${h0(y1.X)}.`),
  Fig("fig_layer1.png", 330),
  Cap("Figure 2. Flexible's expected profit by curtailment hours (orange) against firm's for each connection year (dashed). Dots mark the thresholds."),
  tL1thr,
  Cap("Table 7. Curtailment above which firm beats flexible, by firm connection year (no onsite plant)."),
  P("The reverse framing, holding curtailment fixed and asking how soon firm must arrive, gives a blunt answer (Table 8). A year of delay costs firm $2.3–3.2bn of NPV, far more than any realistic level of curtailment costs flexible. So for any curtailment between about 70 and 1,250 h/yr, firm wins only if it arrives in year 1, the same year as flexible."),
  tL1y,
  Cap("Table 8. For a given curtailment level, the latest firm connection year at which firm still wins (no onsite plant)."),

  H1("6. Layer 2: adding onsite plant"),
  H2("6.1 Firm: plant as a bridge to connection"),
  P(`Under firm, onsite plant can power the campus in the years before connection. This is extremely valuable: in the base case it adds ${m0(k1br.value_of_plant)} of NPV. The optimal plant is **${mw(k1br.G_F)} of fuel cells** if it is held only until connection, or ${mw(k1own.G_F)} if it is owned for 15 years (Table 9, Figure 3). Bridging plant pays as soon as the firm connection is even one year late.`),
  P(`Fuel cells are chosen, not engines, even though engines are cheaper ($270k vs $450k per MW-yr), because fuel cells are the only technology available in year 1. Once fuel cells big enough for year 1 are built, they also cover years 2–3, so engines add nothing. Only with a six-year wait does a small amount of engine capacity join. In the expected-demand scenario the bridging fuel cells run at ${Math.round(num(brS1.cf_F_pct))}% capacity factor and all work is served. If owned for 15 years, the fuel cells keep running as baseload after connection, because their $24.86/MWh running cost is below most ERCOT prices.`),
  tFirm,
  Cap("Table 9. Firm's optimal onsite plant by connection year, and the NPV it adds compared with no plant."),
  Fig("fig_firm_plant.png", 285),
  Cap("Figure 3. Firm's optimal onsite capacity by connection year, owned for 15 years (left) or held only until connection (right)."),
  H2("6.2 Flexible: plant as backup during curtailment"),
  P(`Under flexible, onsite plant can keep the campus running during curtailment. **At the base case's ${h0(curtH)} of curtailment it is not worth building:** the urgent work lost is worth less than any plant's annual cost. Backup first pays between ${h0(flexFirst.h_no_plant)} and ${h0(flexFirst.h_plant)} of curtailment, starting with about ${mw(flexFirst.G_E)} of reciprocating engines, which are the cheaper option when the plant runs for only a few hours a year. As curtailment grows the optimal plant grows to about 130 MW of engines at ~300 h/yr. Above about 400 h/yr the plant runs often enough that fuel cells' lower running cost wins, and the mix shifts towards fuel cells (Figure 4).`),
  Fig("fig_flex_plant.png", 285),
  Cap("Figure 4. Flexible's optimal onsite capacity by curtailment hours."),
  H2("6.3 Does onsite plant change which contract is better?"),
  P(`**At the base case, no: flexible still wins, but the gap shrinks from ${bn(gapL1)} to ${m0(gapBr)}** (Table 10). Bridging plant recovers almost all of firm's lost early years, so firm's remaining disadvantage is its higher grid charges ($305m vs $143m in NPV) and the cost of the plant itself.`),
  tL2,
  Cap("Table 10. Optimal plant and expected profit for each option at the base case (firm connects in year 4)."),
  P(`The thresholds change sharply (Table 11, Figure 5). **If firm can hold its bridging plant only until connection, firm in year 4 beats flexible once flexible's curtailment exceeds about ${h0(br4.X)}**, down from about ${h0(y4.X)} without plant. The threshold rises with each year of firm delay, to about ${h0(thr2(6, "bridge").X)} if firm arrives in year 6.`),
  P("**If firm must own its plant for 15 years, firm never wins once its connection is late.** Flexible can build exactly the same plant, run it whenever it is curtailed, and still pays $162m less in grid charges. Even curtailed in every hour of the year, flexible with its own plant earns more than firm with an owned plant. Whether a bridging plant can be leased, resold or redeployed after connection is therefore central to the comparison."),
  tThr2,
  Cap("Table 11. Curtailment above which firm beats flexible, with and without onsite plant."),
  Fig("fig_thresholds.png", 305),
  Cap("Figure 5. Curtailment threshold by firm connection year, without plant and with plant optimised (firm's plant held only until connection). Log scale."),
  H2("6.4 Does demand uncertainty change the decision?"),
  P(`No. The stochastic plan (flexible, no plant) is the same plan chosen when planning for average demand, so the value of the stochastic solution is zero. Even with perfect foresight of the scenario, the best plan is the same in every scenario (Table 12). Because the scenarios differ only in the level of demand, not in its timing or mix, a zero VSS is partly a result of the scenario design rather than a finding.`),
  tVss,
  Cap("Table 12. Best plan if each demand scenario were known in advance."),

  H1("7. Layer 3: scenario analysis"),
  P("We re-ran layers 1 and 2 under four changes to key assumptions, keeping firm in year 4. Demand is scaled in all three scenarios, so 'demand 40% lower' means θ = 0.6 / 0.42 / 0.3. Changing the urgent share keeps total demand volume fixed and moves work between classes."),
  tL3,
  Cap("Table 13. Scenario analysis. X is the curtailment (h/yr) above which firm beats flexible. 'K1 best' is the better of owned and held-until-connection plant; flexible's optimal plant is zero in every case."),
  Fig("fig_scenarios.png", 260),
  Cap("Figure 6. Flexible's margin over firm in each case, without onsite plant (left, USD bn) and with plant optimised on both sides (right, USD m)."),
  B(`**Flexible wins in every case**, by $5–11bn without plant and $190–290m with plant. No change tested reverses the base-case answer at 45 h/yr of curtailment.`),
  B(`**Higher demand and more urgent work make firm more competitive**, because each curtailed hour then costs more urgent revenue. With bridging plant, the threshold falls to about ${h0(l3.high_demand.X_plant_bridge)} with 25% higher demand and ${h0(l3.urgent80.X_plant_bridge)} with 80% urgent work.`),
  B(`**Lower demand and more deferrable work favour flexible.** Curtailment costs little when the campus has spare capacity or can shift work, so the threshold rises to about ${h0(l3.low_demand.X_plant_bridge)} with 40% lower demand and ${h0(l3.urgent30.X_plant_bridge)} with 30% urgent work.`),
  B(`**Firm's bridging plant scales with demand:** about ${Math.round(num(l3.low_demand.K1_bridge_G_F))} MW of fuel cells with 40% lower demand and ${Math.round(num(l3.high_demand.K1_bridge_G_F))} MW with 25% higher demand.`),
  B(`**Without plant, the thresholds barely matter:** they stay between about ${h0(Math.min(...L3.map((r) => num(r.X_G0))))} and ${h0(Math.max(...L3.map((r) => num(r.X_G0))))}, far above any realistic curtailment contract.`),

  H1("8. Limitations"),
  B("**Prices are one year at one hub.** 2025 ERCOT day-ahead prices at the hub average, repeated for 15 years. Prices are inputs: the campus does not affect them, and they do not trend."),
  B("**Curtailment is placed in the highest-price hours and known in advance.** Real curtailment follows grid stress, may come with little notice, and may last longer. Longer or unannounced events would hurt flexible more, because deferrable work could no longer be shifted perfectly."),
  B("**Contract terms are stylised.** Fixed and upfront charges drive the result once plant closes the timing gap. A firm offer with lower charges would win at lower curtailment."),
  B("**Bridging plant is assumed to cost the same per year whether owned or held only until connection.** Short-term leases usually cost more, so the 'bridge' results favour firm; the 'owned' results are the pessimistic bound."),
  B("**Dark-year work is charged the dropped-work penalty.** Under firm with no plant, arrivals in the years before connection count as dropped. If that demand simply did not exist before power, firm's loss is overstated by the penalty."),
  B("**Demand scenarios only scale demand up or down.** They do not change its timing, workload mix or price, so the model cannot yet show uncertainty changing the decision."),
  B("**Several inputs are made up:** hourly arrival shapes, hot hours, and the contract terms. Real cluster traces and published large-load tariffs are the obvious next step."),
  B("**Out of scope:** batteries and solar, spatial flexibility (moving work between sites), GPU depreciation and efficiency gains, tax credits, transmission constraints and upgrade costs, and siting."),

  H1("9. Next steps"),
  B("Replace stylised contract terms with real large-load offers (e.g. ERCOT's large-load interconnection rules, AEP Ohio's data-centre tariff) and test where the result is most sensitive to fixed and upfront charges."),
  B("Model a real campus and plant proposal in a specific location, using that location's prices and load-based curtailment hours."),
  B("Add scenarios that change workload mix and timing, not just volume, so that uncertainty can change the decision; consider a risk measure (e.g. CVaR) alongside expected profit."),
  B("Add a lease option for bridging plant with its own (higher) cost, and allow plant to be resold after connection."),

  H1("Appendix: reproducing the results"),
  P("All code and data are in the project repository. From the project folder:"),
  B("python3 -I scripts/fetch_ercot_prices.py 2025 — downloads ERCOT prices to data/ercot_dam_2025.csv"),
  B("julia --project=. scripts/generate_data.jl — writes the base-case CSVs in data/"),
  B("julia --project=. scripts/solve_final.jl — all layers, about 30 minutes; writes outputs/final/"),
  B("python3 scripts/plot_final.py (with matplotlib) — figures"),
  B("node scripts/make_final_report.js — this document"),
];

const doc = new Document({
  creator: "Max Glanville",
  title: "Final results",
  styles: {
    default: {
      document: { run: { font: FONT, size: 21 } },
      title: { run: { font: FONT, size: 36, bold: true }, paragraph: { spacing: { before: 0, after: 100 }, keepNext: true } },
      heading1: { run: { font: FONT, size: 28, bold: true, color: "1F3864" }, paragraph: { spacing: { before: 320, after: 120 }, keepNext: true } },
      heading2: { run: { font: FONT, size: 23, bold: true }, paragraph: { spacing: { before: 220, after: 100 }, keepNext: true } },
    },
  },
  numbering: {
    config: [{ reference: "bul", levels: [{ level: 0, format: LevelFormat.BULLET, text: "•", alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 540, hanging: 270 } } } }] }],
  },
  sections: [{
    properties: { page: { size: { width: 12240, height: 15840 }, margin: { top: 1440, bottom: 1440, left: 1440, right: 1440 } } },
    children,
  }],
});

Packer.toBuffer(doc).then((buf) => { fs.writeFileSync(OUTDOCX, buf); console.log("wrote", OUTDOCX); });
