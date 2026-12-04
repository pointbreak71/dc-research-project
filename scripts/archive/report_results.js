// Sections 5 (results) and 6 (discussion) of the final report. Every number is read from outputs/*.csv.
const C = require("./report_common");
const { csv, dataCsv, num, bn, mUSD, fmt, P, H1, H2, Cap, Fig, table } = C;

const cfgRows = csv("configs/config_table.csv");
const cfg = Object.fromEntries(cfgRows.map((r) => [r.config, r]));
const br = csv("configs/npv_breakdown.csv");
const vss = Object.fromEntries(csv("configs/vss_evpi.csv").map((r) => [r.config, r]));
const fr = csv("frontier/frontier.csv");
const wtp = csv("frontier/wtp_acceleration.csv");
const sens = csv("sensitivity/sensitivity.csv");
const offers = Object.fromEntries(dataCsv("offers.csv").map((r) => [r.k, r]));
const par = Object.fromEntries(dataCsv("parameters.csv").map((r) => [r.name, r]));

const m = (v) => Math.round(num(v) / 1e6);                 // USD m (number)
const M = (v) => `$${fmt(m(v))}m`;
const B = (v) => bn(v, 2);
const pct = (a, b) => `${Math.round((100 * num(a)) / num(b))}%`;
const G = (r, i) => num(r[`G_${i}_keep`]) + num(r[`G_${i}_ret`]);
const plantDesc = (r) => {
  const names = { E: "engines", F: "fuel cells", A: "aeroderivatives", C: "CCGT", R: "rented gas" };
  const parts = ["E", "F", "A", "C", "R"].filter((i) => G(r, i) > 0.5).map((i) => `${fmt(G(r, i))} MW ${names[i]}`);
  if (!parts.length) return "none";
  const role = num(r.gen_bridge_GWh) > 0 && num(r.gen_btm_GWh) + num(r.gen_backup_GWh) < 1e-6 && r.offer !== "K0" ? " (bridge)" : r.offer === "K0" ? " (permanent)" : "";
  return parts.join(" + ") + role;
};
const bd = (c, s) => br.find((r) => r.config === c && r.scenario === s);
const expDrop = (c) => br.filter((r) => r.config === c).reduce((t, r) => t + num(r.p) * num(r.drop_penalty), 0);
const f = (strategy, T) => fr.find((r) => r.strategy === strategy && num(r.T_firm) === T);
const w = (strategy) => wtp.filter((r) => r.strategy === strategy).map((r) => num(r.wtp));
const S = (group, kase) => sens.find((r) => r.group.startsWith(group) && r.case === kase);

// discounting for the equal-charges comparison (charges are first-stage constants)
const wacc = num(par.WACC.value);
const sumd = (from) => Array.from({ length: 15 }, (_, k) => k + 1).filter((y) => y >= from).reduce((s, y) => s + 1 / (1 + wacc) ** y, 0);
const chargesPV = (k) => num(offers[k].F) * sumd(num(offers[k].ycon) < 99 ? num(offers[k].ycon) : 99) + num(offers[k].U);
const firmChargesAtY1 = num(offers.K1.F) * sumd(1) + num(offers.K1.U);
const dCharges = firmChargesAtY1 - chargesPV("K2");               // K1-at-year-1 charges minus K2 charges

