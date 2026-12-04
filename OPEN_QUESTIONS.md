# Open questions for Max (version 3, 3 Dec 2026)

Items specific to the report draft `final_report_adjusted2.docx` and the results added in
`final_report_adjusted3.docx`:

1. **Construction start years.** The report allows any start year s ∈ S ⊆ Y; the runs use S = {1, y_k}
   (build now, or when the grid connection arrives). A sentence saying so was added to Section 4.2.
2. **Bridge plant keeps running.** Under the firm offer the model's 176 MW of fuel cells keep running
   after the grid arrives (about 64% capacity factor over 15 years) because they are cheaper than the
   average grid price. So the "bridge" is in effect permanent behind-the-meter supply. Worth a line in
   the discussion.
3. **Simple-cycle backup also runs outside curtailed hours** (about 780 full-load hours a year against
   144 curtailed hours), in high-price hours, because plant role is not fixed in this formulation.
4. **Break-even curtailment hours are very large** (4,330 h/yr against a year-5 firm connection),
   because at $5/$3.50 per GPU-hour a year of lost compute dwarfs any curtailment cost.
5. **Section 4.9 (what the model leaves out), Sections 2 and 9-style discussion, and references are
   still empty in the draft.**

---

Earlier notes (version 2), kept for reference:

# Open questions for Max

Decisions I made that you should confirm, and every input I could not source. Ordered by how much
they move the results.

## Decisions to confirm

1. **Compute margin recalibrated (biggest change).** The previous version used $5.00 / $3.50 per
   GPU-hour as revenue with no costs other than power. I replaced it with a margin before power
   costs calibrated to Camus et al. (2025, p. 25): $8m revenue per MW-yr (their median of $4–12m)
   × (45% EBITDA margin + 3.45% power cost share) → r_U = $1.14, r_D = $0.80 per GPU-hour. This cuts
   the value of compute (and hence of speed) by ~4.4×. The old values are run as the sensitivity
   "compute margin ×4.4". Caveats: Camus's 45% EBITDA is benchmarked on colocation firms (Iron
   Mountain, Equinix), and EBITDA excludes GPU depreciation. If you prefer the old values or a
   different margin, change `REV_PER_MW` / `EBITDA` in `scripts/generate_data.jl`.
2. **Weakest assumption named in Section 3:** the compute margin is constant for 15 years (no
   price decline, no GPU obsolescence or refresh). Sensitivity: margin falls 10/20/30% a year.
   Alternative candidates: curtailment hours known in advance; stylised arrival profiles.
3. **Split offer K3 definition:** firm share fixed at 50% (Camus sites: 154–326 MW firm of 500 MW,
   i.e. 31–65%), conditional share curtailed in the 73 highest-price modelled hours per year (Camus:
   40–70 h/yr) until year 4, when the full connection becomes firm. Charges equal to K1's. Fixed
   menu, not a stage-1 decision.
4. **Owned bridge plant after connection:** sold for 50% of book value (engines, fuel cells,
   aeroderivatives; CCGT 0%). Assumption; sensitivity at 0% (sunk).
5. **Fixed grid charges now start at connection** (previously from year 1). This lowers K1's NPV
   by less than the 3 years of charges it used to pay before connection, i.e. raises it.
