// Builds reports/final_report.docx from data/*.csv, outputs/**/*.csv and outputs/figures/*.png.
// Run scripts/run_experiments.jl and scripts/plot_results.py first.  Usage: node scripts/make_report.js
const fs = require("fs");
const path = require("path");
const { Document, Packer, Paragraph, TextRun, AlignmentType, LevelFormat, PageBreak, Footer, PageNumber } = require("docx");
const C = require("./report_common");
const { csv, dataCsv, num, bn, mUSD, fmt, P, EQ, EQX, H1, H2, Cap, Fig, table } = C;
const S5 = require("./report_results");

// ------------------------------------------------------------------ data
const par = Object.fromEntries(dataCsv("parameters.csv").map((r) => [r.name, r]));
const tech = dataCsv("technologies.csv");
const T = Object.fromEntries(tech.map((r) => [r.i, r]));
const offers = Object.fromEntries(dataCsv("offers.csv").map((r) => [r.k, r]));
const cls = Object.fromEntries(dataCsv("classes.csv").map((r) => [r.j, r]));
const scen = dataCsv("scenarios.csv");
const hours = dataCsv("hours.csv");
const curt = dataCsv("curtailment.csv");
const hK = (k) => curt.filter((r) => r.k === k && num(r.E) > 0).reduce((s, r) => s + num(hours[num(r.t) - 1].w), 0);
const wmean = hours.reduce((s, r) => s + num(r.lambda) * num(r.w), 0) / 8760;
const log = csv("checks/solve_log.csv");
const info = fs.readFileSync(path.join(C.OUT, "checks", "run_info.txt"), "utf8").trim();
const checks = csv("checks/checks.csv");
const maxVars = Math.max(...log.map((r) => num(r.vars)));
const maxCons = Math.max(...log.map((r) => num(r.cons)));
const medSolve = (() => { const s = log.map((r) => num(r.solve_s)).sort((a, b) => a - b); return s[Math.floor(s.length / 2)]; })();
const maxSolve = Math.max(...log.map((r) => num(r.solve_s)));
const wall = Number((info.match(/wall time (\d+)/) || [0, 0])[1]);

// ------------------------------------------------------------------ 1. motivation
const sec1 = [
  H1("1. Motivation and what is already known"),
  P("Speed to power has become the deciding factor for where and how AI data centres get built. The average wait for a new grid connection in the largest US markets is about four years, while the data-centre shell itself takes 18 to 24 months to build (JLL, reported by Coelho 2026). Data centres are a large part of the queue they are stuck in: in October 2025 ERCOT was tracking 205 GW of large-load interconnection requests, more than 70% of them from data centres (Texas Tribune 2025). Each megawatt of AI capacity is estimated to earn $4–12 million a year (Camus et al. 2025), so developers are paying to skip the wait, and time to power is now the industry's headline metric."),
  P("Developers can buy speed in several ways, each with different costs and commitments. Onsite gas can bridge the wait for a grid connection or run alongside it: the first phase of Stargate Abilene, two buildings and more than 200 MW, pairs its grid interconnection with behind-the-meter generation (Data Center Frontier 2025). A developer can instead accept a curtailable connection: Google signed its first demand-response agreements for machine-learning workloads with Indiana Michigan Power and TVA in August 2025, and by March 2026 had written 1 GW of demand response into its utility contracts (Google 2025, 2026). Modelling of six PJM sites finds that a flexible connection plus bring-your-own capacity could bring a 500 MW data centre to full power three to five years sooner (Camus et al. 2025). Or it can pay for network upgrades, which Texas now requires large loads to help fund under Senate Bill 6; the same law lets ERCOT curtail new large loads during firm load shed and procure demand reductions from them (Texas SB 6, 2025)."),
  P("Speed is only worth what the compute it powers will earn, and that is highly uncertain. Workloads may arrive later or smaller than planned, utilisation may fall short, prices may fall as capacity floods in and models become more efficient, and new chip generations can make existing hardware uneconomic within a few years. Meanwhile the ways of buying speed differ in cost and in how far they lock the developer in: owned turbines are sunk for decades, rented generation can be handed back, flexible service gives up compute when the grid is stressed, and upgrade payments are paid upfront and cannot be recovered. If demand comes in high, paying for speed pays off; if it comes in low, the developer has paid a premium to power capacity it cannot fill."),
  P("**What is already known.** Norris et al. (2025) show from the grid's side that 76, 98 and 126 GW of new load could be added across US balancing areas if it accepted curtailment of 0.25%, 0.5% and 1% of its annual energy, about 10 GW of it in ERCOT at 0.5%, with average events of about two hours. Camus et al. (2025) combine system, utility and site models for PJM and find that flexible connections leave grid power available in more than 99% of hours, with onsite resources dispatched 40–70 hours a year. Both studies value speed with a fixed revenue per MW and no demand uncertainty. Li et al. (2026) show how to accredit the capacity of a large load colocated with its own generation and storage, which determines what onsite plant is worth to the system operator. On the operating side, Radovanović et al. (2021) describe how Google shifts temporally flexible workloads within a day, and Conejo et al. (2010) give a linear model of a consumer adjusting hourly load to prices; both inform our treatment of deferrable work. Methodologically we follow Brown et al. (2018), who add options to a cost-optimised energy system one at a time and explain how each changes the result."),
  P("**The gap.** Existing work compares the ways of buying speed on months saved and cost per MWh, or on how much flexible load the grid can absorb. It does not compare them on what they are worth to the developer, and it does not ask how the answer changes when the developer must commit before it knows what its compute will earn. " + S5.contribution()),
];