// ---------------------------------------------------------------- headline quantities
const A0 = cfg.A0, A1 = cfg.A1, B1 = cfg.B1, B1o = cfg.B1o, B4 = cfg.B4, ALL = cfg["C-All"];
const costWait = num(A1.npv) - num(A0.npv);
const bridgeGain = num(B1.npv) - num(A0.npv);
const ownedGain = num(B1o.npv) - num(A0.npv);
const k1y1 = f("Firm, no plant", 1);
const curtCost = dCharges - (num(A1.npv) - num(k1y1.npv));
const wtpNo = w("Firm, no plant"), wtpBr = w("Firm + bridge");
const flexOverBridge = num(ALL.best_K2) - num(ALL.best_K1);
const flexOverSplit = num(ALL.best_K2) - num(ALL.best_K3);
const splitEqual = num(ALL.best_K3) - (num(ALL.best_K2) - (chargesPV("K3") - chargesPV("K2")));
const nSens = sens.length;
const nFlexWins = sens.filter((r) => r.all_options_offer === "K2").length;
const dec10 = S("Margin decline", "10%/yr"), dec25 = S("Margin decline", "25%/yr");
const cur1000 = S("Flexible curtailment", "1000"), cur100 = S("Flexible curtailment", "100"), cur500 = S("Flexible curtailment", "500");
const gas2 = S("Gas price", "2.00"), gas6 = S("Gas price", "6.00");
const lead2 = S("Plant lead times", "+2 years"), lease50 = S("Rental lease", "$50/kW-month");
const mx2 = S("Compute margin", "x2"), mx05 = S("Compute margin", "x0.5"), mx44 = S("Compute margin", "x4.4 (previous version)");
const s3sev = S("Low-demand scenario", "S3 θ = 0.3"), s3p = S("Low-demand scenario", "p(S3) = 0.4");
const resale0 = S("Resale", "0% (sunk)");

function contribution() {
  return `We build a two-stage stochastic program in which every way of buying speed, from bridge, backup and permanent onsite generation of five technologies to flexible, split and accelerated grid connections, is an option that can be switched on or off in the same model, calibrated to a 200 MW ERCOT campus. We find that speed is worth about ${bn(costWait, 1)} to this campus, ${pct(costWait, A1.npv)} of its value, but that almost all of it can be bought cheaply and reversibly: by accepting a curtailable connection, or by renting bridge generation, which cuts what the developer should pay to bring its firm connection forward by a year from about ${M(wtpNo[2])} to ${M(wtpBr[2])}. Backup generation, owned long-lived plant and an islanded campus never pay in the base case, and demand uncertainty changes how much bridge plant to rent but not which option to choose.`;
}

// ---------------------------------------------------------------- main table
const tick = (b) => (b ? "✓" : "");
const FLAGS = {
  A0: [1, 0, 0, 0, 0, 0, 0, ""], A1: [1, 1, 0, 0, 0, 0, 0, ""], A2: [1, 1, 0, 0, 0, 1, 0, ""], A3: [1, 1, 1, 0, 0, 1, 0, ""],
  B1: [1, 0, 0, 0, 1, 0, 0, ""], B1o: [1, 0, 0, 0, 1, 0, 0, "owned"], B2: [0, 1, 0, 0, 1, 1, 0, ""], B3: [1, 0, 0, 0, 1, 0, 0, "rented"],
  B4: [0, 0, 0, 1, 0, 0, 1, ""], "C-All": [1, 1, 1, 1, 1, 1, 1, ""],
};
const offerName = { K0: "K0 none", K1: "K1 firm", K2: "K2 flexible", K3: "K3 split" };
const mainTable = () => table(
  ["Config", "Firm", "Flex", "Split", "No grid", "Bridge", "Backup", "BTM", "Offer chosen", "Onsite plant (MW)", "First revenue", "E[NPV] $bn", "S3 NPV $bn"],
  cfgRows.map((r) => {
    const fl = FLAGS[r.config];
    return [r.config, ...fl.slice(0, 7).map((v, i) => (i === 4 && fl[7] ? `✓ ${fl[7]}` : tick(v))), offerName[r.offer] || r.offer, plantDesc(r),
      `year ${r.first_revenue_year}`, (num(r.npv) / 1e9).toFixed(2), (num(r.npv_S3) / 1e9).toFixed(2)];
  }),
  [520, 420, 420, 420, 480, 640, 500, 380, 980, 2000, 700, 640, 640], { size: 14, center: [1, 2, 3, 4, 5, 6, 7] },
);

