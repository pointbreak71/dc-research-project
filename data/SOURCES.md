# Data sources

Every input CSV in `data/` has a `source` column (and, where relevant, a `type`: Data, Derived,
Assumption, Calibrated). This file gives the full references and URLs. "Opened" means the page or
PDF was read when the value was taken; anything not opened is marked and listed in
`OPEN_QUESTIONS.md`.

| Key | Reference | URL | Used for |
|---|---|---|---|
| ERCOT DAM | ERCOT, *Historical DAM Load Zone and Hub Prices*, report NP4-180-ER, 2025 (opened, downloaded by `scripts/fetch_ercot_prices.py`) | https://www.ercot.com/mp/data-products/data-product-details?id=NP4-180-ER | hourly prices λ_t, representative weeks, curtailment hours |
| EIA AEO2026 | EIA, *Assumptions to the Annual Energy Outlook 2026: Electricity Market Module*, April 2026, Table 3 (2025$) (opened) | https://www.eia.gov/outlooks/aeo/assumptions/pdf/EMM_Assumptions.pdf | capex, FOM, VOM, heat rate, construction lead time: fuel cells, CT aeroderivative, CC single-shaft |
| EIA AEO2023 | EIA, *Cost and Performance Characteristics of New Generating Technologies, AEO2023*, March 2023, Table 3 (2022$) (opened) | https://www.eia.gov/outlooks/archive/aeo23/assumptions/pdf/elec_cost_perf.pdf | internal combustion (reciprocating) engine; AEO2025/26 no longer list it |
| Camus 2025 | Camus Energy, encoord, Princeton ZERO Lab, *Flexible Data Centers: A Faster, More Affordable Path to Power*, Dec 2025, funded by Google (opened) | https://www.rtoinsider.com/wp-content/uploads/2025/12/Whitepaper-dec-2025.pdf | split offer (firm 154–326 of 500 MW; conditional firm curtailed 7–35 h transmission + ~32 h generation, i.e. 40–70 h/yr); $4–12m revenue per MW (median $8m), 45% EBITDA margin, 8% discount rate (p. 25); 3–5 years faster |
| Norris 2025 | Norris, Profeta, Patino-Echeverri, Cowie-Haskell, *Rethinking Load Growth*, Nicholas Institute, Duke, NI R 25-01 (opened) | https://nicholasinstitute.duke.edu/publications/rethinking-load-growth | 0.5% curtailment ⇒ ~44 h/yr full-load equivalent; ERCOT 10 GW headroom at 0.5% |
| EIA STEO | EIA, *Short-Term Energy Outlook*, 10 Nov 2026 (opened) | https://www.eia.gov/outlooks/steo/ | Henry Hub 2026 $3.37/MMBtu |
| NVIDIA | NVIDIA, *DGX GB200 User Guide — Hardware* (opened): "The rack power consumption is approximately 120kW." | https://docs.nvidia.com/dgx/dgxgb200-user-guide/hardware.html | e = 120 kW / 72 GPUs |
| Bloom | Bloom Energy, *Data center power* (opened): "Available in as little as 90 days." | https://www.bloomenergy.com/industries/data-center-power/ | fuel-cell lead time (vendor claim) |
| APPA 2025 | P. Ciampoli, "With gas-fired generation surging, gas turbine backlogs come to the forefront", APPA, 16 Jul 2025 (opened), citing Wood Mackenzie | https://www.publicpower.org/periodical/article/with-gas-fired-generation-surging-gas-turbine-backlogs-come-forefront | CCGT lead time (2030+ earliest) |
| DCF 2025 | Data Center Frontier, "Crusoe adds 4.5 GW natural gas…", 24 Mar 2025 (opened) | https://www.datacenterfrontier.com/hyperscale/article/55276169/crusoe-adds-45-gw-natural-gas-to-fuel-ai-expands-abilene-data-center-to-12-gw | Abilene phase 1: two buildings, >200 MW; grid interconnect plus behind-the-meter resources |
| SB 6 | Texas SB 6 (89R), enrolled text (opened) | https://capitol.texas.gov/tlodocs/89R/billtext/html/SB00006F.htm | 75 MW threshold, ≥$100k study fee, cost contribution, backup-generation disclosure, curtailment in firm load shed, demand-reduction procurement |
| Tribune 2025 | Texas Tribune / Inside Climate News, 30 Oct 2025 (opened) | https://www.texastribune.org/2025/10/30/texas-ercot-power-grid-data-centers-puc/ | 205 GW large-load requests, >70% data centres |
| Google 2025 | Google, "How we're making data centers more flexible…", 4 Aug 2025 (opened) | https://blog.google/inside-google/infrastructure/how-were-making-data-centers-more-flexible-to-benefit-power-grids/ | I&M and TVA demand-response agreements |
| Google 2026 | Google, demand-response milestone, 19 Mar 2026 (opened) | https://blog.google/innovation-and-ai/infrastructure-and-cloud/global-network/demand-response-data-center-milestone/ | 1 GW of demand response in utility contracts |
| ConstructionOwners 2026 | N. Coelho, "How long it actually takes to power a data center in 2026", 1 Jul 2026 (opened), citing JLL 2026 Global Data Center Outlook | https://www.constructionowners.com/insights/how-long-it-actually-takes-to-power-a-data-center-in-2026-a-u-s-market-by-market-reality-check | shell build 18–24 months; national average grid wait ~4 years |

Not opened (search-result text only; see `OPEN_QUESTIONS.md`): Rabobank "The sprint" (Jun 2026;
BTM $100–165/MWh vs grid $90–95/MWh), Cleanview Stargate Abilene report (paywalled; ~360 MW of
turbines incl. LM2500XPRESS), Uptime Institute 2025 survey (PUE 1.54), PUCT Project 58481 filing
($50,000/MW security; ~$164,000/MW upgrade estimate from a Pennsylvania utility).
