# Change log: `15s09-project` → `final-proj-v2`

The starting point is `../15s09-project` (model `src/model.jl`, data `scripts/generate_data.jl`,
results `scripts/solve_final.jl`; last committed as 4ef672c plus the uncommitted "final" run with
ERCOT prices, engines and fuel cells). Nothing in `../15s09-project` was modified.

## Model (`src/model.jl`)

| # | Change | Why |
|---|---|---|
| M1 | **Option flags** (`Options`): `firm`, `flexible`, `split`, `island`, `accelerate`, and per technology `bridge`, `backup`, `btm`. Disabled options are fixed to zero (offers are not enumerated; plant plans that can never run have G fixed to 0). Every experiment is the same model with flags on or off. | Instructions §2.1. |
| M2 | **Technology menu** extended from {engines, fuel cells} to {reciprocating engines E, solid oxide fuel cells F, aeroderivative turbines A, combined-cycle C, rented mobile gas R}. Each has capex, FOM, lease, life, resale share, heat rate, VOM, availability (normal/hot), ramp, lead time, unit size, minimum build. Variable cost = heat rate × gas price + VOM (gas price is now a parameter). | §2.2. |
| M3 | **Ownership and cost treatment.** Owned: capex annualised with the capital recovery factor at the WACC over the economic life, charged in every horizon year from delivery (the value left after year 15 is the residual value), plus FOM while held. Rented: lease per MW-yr, paid only in (shares of) years the plant is held and has a role. Previously one annual payment IG per MW-yr was charged in years 1..15 regardless of delivery. | §2.2; makes rented plant reversible and stops charging plant before it exists. |
| M4 | **Holding plans** `G[i, :keep]` (held all horizon) and `G[i, :ret]` (retired at connection: owned plant sold for `resale` × book value — the remaining annuities are charged at (1 − resale); rented plant returned). A plant with only a bridge role is always `:ret`. | §2.3: bridge capex treatment after the bridge period. |
| M5 | **Roles by dispatch window**: `g ≤ α·avail·window·G`, window(keep) = min(1, a_bridge·1(y<ycon) + a_backup·1(t curtailed) + a_btm), window(ret) = 1(y<ycon). | §2.3 generalised dispatch constraint. |
| M6 | **Lead times from data**: plant is ordered at the commitment date, the campus is ready `B = 1.5` years later (start of year 1), and plant i is available for the share `clamp(y − max(0, ℓ_i − B), 0, 1)` of year y. Previously each technology had an integer first year (engines 2, fuel cells 1). | §2.3 "known bug": lead times must come from data; fractional years avoid rounding a 2-year lead time to a whole extra year. |
| M7 | **Offers**: K0 no grid (islanded; requires N+1: hot-hour firm capacity less the largest unit of any built technology ≥ peak load, using binaries per plan); K3 split (firm share φ always, conditional share curtailed in its H hours until `convert_year`, then fully firm); K1 acceleration offers (earlier connection year for an extra upfront payment; only active if a cost per year is given — none is, see OPEN_QUESTIONS). Curtailment generalised to `curt = (1 − φ_k)·mask_k,t` while not yet converted. | §2.3, §2.4. |
| M8 | **Fixed grid charges from connection.** F_k is now charged only in years the offer is connected (previously from year 1, i.e. K1 paid 3 years of charges before it delivered any power). | Charges such as transmission/demand charges apply to service actually received; matters for the acceleration WTP. |
| M9 | **Minimum build sizes** (semi-continuous capacity, binaries) — data column present, all zero in the base case. | §2.2 "minimum unit size if relevant". |
| M10 | **Revenue multiplier by year μ_y** (default 1) used for the weakest-assumption sensitivity (compute margin decline). Penalties scale with μ too. | §4 sensitivities. |
| M11 | **Solution by offer enumeration**: each allowed offer is solved as its own LP/MILP and the best kept. This equals the MILP optimum because the offer binary only selects which offer's data apply. | Speed; exact. |
| M12 | Dispatch variables are created only for usable plant plans; solve log (size, build and solve time) recorded. | Run time (~30 min budget). |
| M13 | `legacy` mode: if the data files are in the previous format, costs are charged as before. `test/legacy_check.jl` reproduces the previous version's K1 (no plant) $14.123bn, K2 (no plant) $22.934bn and K1 owned plant $22.290bn / 176.5 MW fuel cells to < 1e-5 relative. | §2: confirm the baseline still reproduces after each change. |

Unchanged: campus size (200 MW IT, 117,600 GPUs, PUE 1.15), workload classes (urgent 60% / deferrable
40%, 12 h deadline), scenario structure (θ = 1.0/0.7/0.5, p = 0.5/0.3/0.2), constraints C1–C6, the
power-down rule for idle GPUs, representative weeks from ERCOT 2025, year aggregation.

## Data (`scripts/generate_data.jl`)