// ------------------------------------------------------------------ 2. problem statement
const sec2 = [
  H1("2. Problem statement"),
  P(`A developer has a ${fmt(200)} MW (IT) AI campus that will be ready to run in about 18 months. Before it knows how much computing work will arrive, it must decide how to power the campus. It can sign one grid offer: a firm connection that arrives in year ${offers.K1.ycon}; a flexible connection available from year 1 whose whole load can be cut in the ${fmt(hK("K2"))} highest-price hours a year; a split connection with half the load firm from year 1 and the other half curtailable until the firm upgrade arrives; or no grid connection at all. It can also build or rent onsite gas generation from five technologies that differ in cost, efficiency and how quickly they can be delivered, and decide what that plant is for: bridging until the grid arrives, backing up the campus when the grid is curtailed, or running permanently.`),
  P("Once demand is revealed, the developer runs the campus hour by hour: it serves urgent work immediately or loses it, delays deferrable work by up to 12 hours, and chooses between grid power and its own plant. The objective is to maximise expected discounted profit over 15 years, which is compute margin less the cost of grid energy, grid charges, onsite plant and fuel, and penalties for late or lost work. Getting the first-stage choice wrong either loses revenue (too little power too late) or strands capital (plant or grid commitments the campus cannot use). By switching options on and off we measure what each way of buying speed is worth, alone and in combination, and under which conditions each one pays."),
];

