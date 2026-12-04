# What is speed to power worth?

Code, data and results for the MIT **15.S09 Optimization of Energy Systems** (Fall 2026) final
project by Max Glanville and Andres Garcia Angulo.

A two-stage stochastic linear program for a 200 MW (IT) AI campus in ERCOT, calibrated to Stargate
Abilene phase 1. Before compute demand is known, the hyperscaler chooses a grid offer — firm service
from year 5 (K1) or flexible service from year 1 that is cut in the 144 highest-price hours a year
(K2) — and how much on-site generation to build (reciprocating engines, aeroderivative turbines,
industrial simple-cycle turbines, solid oxide fuel cells, combined cycle) and in which year to start
building it. Then, for each demand scenario, year and hour, it serves, defers or drops urgent and
deferrable work, switches GPUs on or off, commits and runs its plant (a linear relaxation of unit
commitment with minimum loads and start-up costs) or buys from the grid. Julia / JuMP + Gurobi.

The model is described in Section 4 of `reports/final-project.docx`; the results are in Section 6 of
`reports/final-project-results.docx`.

## Layout

| Path | What |
|---|---|
| `src/model.jl` | data loading, the extensive-form model, result summaries |
| `scripts/fetch_ercot_prices.py` | downloads ERCOT 2025 day-ahead hub prices → `data/ercot_dam_2025.csv` |
| `scripts/generate_data.jl` | writes every input CSV in `data/` (Table 1 of the report) |
| `scripts/experiments.jl` | the three experiments of Section 5.2 and model checks |
| `scripts/run_experiments.jl` | single driver: runs everything, writes `outputs/<experiment>/*.csv` |
| `scripts/plot_results.py` | Figures 1–3 → `outputs/figures/` |
| `scripts/build_report.py` | builds `reports/final-project-results.docx` from the authors' draft `reports/final-project.docx` by inserting the results under the Section 6 headings (`scripts/results_text.py`, `scripts/docx_tools.py`) |
| `scripts/archive/`, `test/archive/` | earlier versions of the model's scripts, kept for reference |

## Reproduce every figure and table

```bash
# 0. Julia 1.10+ with a Gurobi licence (free academic licence), Python 3
julia --project=. -e 'using Pkg; Pkg.instantiate()'

# 1. inputs (the CSVs are already in data/; these steps regenerate them)
python3 -I scripts/fetch_ercot_prices.py 2025        # standard library only
julia --project=. scripts/generate_data.jl

# 2. all results (~75 min on an 8-core, 8 GB laptop; finished tasks are cached in outputs/cache/)
julia --project=. scripts/run_experiments.jl

# 3. figures and report
python3 -m venv /tmp/venv && /tmp/venv/bin/pip install -r requirements.txt
/tmp/venv/bin/python scripts/plot_results.py
python3 -I scripts/build_report.py                    # standard library only
```

| Output | Report item |
|---|---|
| `outputs/base/base.csv`, `builds.csv`, `npv_breakdown.csv` | Experiments 1–2 (Section 6.1–6.2, Tables 1–2, Figure 1) |
| `outputs/sensitivity/curtailment_curve.csv`, `curtailment_crossing.csv`, `curtailment_builds.csv` | Experiment 3, curtailed hours (Figures 2, 4) |
| `outputs/sensitivity/urgent_share.csv`, `urgent_share_builds.csv` | Experiment 3, urgent share (Table 3, Figures 3, 4) |
| `outputs/checks/checks.csv`, `solve_log.csv`, `run_info.txt` | model checks, instance sizes, solve times |

`ERCOT_HUB=HB_WEST julia --project=. scripts/generate_data.jl` switches the price hub. If this folder
is synced by iCloud, create the Python virtual environment outside it.