6. **Campus build time 1.5 years** (midpoint of 12–24 months) sets which plant arrives in year 1.
7. **Acceleration cost:** no credible cost curve for buying an earlier connection exists, so the
   acceleration flag is left off in C-All and only the willingness to pay is reported (as the
   instructions say). Evidence for comparison: the PUCT SB 6 proposal sets a $50,000/MW refundable
   security plus a $50,000/MW non-refundable fee (EDF comments, PUCT Project 58481, item 172,
   17 Apr 2026, https://interchange.puc.texas.gov/Documents/58481_172_1623901.PDF), and PPL
   (Pennsylvania) incremental transmission upgrade costs of ~$164,000/MW cited in the same filing.
   These are costs of connecting, not of connecting sooner.
8. **Solution method:** offers are enumerated (one model per offer) instead of one monolithic MILP.
   This is exact; the report says so.

## Inputs without a credible source (kept or assumed)

| Input | Value | Status |
|---|---|---|
| Rented mobile gas lease | $25/kW-month ($300/kW-yr) incl. O&M | **No published rate found** (VoltaGrid, APR, Aggreko publish none). Sensitivity at $50/kW-month. |
| Rented plant performance | aeroderivative heat rate and VOM | Assumption |
| Unit sizes for N+1 | engines 10 MW, fuel cells 0.3 MW, aero 34 MW, CCGT 300 MW (one unit), rented 2.5 MW | Aero from GE's 29 LM2500XPRESS ≈ 1 GW (search snippet, Cleanview, paywalled); others assumptions |
| Hot-hour derating | engines 0.92, aero 0.88, CCGT 0.90, fuel cells 0.98 | Assumption (EIA applies regional ambient multipliers but publishes no factor) |
| Economic life | 20 y (CCGT 30 y) | Assumption |
| Grid offer charges F, U | K1/K3 $24m/yr, $100m; K2 $12m/yr, $40m | Stylised (previous version); compare SB 6 evidence above |
| Firm connection year | 4 | ~4-yr average wait (JLL 2026 via ConstructionOwners; JLL report not opened) |
| Idle GPU draw e0 | 0.5 kW | Assumption (previous version) |
| PUE | 1.15 | Assumption for a new liquid-cooled build; Uptime 2025 global average 1.54 (search snippet) |
| Utilisation 75%, urgent share 60%, deadlines, penalties, arrival shapes, hot hours | — | Assumptions (previous version) |
| Scenarios θ and p | 1.0/0.7/0.5, 0.5/0.3/0.2 | Assumption (previous version) |
| WACC | 8% | Assumption, same as Camus et al. |
| Gmax | 300 MW | Assumption (previous version) |

## Section 1 facts not verified from the original page

- Rabobank, "The sprint" (June 2026): BTM $100–165/MWh vs grid $90–95/MWh. The page blocks
  automated access (HTTP 403); the figures come from search-result text only. Please open it and
  confirm before citing.
- "Roughly 56 GW of onsite capacity planned as of early 2026, about 30% of planned US data centre
  builds": the 56 GW figure appears to be Cleanview's (46 sites), cited by Introl, not Rabobank; the
  30% share was not found. Rabobank's own figure is ">130 GW of energy resources proposed". I left
  this sentence out of the draft; please supply the source you had in mind.
- Stargate Abilene ~360 MW of onsite turbines (5 GE LM2500XPRESS plus Solar Titan 350): Cleanview's
  report is paywalled and DCD/Tom's Hardware could not be read. Data Center Frontier (opened)
  confirms phase 1 = two buildings, >200 MW, grid interconnect paired with behind-the-meter
  resources. The draft uses only the confirmed facts.
- xAI Memphis bridge turbines: not verified from an opened page; the draft mentions xAI without a
  number.
- "Interconnection takes 36 to 84 months": only the JLL 4-year national average and ~7 years in
  Northern Virginia (search text) were found; the draft cites the 4-year average.

## Files the instructions point to that I could not find

- The Brown et al. (2018) paper is not in `../labs/` (searched the whole course folder). I used its
  structure as described in the instructions (short data subsections, a big parameter table, a
  configuration table with ticks and two result columns, options added one at a time). The
  reference (Energy 160, 720–739) is from memory: please check the page numbers.

## Results that hinge on an assumption (please review)

- **Flexible vs split ranking is set by the stylised charges.** With K1's charges the split offer
  is worth $146m less than flexible service; charged like flexible service it would be worth
  $17m more. Flexible service even beats a year-1 firm connection ($147m), purely because its
  charges are $163m lower in present value. Real SB 6 / utility tariffs would settle this.
- **Penalties on work that arrives before the campus has power** (kept from the proposal) add
  $399m to the expected value of speed. Arguably a campus with no power has no customers to
  penalise; dropping the penalty for unpowered years would lower the value of speed, not the ranking.
- **Rented bridge plant wins** largely because it is assumed available within 3 months at
  $25/kW-month. Doubling the rate costs $144m but does not change the choice; a real quote would help.