// ------------------------------------------------------------------ 3. model
const sec3 = [
  H1("3. Optimization model"),
  P("**Sets and indices.** Grid offers k ∈ K = {K0 no grid, K1 firm, K2 flexible, K3 split}; onsite technologies i ∈ I = {E reciprocating engines, F solid oxide fuel cells, A aeroderivative turbines, C combined cycle, R rented mobile gas}; holding plans p ∈ {keep (held all horizon), ret (retired at grid connection)}; workload classes j ∈ J = {U urgent, D deferrable}, with J^{U} = {U}; scenarios ω ∈ Ω = {S1, S2, S3}; years y ∈ Y = {1,…,15}; hours t ∈ T, 840 modelled hours a year in five representative weeks b, each hour standing for w_{t} hours of the year."),
  P("**Parameters.** Campus: GPUs C; power per busy and idle GPU e, e_{0} (MW); PUE. Work: arrivals A_{jωt} (GPU-h) scaled by the demand level θ_{ωy}; deadline D_{j} (h); margin before power r_{j}, overdue penalty ρ_{j} and drop penalty φ_{j} (USD/GPU-h); revenue multiplier μ_{y} (1 in the base case); scenario probability π_{ω}; discount factor δ_{y} = (1+WACC)^{−y}. Grid offer k: connection year y_{k}; import limit P_{k} (MW); firm share σ_{k}; curtailment indicator E_{kt} ∈ {0,1} and year c_{k} from which the whole offer is firm; fixed charge F_{k} (USD/yr); upfront payment U_{k} (USD); hourly energy price λ_{t} (USD/MWh). Technology i: availability α_{it} (lower in hot hours); delivered share of year y, a_{iy} = min{1, max{0, y − (ℓ_{i} − B)}}, from lead time ℓ_{i} and campus build time B; ramp limit R_{i}; variable cost c_{i} = heat rate × gas price + VOM (USD/MWh); unit size u_{i}; present cost Γ_{ipk} of 1 MW (USD/MW, defined below); cap G^{max}; role flags β^{br}_{i}, β^{bk}_{i}, β^{btm}_{i} ∈ {0,1} for bridge, backup and permanent behind-the-meter use; offer flags that fix z_{k} = 0 when an offer is unavailable."),
  P("**Decision variables.** Stage 1 (before demand is known): z_{k} ∈ {0,1}, 1 if offer k is signed; G_{ip} ≥ 0, onsite capacity of technology i held under plan p (MW, continuous); v_{ip} ∈ {0,1}, 1 if any of technology i is built (used only for the islanded reserve). Stage 2 (each ω, y, t; all continuous, ≥ 0): x_{jωyt} work served, u_{jωyt} work dropped, o_{jωyt} work overdue (GPU-h); S_{jωyt} cumulative work resolved within the week (GPU-h); g_{ipωyt} onsite output (MW); q_{ωyt} grid imports (MW); s_{ωyt} idle GPUs powered down."),
  P("**Objective** (maximise expected discounted profit, USD):"),
  EQ("max  Σ_{ω} π_{ω} Σ_{y} δ_{y} Σ_{t} w_{t} [ μ_{y} Σ_{j} (r_{j} x − ρ_{j} o − φ_{j} u) − Σ_{i,p} c_{i} g_{ip} − λ_{t} q ]  −  Σ_{k} z_{k} ( U_{k} + F_{k} Σ_{y ≥ y_{k}} δ_{y} )  −  Σ_{i,p} Γ_{ipk} G_{ip}"),
  P("Owned plant is charged its capital recovery factor times capex in each horizon year after delivery (the value left after year 15 is its residual) plus fixed O&M while held; if retired at connection it is sold for a share s_{i} of book value, so the remaining annuities are charged at (1 − s_{i}). Rented plant pays a lease per MW-year only in the years it is held and has a role. Γ therefore depends on the offer through y_{k}; because exactly one offer is signed, we solve the problem once per available offer (an LP, or a small MILP when the islanded reserve binaries are present) and keep the best, which is exactly the MILP optimum."),
  P("**Constraints** (for all ω, y, t and blocks b unless stated; τ ∈ b, τ ≤ t):"),
  EQX("S_{jωyt} = Σ_{τ} (x_{jωyτ} + u_{jωyτ}) ≤ θ_{ωy} Σ_{τ} A_{jωτ}", "work cannot be served or dropped before it arrives", "(C1)"),
  EQX("S_{jωyt} + o_{jωyt} ≥ θ_{ωy} Σ_{τ ≤ t−D_j} A_{jωτ}", "work past its deadline is done, dropped or counted overdue", "(C2)"),
  EQX("o_{jωyt} = 0, j ∈ J^{U}", "urgent work is served in the hour it arrives or lost", "(C3)"),
  EQX("S_{jωy,end(b)} = θ_{ωy} Σ_{τ∈b} A_{jωτ}", "all work arriving in a week is resolved by its end", "(C4)"),
  EQX("Σ_{j} x_{jωyt} + s_{ωyt} ≤ C", "no more busy or powered-down GPUs than exist", "(C5)"),
  EQX("PUE [e Σ_{j} x + e_{0} (C − Σ_{j} x − s)] = Σ_{i,p} g_{ip} + q", "power balance: campus load equals onsite output plus imports", "(C6)"),
  EQX("g_{ipωyt} ≤ α_{it} a_{iy} W_{ipk}(y,t) G_{ip}", "plant runs only once delivered, within its role window", "(C7)"),
  EQX("|g_{ipωyt} − g_{ipωy,t−1}| ≤ R_{i} G_{ip}", "ramp limit (binding for fuel cells, 10%/h)", "(C8)"),
  EQX("q_{ωyt} ≤ Σ_{k} z_{k} P_{k} [1(y ≥ y_{k}) − (1−σ_{k}) E_{kt} 1(y_{k} ≤ y < c_{k})]", "imports only under the signed offer, after connection, less curtailment", "(C9)"),
  EQX("s_{ωyt} ≤ C (1 − grid share available)", "idle GPUs may power down only when the grid is unavailable", "(C10)"),
  EQX("Σ_{k} z_{k} = 1;  Σ_{i,p} G_{ip} ≤ G^{max}", "one offer; site limit on onsite capacity", "(C11)"),
  EQX("Σ_{i,p} α^{hot}_{i} G_{ip} − u_{i'} v_{i'} ≥ PUE·e·C  ∀ i'  (if z_{K0} = 1)", "islanded campus keeps N+1: peak met without its largest unit", "(C12)"),
  P("The role window is W_{i,ret,k} = β^{br}_{i} 1(y < y_{k}) for plant retired at connection and W_{i,keep,k} = min{1, β^{br}_{i} 1(y < y_{k}) + β^{bk}_{i} 1(hour t curtailed) + β^{btm}_{i}} for plant that is kept, so the same physical plant can bridge, back up or run permanently depending on which flags an experiment switches on. Plant with only a bridge role is always retired at connection."),
  P("**Problem class and solver.** A two-stage stochastic mixed-integer linear program in extensive form. It is stochastic because the core trade-off is committing to an offer and to plant before demand is known; it is mixed-integer only through the offer choice and the islanded reserve; everything else is linear, so each per-offer problem is an LP or a small MILP. Years with identical operating problems are merged and weighted by their summed discount factors, which is exact. We use Gurobi 12 through JuMP in Julia; HiGHS solves the LP cases but is much slower."),
  P("**What the model deliberately leaves out.** (i) The compute margin is constant over the 15 years: we leave out the decline in GPU-hour prices as capacity floods in and the obsolescence and refresh of GPUs. **We consider this the weakest assumption**, because the value of speed is the margin earned in the early years relative to later ones; Section 5.6 tests it. (ii) Curtailment hours are known in advance, so deferrable work can be planned around them; real events are announced hours ahead. (iii) Prices are exogenous: the campus's own load and generation do not move ERCOT prices, and we do not model ancillary-service or capacity revenue for onsite plant. (iv) Batteries, solar and moving work between sites are left out; deferral within 12 hours is the only workload flexibility. (v) Demand uncertainty is three equally structured scenarios with a constant level over the horizon, and the developer cannot revisit its stage-1 choice. (vi) Grid charges are stylised, and no tax credits or financing structures are modelled. These simplifications keep the model a transparent LP per offer; (ii) and (iv) make flexibility look cheaper, (iii) and (vi) affect all options alike, and (i) is tested directly."),
];