| # | Change | Why |
|---|---|---|
| D1 | **Compute margin recalibrated.** r_U = $1.14, r_D = $0.80 per GPU-hour (was $5.00 / $3.50). Derived from Camus et al. (2025): $8m revenue per MW-yr (median of $4–12m) and a 45% EBITDA margin; the model's r is the margin before power costs = EBITDA margin + power cost share (3.45% at ERCOT 2025 prices). The urgent:deferrable ratio (5:3.5) and the penalty shares are kept. The old values appear as a sensitivity ("×4.4"). | The previous values were unsourced gross rental prices with no costs other than power, so they overstated the value of speed ~4×. Flagged in OPEN_QUESTIONS. |
| D2 | Plant costs from **EIA AEO2026** Table 3 (fuel cells $8,287/kW, aeroderivative $2,275/kW, CC $1,086/kW) and **EIA AEO2023** (reciprocating engines $2,240/kW). Fuel cells were $4,000/kW (unsourced). | Sourced values. |
| D3 | Gas price $3.37/MMBtu (EIA STEO Nov 2026, Henry Hub 2026); was $3.75 (unsourced). | Sourced value. |
| D4 | Lead times: engines 2 y and aeroderivatives 2 y (EIA), fuel cells 0.25 y (Bloom "as little as 90 days"), CCGT 5 y (turbine backlog: 2030+ earliest, Wood Mackenzie via APPA), rented 0.25 y (assumption). Campus build 1.5 y. | §2.3. |
| D5 | Offers: K0 and K3 added. K3: firm share 50%, conditional share curtailed 73 h/yr (target 70, Camus et al.'s 40–70 h/yr upper end) until year 4, then fully firm; K1's charges. | §2.4. |
| D6 | Source and type columns on every CSV; `data/SOURCES.md`. | §3. |

## Experiments and outputs

`scripts/solve_final.jl` (layers 1–3) is replaced by `scripts/experiments.jl` + `scripts/run_experiments.jl`
(configuration table A0–C-All, interconnection-wait frontier and acceleration WTP, one-at-a-time
sensitivities, checks), run in parallel worker processes. Outputs in `outputs/<experiment>/`.

---

# Version 3 (3 Dec 2026): model rebuilt to match the report draft `final_report_adjusted2.docx`

| Change | Why |
|---|---|
| Offers reduced to K1 firm (connects at the start of year 5) and K2 flexible (connects in year 1, fully cut in the 144 highest-price hours a year). K0, K3 and acceleration removed. | Report Section 4.3.2 and Table 1. |
| Technologies: reciprocating engines, aeroderivative turbines, industrial simple-cycle turbines, fuel cells, combined cycle (rented plant removed). Costs per Table 1 (fuel cells at EIA base overnight $7,818/kW, combined cycle at a market $2,200/kW), gas $3.75/MMBtu. | Table 1. |
| Capacity G_(i,s) by construction start year s ∈ {1, y_k}; commissioned after lead time L_i (1/1/1/0/4 years); paid (CRF × capex + FOM) from commissioning to the end of the horizon. No roles, retire/resale or lease. | Section 4.2, 4.4, 4.5. |
| Wear cost on hour-to-hour output changes (r⁺, r⁻): $23 / $74 / $56 per MW ramped for aeroderivative / simple-cycle / combined cycle (Kumar et al. 2012); ramp limit 10%/h for fuel cells. | Section 4.5–4.6, 5.2. |
| Revenue back to $5.00 / $3.50 per GPU-hour (the v2 EBITDA recalibration is dropped). Fixed grid charge charged over the whole horizon. | Section 4.3.4, 4.5. |
| GPUs: whole fleet on whenever there is grid supply; idle GPUs may be switched off only in hours with no grid supply. Report C5/C6 text and variable list edited to say so. | Agreed with Max (3 Dec): the report's "always on" made the no-generation runs infeasible. |
| Report Section 6 corrected to the Table 1 base case (firm in year 5, 144 curtailed hours). | Internal consistency. |
| Experiments rebuilt around Section 6 (Steps 1–5, urgent share 40–80%, compute margin ±50%, wear cost). | Section 6. |

---

# Version 4 (4 Dec 2026): model rebuilt to match `final-project.docx`

| Change | Why |
|---|---|
| Construction may start in any year 1–15 (was {1, y_k}). Γ_(i,s) = δ_s K_i + f_i Σ_{y ≥ s+L_i} δ_y: capital paid in full at construction start, fixed O&M from commissioning (was annualised capex). Site limit on capacity in service. | Section 4.5.1. |
| GPUs: powered-on GPUs n_t, with b_t ≤ n_t ≤ C; GPUs may be switched off in any hour (was: whole fleet on whenever there is grid supply). | C5–C6. |
| On-site generation as a linear relaxation of unit commitment: online capacity m, minimum stable load μ (0.3/0.4/0.5/0.5/0.5), start-ups σ with a start-up cost c^S (0/46/147/0/113 USD per MW started, Kumar et al. 2012 × 1.43), ramping d⁺/d⁻ (cost 0; ramp limit 10%/h for fuel cells). Blocks are cyclic. Replaces the v3 wear cost per MW ramped. | C7–C11, appendix. |
| Representative weeks weighted 1 (peak-stress week) and 12.75 (each seasonal week). Hot hours are 12:00–20:00 in the summer and peak-stress weeks. | Appendix. |
| Arrivals: class share × 0.75 C × [1 + 0.2 sin(2π(h − 9)/24)] (no weekday/weekend shape; same profile for both classes). | Appendix. |
| Fixed O&M taken at the appendix's rounded values (39.6/10.0/7.2/37.8/16.2 USD/kW-yr). | Appendix. |
| Experiments replaced by Section 5.2: (1) firm vs flexible without generation; (2) with generation and the generation mix; (3) curtailed hours 0–2,190 and urgent share 0–100% (10-point steps), with and without generation. | Section 5.2. |
| Report builder: results inserted under the three Section 6 headings of `reports/final-project.docx` → `reports/final-project-results.docx`. v3 builder in `scripts/archive/`. v3 outputs in `outputs/archive_v3/`. | — |
