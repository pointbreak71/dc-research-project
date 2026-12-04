# What is speed to power worth?

Code and data for the MIT **15.S09 Optimization of Energy Systems** (Fall 2026) final project by
Max Glanville and Andres Garcia Angulo.

A two-stage stochastic linear program for a 200 MW (IT) AI campus in ERCOT, calibrated to Stargate
Abilene phase 1. Before compute demand is known, the hyperscaler chooses a grid offer — firm service
from year 5 (K1) or flexible service from year 1 that is cut in the 144 highest-price hours a year
(K2) — and how much on-site generation to build (reciprocating engines, aeroderivative turbines,
industrial simple-cycle turbines, solid oxide fuel cells, combined cycle) and in which year to start
building it. Then, for each demand scenario, year and hour, it serves, defers or drops urgent and
deferrable work, switches GPUs on or off, commits and runs its plant (a linear relaxation of unit
commitment with minimum loads and start-up costs) or buys from the grid. Julia / JuMP + Gurobi.

## Requirements

- Julia 1.13 (the version in `Manifest.toml`)
- Gurobi with a valid licence (free for academic use)
- Python 3 (only `matplotlib`, for the figures)

## Replicate the results

Run from the repository root:

```bash
# 1. Julia packages
julia --project=. -e 'using Pkg; Pkg.instantiate()'

# 2. All experiments (~60 min on a laptop). Writes CSVs to outputs/.
julia --project=. scripts/run_experiments.jl

# 3. Figures. Writes PNGs to outputs/figures/.
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/python scripts/plot_results.py
```

The input data are already in `data/`, so steps 1–3 are all you need. To rebuild the inputs from
scratch instead (optional, before step 2):

```bash
python3 -I scripts/fetch_ercot_prices.py 2025   # ERCOT 2025 day-ahead prices -> data/ercot_dam_2025.csv
julia --project=. scripts/generate_data.jl      # every other CSV in data/
```

Finished experiment tasks are cached in `outputs/cache/`; delete that folder to recompute everything.

## Files

| Path | What |
|---|---|
| `src/model.jl` | data loading, the model, result summaries |
| `data/*.csv` | model inputs (parameter tables carry a `source` column) |
| `data/SOURCES.md` | full references and URLs for the input data |
| `scripts/fetch_ercot_prices.py` | downloads ERCOT 2025 day-ahead hub prices |
| `scripts/generate_data.jl` | writes the input CSVs in `data/` |
| `scripts/experiments.jl` | the three experiments and the model checks |
| `scripts/run_experiments.jl` | runs everything and writes `outputs/` |
| `scripts/plot_results.py` | Figures 1–4 |
| `scripts/build_report.py`, `results_text.py`, `docx_tools.py` | insert the tables and figures into the report's Word draft (needs the draft at `reports/final-project.docx`, which is not in this repository) |

## Outputs

| File | Contents |
|---|---|
| `outputs/base/base.csv`, `builds.csv`, `npv_breakdown.csv` | Experiments 1–2: firm vs flexible offer, with and without on-site generation |
| `outputs/sensitivity/curtailment_*.csv` | Experiment 3: flexible offer's NPV and plant across 0–2,190 curtailed hours/yr |
| `outputs/sensitivity/urgent_share*.csv` | Experiment 3: all four cases across a 0–100% urgent share of work |
| `outputs/checks/checks.csv` | model checks (all should pass) |
| `outputs/figures/*.png` | Figures 1–4 |