// ------------------------------------------------------------------ 4. data
const pctType = (ty) => tech.filter((r) => r.type === ty).length;
const tTech = table(
  ["", "Recip. engines E", "Fuel cells F", "Aeroderiv. A", "Comb. cycle C", "Rented R"],
  [
    ["Capex (USD/kW)", ...["E", "F", "A", "C"].map((i) => fmt(T[i].capex_per_kW)), "—"],
    ["Fixed O&M / lease (USD/kW-yr)", ...["E", "F", "A", "C"].map((i) => fmt(T[i].fom_per_kW_yr, 1)), fmt(T.R.lease_per_kW_yr) + " lease"],
    ["Heat rate (Btu/kWh)", ...["E", "F", "A", "C", "R"].map((i) => fmt(num(T[i].heat_rate_MMBtu_per_MWh) * 1000))],
    ["VOM (USD/MWh)", ...["E", "F", "A", "C", "R"].map((i) => fmt(T[i].vom, 2))],
    ["Variable cost c_{i} (USD/MWh)", ...["E", "F", "A", "C", "R"].map((i) => fmt(T[i].cG, 1))],
    ["Lead time ℓ_{i} (yr)", ...["E", "F", "A", "C", "R"].map((i) => fmt(T[i].lead_time_yr, 2))],
    ["Share of year 1 available", ...["E", "F", "A", "C", "R"].map((i) => fmt(Math.min(1, Math.max(0, 1 - Math.max(0, num(T[i].lead_time_yr) - num(par.campus_build_yr.value)))), 2))],
    ["Availability normal / hot", ...["E", "F", "A", "C", "R"].map((i) => `${T[i].alpha_normal} / ${T[i].alpha_hot}`)],
    ["Life (yr) / resale share", ...["E", "F", "A", "C"].map((i) => `${T[i].life_yr} / ${T[i].resale_frac}`), "—"],
    ["Source", "EIA AEO2023", "EIA AEO2026; Bloom", "EIA AEO2026", "EIA AEO2026; APPA", "Assumption"],
  ],
  [2260, 1420, 1420, 1420, 1420, 1420], { size: 15 },
);

