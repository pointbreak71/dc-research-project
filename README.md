# What is speed to power worth?

Code, data and results for the MIT **15.S09 Optimization of Energy Systems** (Fall 2026) final
project by Max Glanville and Andres Garcia Angulo.

A two-stage stochastic mixed-integer program for a 200 MW (IT) AI campus in ERCOT, calibrated to
Stargate Abilene phase 1. Before compute demand is known, the developer chooses one grid offer —
firm but late (K1), flexible/curtailable and early (K2), split firm + conditional firm (K3), or no
grid at all (K0) — and how much onsite generation to build or rent, from reciprocating engines,
solid oxide fuel cells, aeroderivative turbines, combined-cycle and rented mobile gas, each in a
role (bridge until connection, backup during curtailment, or permanent behind-the-meter). Then,
for each demand scenario, year and hour, it serves, defers or drops urgent and deferrable work.
Julia / JuMP + Gurobi (HiGHS works for the LP configurations but is much slower).

## Layout

| Path | What |
|---|---|
| `src/model.jl` | data loading, option flags, the extensive-form model, result summaries |
| `scripts/fetch_ercot_prices.py` | downloads ERCOT 2025 day-ahead hub prices → `data/ercot_dam_2025.csv` |
| `scripts/generate_data.jl` | writes every input CSV in `data/` (each row has its source; see `data/SOURCES.md`) |
| `scripts/experiments.jl` | experiment definitions: configuration table, frontier, sensitivities, checks |
| `scripts/run_experiments.jl` | single driver: runs everything and writes `outputs/<experiment>/*.csv` |
| `scripts/plot_results.py` | figures → `outputs/figures/*.png` (each from a CSV in `outputs/`) |
| `scripts/make_report.js` | builds `reports/final_report.docx` from the CSVs and figures |
| `test/legacy_check.jl` | reproduces the previous version's results with its data (`test/legacy_data/`) |
| `CHANGE_LOG.md` | every change from the previous version and why |
| `OPEN_QUESTIONS.md` | unsourced inputs and decisions to confirm |

## Reproduce every figure and table

```bash
# 0. Julia 1.10+ with a Gurobi licence (free academic licence), Python 3, Node 18+
julia --project=. -e 'using Pkg; Pkg.instantiate()'

# 1. inputs (the CSVs are already in data/; these steps regenerate them)
python3 -I scripts/fetch_ercot_prices.py 2025        # standard library only
julia --project=. scripts/generate_data.jl

# 2. all results (~40 min serial on an 8-core, 8 GB laptop)
julia --project=. scripts/run_experiments.jl         # NWORKERS=2 runs 2 processes if RAM allows
julia --project=. test/legacy_check.jl               # optional: previous-version reproduction

# 3. figures and report
python3 -m venv /tmp/venv && /tmp/venv/bin/pip install -r requirements.txt
/tmp/venv/bin/python scripts/plot_results.py
npm install docx && node scripts/make_report.js
```

Outputs:

| File | Report item |
|---|---|
| `outputs/configs/config_table.csv` | Table 2 (configuration table) |
| `outputs/configs/npv_breakdown.csv` | Figure 1 (NPV breakdown, expected and low demand) |
| `outputs/configs/vss_evpi.csv` | VSS / EVPI (Section 5.5) |
| `outputs/frontier/frontier.csv` | Figure 2 (NPV against interconnection wait) |
| `outputs/frontier/wtp_acceleration.csv` | Figure 3 (willingness to pay for acceleration) |
| `outputs/sensitivity/sensitivity.csv` | Figure 4 and Table 3 (sensitivities, incl. the weakest assumption) |
| `outputs/checks/checks.csv`, `solve_log.csv`, `run_info.txt` | model checks, instance sizes, solve times, hardware |

`ERCOT_HUB=HB_WEST julia --project=. scripts/generate_data.jl` switches the price hub.
If this folder is synced by iCloud, create the Python virtual environment outside it: imports from
a synced folder can be extremely slow.