// ---------------------------------------------------------------- section 5
function section5() {
  const a0 = bd("A0", "S1"), a1 = bd("A1", "S1");
  return [
    H1("5. Results"),
    P(`Table 2 and Figure 1 summarise the ten configurations; the rest of this section explains how each added option changes the answer and why.`),
    Cap("**Table 2.** Configurations and headline results. Ticks show the options available; the model chooses among them. Bridge plant runs only before the firm connection; backup only in curtailed hours; BTM in any hour. E[NPV] is expected over the three demand scenarios; S3 is the low-demand scenario (θ = 0.5). Data: outputs/configs/config_table.csv."),
    mainTable(),
    Fig("figures/fig1_npv_breakdown.png", 560, 280),
    Cap("**Figure 1.** NPV breakdown by configuration, expected (left bar of each pair) and in the low-demand scenario S3 (right, lighter). Costs are drawn below zero; dots mark NPV. Data: outputs/configs/npv_breakdown.csv."),

    H2("5.1 Baseline: what waiting costs"),
    P(`If the developer can only wait for firm service (A0), the campus earns nothing until the connection arrives in year ${offers.K1.ycon} and the expected NPV is ${B(A0.npv)} (${B(A0.npv_S3)} in S3). Making the flexible offer available (A1) raises it to ${B(A1.npv)}: waiting three years costs ${bn(costWait, 2)}, ${pct(costWait, A1.npv)} of what the campus is worth when it can be powered at once. The baseline also carries ${M(a0.drop_penalty)} of penalties (scenario S1) for work that arrives before the campus has power. Each year of waiting costs ${M(wtpNo[4])}–${M(wtpNo[0])} (Figure 3, blue bars), more for earlier years because they are discounted less.`),

    H2("5.2 Grid options: flexible and split connections"),
    P(`Flexible service is the best single option. It does not only arrive three years earlier; it is also cheaper in our stylised tariffs. Even against a firm connection that arrives in year 1, flexible service is worth ${M(num(A1.npv) - num(k1y1.npv))} more, because its fixed and upfront charges are ${M(dCharges)} lower in present value while the ${fmt(45)} curtailed hours a year cost only about ${M(curtCost)}: deferrable work moves out of the curtailed hours and only urgent work arriving in them is lost. Adding backup generation (A2) changes nothing: at this level of curtailment no technology recovers its fixed cost in ${fmt(45)} hours a year. By 100 curtailed hours a year plant is built, as a CCGT that runs mostly behind the meter in high-price hours (${fmt(G(cur100, "C"))} MW at 100 h, ${fmt(G(cur500, "C"))} MW at 500 h). The split offer (A3) is worth ${B(ALL.best_K3)}, ${M(flexOverSplit)} less than flexible service: it halves the load exposed to curtailment, but it carries the firm connection's charges. Charged the same as flexible service, the split connection would be worth ${M(splitEqual)} more than flexible service, so the ranking between the two grid designs depends on the tariff, not on the physics.`),

    H2("5.3 Buying speed with onsite generation"),
    P(`With only a firm offer, bridge generation recovers most of the cost of waiting. The model rents ${fmt(G(B1, "R"))} MW of mobile gas for the three years before connection and hands it back (B1), raising expected NPV by ${bn(bridgeGain, 2)}, ${pct(bridgeGain, costWait)} of the gap to flexible service. Rental wins because it is the only option that is both fast and reversible. Owned engines and aeroderivatives (B1o) miss half of year 1 and are only half recovered on resale; they recover ${pct(ownedGain, costWait)} of the gap with ${fmt(num(B1o.G_total))} MW. Fuel cells arrive in time but at $${fmt(8287)}/kW cost about three times as much as the rental per MW-year, and a CCGT cannot arrive before the grid does. A fully islanded campus (B4) needs ${fmt(num(B4.G_total))} MW of engines and rented plant to keep N+1 cover and is worth ${B(B4.npv)}: onsite generation for 15 years costs ${M(bd("B4", "S1").plant_capital)} in capital and ${M(bd("B4", "S1").fuel)} in fuel, against ${M(a1.grid_energy)} of grid energy and ${M(num(a1.fixed_charges) + num(a1.upfront))} of grid charges for flexible service. When flexible service is available, no onsite plant is built in any role (B2, C-All).`),

    H2("5.4 Buying speed from the grid"),
    Fig("figures/fig2_frontier.png", 540, 255),
    Cap("**Figure 2.** Expected NPV against the year the firm connection arrives, by strategy; labels mark where the chosen bridge technology changes. Flexible service and the islanded campus do not depend on the firm date (horizontal lines). Data: outputs/frontier/frontier.csv, outputs/configs/config_table.csv."),
    P(`Figure 2 moves the firm connection from year 1 to year 6. Without onsite plant, NPV falls by ${M(wtpNo[0])} to ${M(wtpNo[4])} for each year of delay, which is the most the developer should pay to bring the connection forward by a year (Figure 3). With rented bridge generation available, the same year is worth only ${M(wtpBr[4])}–${M(wtpBr[0])}, because the bridge already supplies the power and acceleration saves only the rental and its fuel. Bridge power and paying for acceleration are therefore close substitutes. There is no published price for acceleration, but the evidence on interconnection costs gives a sense of scale: the PUCT's SB 6 proposal asks large loads for $50,000 per MW of security plus a $50,000 per MW fee, about $23m for this campus, and incremental upgrade costs in PPL's territory are about $164,000 per MW, about $38m (EDF 2026). Without a bridge, an upgrade payment of that size to gain even one year would pay many times over; with a bridge, it is roughly break-even.`),
    Fig("figures/fig3_wtp.png", 520, 208),
    Cap("**Figure 3.** Maximum willingness to pay to move the firm connection one year earlier: the NPV gain from that year, without and with bridge generation. Data: outputs/frontier/wtp_acceleration.csv."),

    H2("5.5 Uncertainty"),
    P(`The ranking of options is the same in every demand scenario: with all options available the wait-and-see solution chooses flexible service in each of S1, S2 and S3, so the value of the stochastic solution and the expected value of perfect information are both ${M(vss["C-All"].vss)} (also for A0). In the low-demand scenario every option is worth about half what it is worth when demand is as expected (Table 2), but little is stranded, because the options that win are the reversible ones: flexible service has no plant to strand and rented plant goes back at connection. Uncertainty matters only for sizing. With a firm offer and bridge plant (B1), the plan that is optimal for average demand rents ${fmt(num(vss.B1.ev_G_total))} MW instead of ${fmt(num(B1.G_total))} MW and loses ${M(vss.B1.vss)} when evaluated over the scenarios (VSS), while perfect information would be worth only ${M(vss.B1.evpi)} (EVPI). Owned plant does lose more than rented plant in every scenario (${M(num(B1.npv_S3) - num(B1o.npv_S3))} in S3), but the gap comes from its later delivery and resale loss, not from demand risk: it is ${M(num(B1.npv_S1) - num(B1o.npv_S1))} in S1, where the plant is fully used.`),

    H2("5.6 Sensitivity analysis"),
    Fig("figures/fig4_sensitivity.png", 540, 324),
    Cap("**Figure 4.** One-at-a-time sensitivities around the all-options configuration: expected NPV of the best plan under each grid offer, relative to the best plan overall (0 = chosen). Data: outputs/sensitivity/sensitivity.csv."),
    P(`Flexible service remains the best choice in ${nFlexWins} of ${nSens} sensitivity cases (Figure 4). It loses only when its curtailment reaches 1,000 hours a year (about 11% of hours), when the split offer is worth ${M(num(cur1000.best_K3) - num(cur1000.best_K2))} more. The compute margin scales every option's value almost proportionally: halving it or using our proposal's 4.4 times higher revenue changes the NPV from ${B(mx05.all_options_npv)} to ${B(mx44.all_options_npv)} but not the choice; a margin twice the base case makes it worth adding ${fmt(G(mx2, "C"))} MW of CCGT to the flexible connection. Cheap gas ($2/MMBtu) does the same (${fmt(G(gas2, "C"))} MW), while expensive gas ($6) lowers the value of firm service with bridge plant by ${M(num(cfg["C-All"].best_K1) - num(gas6.best_K1))}. Plant lead times are the input that matters most for onsite options: two more years of lead time cut firm service with bridging by ${M(num(ALL.best_K1) - num(lead2.best_K1))} and the islanded campus by ${M(num(ALL.best_K0) - num(lead2.best_K0))}. Doubling the rental rate costs firm service with bridging ${M(num(ALL.best_K1) - num(lease50.best_K1))}; a harsher or likelier low-demand scenario lowers every option by similar amounts.`),
    P(`**Weakest assumption.** We named a constant compute margin over 15 years as the model's weakest assumption (Section 3). If margins instead fall 10% a year, expected NPV falls from ${B(ALL.npv)} to ${B(dec10.all_options_npv)}; at 25% a year, to ${B(dec25.all_options_npv)}. Yet the choice does not change, and the gaps between options barely move: flexible service beats firm service with bridging by ${M(flexOverBridge)} in the base case, ${M(num(dec10.best_K2) - num(dec10.best_K1))} at 10% and ${M(num(dec25.best_K2) - num(dec25.best_K1))} at 25%. The differences between ways of buying speed are earned in the first three years, when the margin has hardly declined; what a falling margin removes is value in later years that every option shares. So the weakest assumption affects how much the campus is worth, but not how it should buy speed.`),
  ];
}