const sec4 = [
  H1("4. Data and experimental design"),
  P("Table 1 lists the onsite technologies; Appendix Table A1 lists every other input with its value, source and type (Data, Derived, Assumption or Calibrated). Every input is a CSV in the repository's data/ folder with the same source column, and data/SOURCES.md gives the URLs."),
  H2("4.1 Campus and compute"),
  P(`The campus is calibrated to Stargate Abilene phase 1: two buildings and just over 200 MW of IT capacity (Data Center Frontier 2025). It holds ${fmt(par.C.value)} NVIDIA GB200 GPUs at 1.7 kW each, from the NVL72 rack's ~120 kW for 72 GPUs (NVIDIA 2026); idle GPUs draw 0.5 kW. We assume a PUE of 1.15 for a new liquid-cooled build, against an industry average of 1.54 (Uptime Institute 2025), giving a 230 MW facility peak.`),
  H2("4.2 Workloads and revenue"),
  P(`Work is split into urgent inference and agentic work (60% of volume, served in the hour it arrives) and deferrable batch and training work (40%, up to 12 hours late at a 10% penalty per hour). The class shares, deadlines, penalties and the daily arrival shapes (urgent work peaking in the afternoon, batch nearly flat) are assumptions carried over from our proposal; the arrival shapes are smooth, deterministic profiles scaled to 75% average utilisation, not random draws. The margin per GPU-hour is calibrated to Camus et al. (2025): a median $8 million of revenue per MW a year and a 45% EBITDA margin. Because the model charges power explicitly, its margin before power is the EBITDA margin plus the power cost share of revenue (${(100 * num(par.power_share.value)).toFixed(1)}% at 2025 ERCOT prices), which gives $${num(cls.U.r).toFixed(2)} per GPU-hour for urgent and $${num(cls.D.r).toFixed(2)} for deferrable work (in a 5 : 3.5 ratio). At expected demand this is a margin of about $0.78 billion a year before power. Our proposal used gross rental prices of $5.00 and $3.50 with no other costs, about 4.4 times higher; we keep that as a sensitivity.`),
  H2("4.3 Demand scenarios"),
  P(`Three scenarios scale all arrivals by θ: demand as expected (θ = 1, p = 0.5, 75% utilisation), weaker (θ = 0.7, p = 0.3) and disappointing (θ = 0.5, p = 0.2, 37% utilisation). They stand in for the revenue risks of Section 1: slower adoption, lower utilisation and anchor-tenant loss all show up as fewer GPU-hours sold. The scenario structure is an assumption; Section 5.6 varies the severity and probability of the low case.`),
  H2("4.4 Grid offers"),
  P(`The firm offer K1 connects in year ${offers.K1.ycon}, three years after the campus is ready, in line with the four-year national average wait. The flexible offer K2 connects in year 1 but its whole load can be cut in the highest-price hours; we use ${hK("K2").toFixed(1)} hours a year, the full-load equivalent of the 0.5% curtailment rate in Norris et al. (2025). The split offer K3 follows the firm plus conditional-firm design of Camus et al. (2025), whose constrained sites had 31–65% of load firm and the rest curtailed 40–70 hours a year until network upgrades were complete: half the load is firm from year 1, the other half is curtailed in ${hK("K3").toFixed(1)} hours a year, and the whole connection becomes firm when K1's would arrive. Fixed charges (K1 and K3 $${num(offers.K1.F) / 1e6}m a year, K2 $${num(offers.K2.F) / 1e6}m, from connection) and upfront payments ($${num(offers.K1.U) / 1e6}m, $${num(offers.K2.U) / 1e6}m) are stylised; for scale, the PUCT's SB 6 proposal asks for $50,000 per MW of security plus a $50,000 per MW fee (EDF 2026), about $23m for this campus. K0 has no grid and must keep N+1 onsite capacity.`),
  H2("4.5 Electricity prices and curtailment hours"),
  P(`Grid energy is priced at the ERCOT day-ahead hub average (HB_HUBAVG) for every hour of 2025 (ERCOT report NP4-180-ER). We model five weeks: the week with the most of the year's 100 highest-price hours (week of 17 February, weight 1), and for each season the week whose price duration curve and daily shape are closest to the season's, weighted to fill the year. The weighted mean is $${wmean.toFixed(1)}/MWh against an actual $33.5/MWh (Appendix Figure A1). Curtailment falls in the highest-price modelled hours, which mostly lie in the February stress week; this matches the grid-stress hours in which curtailment would be called.`),
  H2("4.6 Onsite generation technologies"),
  P(`Costs and heat rates come from the EIA's Assumptions to the Annual Energy Outlook 2026 (fuel cells, aeroderivative, combined cycle; 2025 dollars) and, for reciprocating engines, which AEO2026 no longer lists, from AEO2023 (2022 dollars). EIA's construction lead times (two years for engines and aeroderivatives) do not include today's turbine backlog; for combined cycle we use five years, since Wood Mackenzie finds 2030 or later is the earliest new combined-cycle capacity can come online (APPA 2025). Fuel cells use Bloom Energy's claim of delivery in as little as 90 days (0.25 years) with EIA's cost of $${fmt(T.F.capex_per_kW)}/kW. Rented mobile gas has no capex; no lease rate is published, so we assume $25/kW-month including O&M, aeroderivative efficiency and a three-month lead time. Owned plant sold at connection recovers 50% of its book value (0% for combined cycle). With an 18-month campus build, plant with a two-year lead time is available for half of year 1.`),
  Cap("**Table 1.** Onsite technologies. Variable cost at the base gas price; availability in hot hours (June–September afternoons) is an assumption."),
  tTech,
  H2("4.7 Fuel and financial parameters"),
  P(`Gas costs $${par.gas_price.value}/MMBtu, the EIA's November 2026 forecast of the 2026 Henry Hub price (EIA 2026b). Cash flows are discounted at 8%, the rate Camus et al. use, over 15 years; plant capex is annualised at the same rate over a 20-year life (30 for combined cycle).`),
  H2("4.8 Experimental design"),
  P("Following Brown et al. (2018), every experiment is the same model with options switched on or off. Branch A adds grid options cumulatively to the baseline A0 (firm only, wait three years, no plant): the flexible offer (A1), backup generation (A2) and the split offer (A3). Branch B buys speed with onsite generation instead: a firm connection with bridge plant of any technology (B1), owned only (B1o) or rented only (B3); flexible service with bridge and backup plant and no firm offer (B2); and a fully islanded campus (B4). Branch C buys speed from the grid by moving the firm connection year from 1 to 6, which gives the most a developer would pay per year of acceleration. C-All makes every option available. For each configuration we report expected NPV, NPV in each scenario, the stage-1 decisions and the year of first revenue, and for A0, B1 and C-All the value of the stochastic solution (VSS) and the expected value of perfect information (EVPI). Sensitivities vary one input at a time around C-All."),
  P(`Each per-offer problem has up to ${fmt(maxVars)} variables and ${fmt(maxCons)} constraints (15 merged years when the margin declines each year); the median solve takes ${medSolve.toFixed(0)} s and the longest ${maxSolve.toFixed(0)} s. The full set of ${log.length} solves runs from one driver script in ${Math.round(wall / 60)} minutes on ${info.split("machine ")[1].split(";")[0]}. ${checks.filter((c) => c.pass === "true").length} of ${checks.length} model checks pass, including exact reproduction of our earlier model's results and exact year aggregation.`),
];

// ------------------------------------------------------------------ 7, references, appendix
const sec7 = [
  H1("7. Division of labor"),
  P("[To be completed by Max and Andres: who did what, and a plain statement that contributions were not equal.]"),
];

const refs = [
  "APPA (2025). P. Ciampoli, With gas-fired generation surging, gas turbine backlogs come to the forefront. American Public Power Association, 16 July. https://www.publicpower.org/periodical/article/with-gas-fired-generation-surging-gas-turbine-backlogs-come-forefront",
  "Birge, J. R., Louveaux, F. (2011). Introduction to Stochastic Programming, 2nd ed. Springer.",
  "Bloom Energy (2026). Data center power. https://www.bloomenergy.com/industries/data-center-power/",
  "Brown, T., Schlachtberger, D., Kies, A., Schramm, S., Greiner, M. (2018). Synergies of sector coupling and transmission reinforcement in a cost-optimised, highly renewable European energy system. Energy 160, 720–739.",
  "Camus Energy, encoord, Princeton ZERO Lab (2025). Flexible Data Centers: A Faster, More Affordable Path to Power. December. https://www.rtoinsider.com/wp-content/uploads/2025/12/Whitepaper-dec-2025.pdf",
  "Coelho, N. (2026). How long it actually takes to power a data center in 2026. ConstructionOwners, 1 July (citing JLL 2026 Global Data Center Outlook). https://www.constructionowners.com/insights/how-long-it-actually-takes-to-power-a-data-center-in-2026-a-u-s-market-by-market-reality-check",
  "Conejo, A. J., Morales, J. M., Baringo, L. (2010). Real-time demand response model. IEEE Transactions on Smart Grid 1(3), 236–242.",
  "Data Center Frontier (2025). Crusoe adds 4.5 GW natural gas to fuel AI, expands Abilene data center to 1.2 GW. 24 March. https://www.datacenterfrontier.com/hyperscale/article/55276169/",
  "EDF (2026). Comments of Environmental Defense Fund, PUCT Project No. 58481 (large load interconnection standards), item 172, 17 April. https://interchange.puc.texas.gov/Documents/58481_172_1623901.PDF",
  "EIA (2023). Cost and performance characteristics of new generating technologies, Annual Energy Outlook 2023. https://www.eia.gov/outlooks/archive/aeo23/assumptions/pdf/elec_cost_perf.pdf",
  "EIA (2026a). Assumptions to the Annual Energy Outlook 2026: Electricity Market Module, Table 3. https://www.eia.gov/outlooks/aeo/assumptions/pdf/EMM_Assumptions.pdf",
  "EIA (2026b). Short-Term Energy Outlook, 10 November 2026. https://www.eia.gov/outlooks/steo/",
  "ERCOT (2026). DAM settlement point prices, report NP4-180-ER, 2025. https://www.ercot.com/mp/data-products/data-product-details?id=NP4-180-ER",
  "Google (2025). How we're making data centers more flexible to benefit power grids. 4 August. https://blog.google/inside-google/infrastructure/how-were-making-data-centers-more-flexible-to-benefit-power-grids/",
  "Google (2026). A new milestone for smart, affordable electricity growth. 19 March. https://blog.google/innovation-and-ai/infrastructure-and-cloud/global-network/demand-response-data-center-milestone/",
  "Li, S., Tong, L., Mount, T. D. (2026). Risk-based capacity accreditation of resource-colocated large loads in capacity markets. arXiv:2511.17715.",
  "Norris, T. H., Profeta, T., Patino-Echeverri, D., Cowie-Haskell, A. (2025). Rethinking Load Growth: Assessing the Potential for Integration of Large Flexible Loads in US Power Systems. NI R 25-01, Nicholas Institute, Duke University.",
  "NVIDIA (2026). DGX GB200 User Guide: Hardware. https://docs.nvidia.com/dgx/dgxgb200-user-guide/hardware.html",
  "Radovanović, A. et al. (2021). Carbon-aware computing for datacenters. arXiv:2106.11750.",
  "Texas SB 6 (2025). Senate Bill 6, 89th Legislature, enrolled. https://capitol.texas.gov/tlodocs/89R/billtext/html/SB00006F.htm",
  "Texas Tribune (2025). 'Rapid explosion' of data centers causes planning struggles for Texas power grid. 30 October. https://www.texastribune.org/2025/10/30/texas-ercot-power-grid-data-centers-puc/",
  "Uptime Institute (2025). Global Data Center Survey 2025.",
];