// ---------------------------------------------------------------- section 6
function section6() {
  return [
    H1("6. Discussion"),
    P(`**What changed since the proposal, and why.** The proposal compared two grid offers with one onsite technology and found, implausibly, that onsite plant was never worth building. We traced this to plant lead times that matched the firm connection date, so a bridge could never bridge anything; lead times now come from data and are applied as fractions of a year. We extended the menu to five technologies including rented generation, separated the plant's role (bridge, backup, permanent) from its technology, and added an islanded campus, a split connection modelled on Camus et al. (2025), and an acceleration sweep. We replaced made-up prices and costs with ERCOT, EIA and published figures, and recalibrated the compute margin from gross rental prices to a sourced EBITDA-based margin, which cut the value of speed about 4.4 times without changing the ranking.`),
    P(`**Implications for stakeholders.** For developers, the result is a frontier, not a rule: when a curtailable connection is on offer at tariffs like the ones we assume, it dominates; when only a late firm connection is on offer, rented bridge generation recovers ${pct(bridgeGain, costWait)} of the value of speed, and owned long-lived plant only makes sense if it can be delivered as quickly as rental. For ERCOT and the PUCT under SB 6, the gap between offer menus is what a flexible tariff is worth to a developer: ${bn(costWait, 1)} for this campus against waiting three years, or ${M(flexOverBridge)} against bridging. Utilities designing large-load tariffs set the ranking between flexible and split connections through charges, not physics. For regulators, the willingness to pay for acceleration (about ${M(wtpNo[2])} a year without a bridge) is large compared with the per-MW fees proposed under SB 6, which suggests fees of that size will not deter speed-seeking load; but once bridging is possible the willingness to pay falls to the level of those fees.`),
    P(`**What the model captures and misses.** It captures the timing of power, workload deferral during curtailment, lead times and the owned–rented difference. A careful reader would push back on four things. First, curtailment is assumed known in advance and limited to the highest-price hours; real events are announced at short notice and can last 4–16 hours (Camus et al. 2025), which would make backup plant more valuable. Second, the rental rate is an assumption because none is published; Section 5.6 shows the ranking survives a doubling. Third, grid charges are stylised and drive the comparison between flexible and split connections. Fourth, penalties are charged on work that arrives before the campus has power, which adds to the cost of waiting; without them the expected value of speed would be ${M(expDrop("A0") - expDrop("A1"))} lower. GPU capital costs, common to all options, are left out.`),
    P(`**With another month.** We would make curtailment uncertain within the year (a third stage, or chance constraints on unannounced events), add batteries, which Camus et al. include in their onsite portfolios, and let demand evolve over time with a chance to revisit the plant decision, which would give rented and modular plant a real option value. We would also replace stylised charges with ERCOT's final SB 6 rules, find real lease prices for mobile generation, and model GPU refresh cycles directly.`),
  ];
}

function appendixExtra() { return []; }

module.exports = { section5, section6, contribution, appendixExtra };