function appendixTable() {
  const rows = [];
  const add = (sym, desc, val, unit, src, type) => rows.push([sym, desc, val, unit, src, type]);
  add("C", "GPUs", fmt(par.C.value), "GPUs", "200 MW ÷ 1.7 kW", "Derived");
  add("e", "Power per busy GPU", "1.7", "kW", "NVIDIA (2026): ~120 kW per 72-GPU rack", "Data");
  add("e_{0}", "Power per idle GPU", "0.5", "kW", "~30% of busy", "Assumption");
  add("PUE", "Power usage effectiveness", "1.15", "–", "New liquid-cooled build (Uptime 2025 average 1.54)", "Assumption");
  add("θ, π", "Demand levels, probabilities", "1.0/0.7/0.5; 0.5/0.3/0.2", "–", "Proposal", "Assumption");
  add("—", "Utilisation at θ = 1", "75", "%", "Proposal", "Assumption");
  add("—", "Urgent / deferrable share", "60 / 40", "%", "Proposal", "Assumption");
  add("D_{j}", "Deadline", "0 / 12", "h", "Proposal", "Assumption");
  add("—", "Revenue per MW-yr; EBITDA margin", "8.0; 45", "USD m; %", "Camus et al. (2025), p. 25", "Data");
  add("r_{j}", "Margin before power, U / D", `${num(cls.U.r).toFixed(3)} / ${num(cls.D.r).toFixed(3)}`, "USD/GPU-h", "(EBITDA + power share) × revenue per GPU-h; 5 : 3.5 ratio", "Calibrated");
  add("ρ_{j}, φ_{j}", "Overdue (per h) / drop penalty", "10% / 25% of r", "USD/GPU-h", "Proposal", "Assumption");
  add("λ_{t}", "Grid energy price", `mean ${wmean.toFixed(1)}`, "USD/MWh", "ERCOT 2025 DAM, HB_HUBAVG", "Data");
  add("y_{K1}", "Firm connection year", offers.K1.ycon, "year", "~4-yr average wait (Coelho 2026)", "Assumption");
  add("H_{K2}", "Flexible curtailment", hK("K2").toFixed(1), "h/yr", "0.5% of hours (Norris et al. 2025)", "Data");
  add("σ_{K3}, H_{K3}", "Split: firm share; curtailment", `0.5; ${hK("K3").toFixed(1)}`, "–; h/yr", "Camus et al. (2025): 31–65% firm, 40–70 h/yr", "Data");
  add("P_{k}", "Import limit", "230", "MW", "Facility peak", "Derived");
  add("F_{k}", "Fixed charge K1, K3 / K2", "24 / 12", "USD m/yr", "Proposal (stylised)", "Assumption");
  add("U_{k}", "Upfront K1, K3 / K2", "100 / 40", "USD m", "Proposal (stylised); cf. EDF (2026)", "Assumption");
  add("B", "Campus build time", par.campus_build_yr.value, "yr", "18–24 months (Coelho 2026)", "Assumption");
  add("—", "Gas price", par.gas_price.value, "USD/MMBtu", "EIA (2026b), Henry Hub 2026", "Data");
  add("WACC", "Discount rate", "8", "%", "As in Camus et al. (2025)", "Assumption");
  add("|Y|", "Horizon", "15", "yr", "Proposal", "Assumption");
  add("G^{max}", "Onsite capacity cap", "300", "MW", "~130% of peak", "Assumption");
  add("—", "Hot hours", "12:00–19:59, Jun–Sep", "–", "—", "Assumption");
  add("u_{i}", "Unit size E/F/A/C/R", "10 / 0.3 / 34 / 300 / 2.5", "MW", "Aeroderivative: GE LM2500XPRESS; others assumed", "Assumption");
  return table(["Symbol", "Description", "Value", "Unit", "Source", "Type"], rows, [900, 2300, 1700, 1000, 2660, 800], { size: 14 });
}

const appendix = [
  new Paragraph({ children: [new PageBreak()] }),
  H1("Appendix"),
  Cap("**Table A1.** Input parameters other than the technology data in Table 1. Every row is backed by a CSV in data/ with the same source; data/SOURCES.md gives URLs. Type: Data (taken from a source), Derived (computed from sourced data), Calibrated (fitted to a sourced benchmark), Assumption (our choice, defended in Section 4)."),
  appendixTable(),
  Fig("figures/figA1_prices.png", 560, 224),
  Cap("**Figure A1.** ERCOT 2025 day-ahead prices (HB_HUBAVG): all hours ranked by price, against the five modelled weeks weighted to the year. Data: data/ercot_dam_2025.csv, data/hours.csv."),
  ...S5.appendixExtra(),
];

// ------------------------------------------------------------------ document
const doc = new Document({
  creator: "Max Glanville and Andres Garcia Angulo",
  title: "What is speed to power worth?",
  styles: {
    default: { document: { run: { font: "Arial", size: C.SZ } } },
    paragraphStyles: [
      { id: "Heading1", name: "Heading 1", basedOn: "Normal", next: "Normal", quickFormat: true,
        run: { font: "Arial", size: 26, bold: true, color: "1F3864" }, paragraph: { spacing: { before: 200, after: 80 }, keepNext: true, outlineLevel: 0 } },
      { id: "Heading2", name: "Heading 2", basedOn: "Normal", next: "Normal", quickFormat: true,
        run: { font: "Arial", size: 22, bold: true, color: "1F3864" }, paragraph: { spacing: { before: 120, after: 40 }, keepNext: true, outlineLevel: 1 } },
    ],
  },
  numbering: { config: [{ reference: "bul", levels: [{ level: 0, format: LevelFormat.BULLET, text: "•", alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 360, hanging: 260 } } } }] }] },
  sections: [{
    properties: { page: { size: { width: 12240, height: 15840 }, margin: { top: 1440, bottom: 1440, left: 1440, right: 1440 } } },
    footers: { default: new Footer({ children: [new Paragraph({ alignment: AlignmentType.CENTER, children: [new TextRun({ children: [PageNumber.CURRENT], size: 18 })] })] }) },
    children: [
      new Paragraph({ alignment: AlignmentType.CENTER, spacing: { after: 40 }, children: [new TextRun({ text: "What is speed to power worth? Buying time to power for an AI data centre under demand uncertainty", bold: true, size: 30 })] }),
      new Paragraph({ alignment: AlignmentType.CENTER, spacing: { after: 160 }, children: [new TextRun({ text: "Max Glanville and Andres Garcia Angulo · MIT 15.S09 Optimization of Energy Systems · Final report, December 2026 · Code and data: https://github.com/pointbreak71/dc-research-project", size: 18, color: "444444" })] }),
      ...sec1, ...sec2, ...sec3, ...sec4, ...S5.section5(), ...S5.section6(), ...sec7,
      H1("References"),
      ...refs.map((r) => new Paragraph({ spacing: { after: 50 }, indent: { left: 360, hanging: 360 }, children: [new TextRun({ text: r, size: 18 })] })),
      new Paragraph({ spacing: { before: 120 }, children: [new TextRun({ text: "AI use: we used Claude (Anthropic) to help write and debug the model code, gather and check sources, build the figures and draft text; we reviewed and are responsible for all of it.", italics: true, size: 18 })] }),
      ...appendix,
    ],
  }],
});

const outFile = path.join(C.PROJ, "reports", "final_report.docx");
fs.mkdirSync(path.dirname(outFile), { recursive: true });
Packer.toBuffer(doc).then((buf) => { fs.writeFileSync(outFile, buf); console.log("wrote", outFile); });
