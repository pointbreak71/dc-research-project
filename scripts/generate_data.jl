"""Write the base-case input CSVs in data/. Every row carries its source (and a Type:
Data / Derived / Assumption / Calibrated); data/SOURCES.md lists the URLs.

Grid energy prices: ERCOT day-ahead settlement point prices for 2025 at one hub
(data/ercot_dam_2025.csv, built by scripts/fetch_ercot_prices.py from ERCOT report NP4-180-ER).
Default hub HB_HUBAVG; set ERCOT_HUB to change it.

Time structure: 15-year horizon, five representative weeks of 168 hours (840 modelled hours a
year) picked from the 2025 price year:
  * stress week: the Monday-start week holding the most of the year's 100 highest-price hours
    (weight 1);
  * one week per season: the week whose price duration curve and average daily price shape are
    closest to that season's; weight 12.75 each (the five weights sum to 52 weeks).
Weeks containing a daylight-saving change are not eligible.
Curtailment hours of an offer: the highest-price modelled hours, taken in price order while each
one brings the weighted annual total closer to the offer's H (h/yr).
"""

using CSV, DataFrames, Dates, Statistics

const ROOT = dirname(@__DIR__)
const DATA = joinpath(ROOT, "data")
const HUB = get(ENV, "ERCOT_HUB", "HB_HUBAVG")
const PRICE_FILE = joinpath(DATA, "ercot_dam_2025.csv")
const HPW = 168

# ---------------------------------------------------------------- campus
const IT_MW = 200.0                   # Stargate Abilene phase 1 (Cleanview)
const E_BUSY = 0.0017                 # MW per busy GPU: ~120 kW per GB200 NVL72 rack / 72 GPUs
const C = round(IT_MW / E_BUSY; digits = -2)   # 117,600 GPUs
const E_IDLE = 0.0005
const PUE = 1.15
const UTIL = 0.75                     # average utilisation when θ = 1 (assumption)
const SHARE_U = 0.60                  # urgent share of volume (assumption)
const WACC = 0.08
const GAS = 3.75                      # USD/MMBtu delivered (EIA STEO)
const H_FLEX = 144.0                  # K2 curtailed hours/yr (between Norris et al. 0.25% and 0.5% cases)

# ---------------------------------------------------------------- ERCOT prices -> weeks
pr = CSV.read(PRICE_FILE, DataFrame; types = Dict(:delivery_date => String, :hour_ending => String))
pr.date = Date.(pr.delivery_date, dateformat"mm/dd/yyyy")
pr.hod = parse.(Int, first.(pr.hour_ending, 2)) .- 1
pr.price = Float64.(pr[!, HUB])
hours_per_day = combine(groupby(pr, :date), nrow => :n)
irregular = Set(hours_per_day.date[hours_per_day.n .!= 24])     # DST days
season(d) = month(d) in (12, 1, 2) ? "winter" : month(d) in 3:5 ? "spring" : month(d) in 6:8 ? "summer" : "fall"

mondays = [d for d in Date(2025, 1, 1):Day(1):Date(2025, 12, 25) if dayofweek(d) == 1]
weeks = DataFrame(start = Date[], season = String[], idx = Vector{Int}[])
for m in mondays
    days = m:Day(1):m+Day(6)
    any(d -> d in irregular || year(d) != 2025, days) && continue
    idx = findall(d -> d in days, pr.date)
    length(idx) == HPW || continue
    push!(weeks, (m, season(m), idx))
end

top100 = Set(partialsortperm(pr.price, 1:100; rev = true))
weeks.n_top = [count(in(top100), w) for w in weeks.idx]
weeks.maxp = [maximum(pr.price[w]) for w in weeks.idx]
stress_i = sortperm(collect(zip(weeks.n_top, weeks.maxp)); rev = true)[1]
stress = weeks[stress_i, :]

function season_distance(idx, s)
    sea = findall(d -> season(d) == s, pr.date)
    q = quantile(pr.price[sea], ((1:HPW) .- 0.5) ./ HPW)
    dur = mean(abs.(sort(pr.price[idx]) .- q))
    shape(ix) = [mean(pr.price[ix][pr.hod[ix] .== h]) for h in 0:23]
    return dur + mean(abs.(shape(idx) .- shape(sea)))
end

season_hours = Dict(s => count(d -> season(d) == s, pr.date) for s in ("winter", "spring", "summer", "fall"))
blocks = NamedTuple[]
for s in ("winter", "spring", "summer", "fall")
    cand = [i for i in 1:nrow(weeks) if weeks.season[i] == s && i != stress_i]
    best = cand[argmin([season_distance(weeks.idx[i], s) for i in cand])]
    wgt = 12.75                                   # report appendix: 1 + 4 × 12.75 = 52 weeks
    push!(blocks, (name = s, start = weeks.start[best], idx = weeks.idx[best], w = wgt))
end
push!(blocks, (name = "stress", start = stress.start, idx = stress.idx, w = 1.0))
NT = HPW * length(blocks)

# ---------------------------------------------------------------- hours.csv
rows = NamedTuple[]
for (b, blk) in enumerate(blocks), (h, ix) in enumerate(blk.idx)
    dt = pr.date[ix]
    push!(rows, (
        t = (b - 1) * HPW + h, block = b, week = blk.name, week_start = blk.start, date = dt,
        hour_in_block = h, hod = pr.hod[ix], dow = (h - 1) ÷ 24, w = blk.w,
        lambda = pr.price[ix],
        hot = blk.name in ("summer", "stress") && pr.hod[ix] in 12:19,   # 12:00–20:00 in the summer and peak weeks
    ))
end
hours = DataFrame(rows)
hours.hub = fill(HUB, nrow(hours))
CSV.write(joinpath(DATA, "hours.csv"), hours)

# ---------------------------------------------------------------- parameters.csv
params = DataFrame(name = String[], value = Float64[], unit = String[], type = String[], source = String[])
addp!(n, v, u, ty, s) = push!(params, (n, v, u, ty, s))
addp!("C", C, "GPUs", "Derived", "200 MW IT / 1.7 kW per GPU")
addp!("e", E_BUSY, "MW per busy GPU", "Data", "NVIDIA: ~120 kW per GB200 NVL72 rack of 72 GPUs")
addp!("e0", E_IDLE, "MW per idle GPU", "Assumption", "~30% of busy power")
addp!("PUE", PUE, "-", "Assumption", "liquid-cooled build; industry average 1.54 (Holt 2025)")
addp!("Gmax", 300.0, "MW", "Assumption", "~130% of peak load")
addp!("WACC", WACC, "-", "Data", "Camus et al. (2025)")
addp!("n_years", 15.0, "years", "Assumption", "planning horizon")
addp!("hours_per_block", HPW, "h", "Derived", "one representative week")
addp!("gas_price", GAS, "USD/MMBtu", "Data", "EIA Short-Term Energy Outlook (delivered)")
addp!("utilisation", UTIL, "-", "Assumption", "average GPU utilisation at θ=1 (proposal)")
CSV.write(joinpath(DATA, "parameters.csv"), params)

# ---------------------------------------------------------------- technologies.csv (report Table 1)
# order: engines / aeroderivative / industrial simple-cycle / fuel cells / combined cycle
# wear: Kumar et al. (2012) median cold-start cost per MW (2011$) x CPI 1.43 / 2 (one MW up and down per start)
tech = DataFrame(
    i = ["E", "A", "S", "F", "C"],
    name = ["Reciprocating gas engines", "Aeroderivative / mobile gas turbines", "Industrial simple-cycle turbines",
        "Solid oxide fuel cells", "Combined-cycle plant"],
    capex_per_kW = [2240.0, 2275.0, 1158.0, 7818.0, 2200.0],
    fom_per_kW_yr = [39.6, 10.0, 7.2, 37.8, 16.2],
    vom = [6.40, 5.97, 4.17, 0.72, 3.49],
    heat_rate_MMBtu_per_MWh = [8.295, 9.447, 9.142, 6.469, 6.226],
    lead_yr = [1, 1, 1, 0, 4],
    life_yr = [20, 20, 20, 20, 30],
    alpha_normal = [0.95, 0.95, 0.95, 0.98, 0.95],
    alpha_hot = [0.92, 0.88, 0.88, 0.98, 0.90],
    min_load = [0.3, 0.4, 0.5, 0.5, 0.5],
    ramp = [1.0, 1.0, 1.0, 0.10, 1.0],
    startup_per_MW = [0.0, 46.0, 147.0, 0.0, 113.0],     # Kumar et al. (2012) cold start x 1.43 (2025 USD)
    ramp_cost_per_MW = [0.0, 0.0, 0.0, 0.0, 0.0],        # cycling wear is charged per start
    source = [
        "EIA AEO2023 (internal combustion engine); no start cost (Wartsila)",
        "EIA (2026) (CT aeroderivative); start cost Kumar et al. (2012)",
        "EIA (2026) (CT industrial frame); start cost Kumar et al. (2012)",
        "EIA (2026) (fuel cells, base overnight); ramp-limited",
        "Capex GridLab (2025); O&M and heat rate EIA (2026); start cost Kumar et al. (2012)",
    ],
)
tech.cG = tech.heat_rate_MMBtu_per_MWh .* GAS .+ tech.vom
CSV.write(joinpath(DATA, "technologies.csv"), tech)

# ---------------------------------------------------------------- classes.csv
CSV.write(
    joinpath(DATA, "classes.csv"),
    DataFrame(
        j = ["U", "D"], name = ["Urgent inference/agentic", "Deferrable batch/training"],
        share = [SHARE_U, 1 - SHARE_U], deadline_h = [0, 12],
        r = [5.00, 3.50], rho = [0.10 * 5.00, 0.10 * 3.50], phi = [0.25 * 5.00, 0.25 * 3.50],
        urgent = [true, false],
        source = fill("Revenue: GPU rental prices (Nelon 2026); shares, deadlines and penalties: proposal", 2),
    ),
)

# ---------------------------------------------------------------- scenarios.csv
scen = DataFrame(w = ["S1", "S2", "S3"], name = ["Demand as expected", "Weaker demand", "Disappointing demand"],
    p = [0.5, 0.3, 0.2], theta = [1.0, 0.7, 0.5], source = fill("Assumption (proposal)", 3))
CSV.write(joinpath(DATA, "scenarios.csv"), scen)
CSV.write(joinpath(DATA, "theta_by_year.csv"),
    DataFrame([(w = r.w, y = y, theta = r.theta) for r in eachrow(scen) for y in 1:15]))

# ---------------------------------------------------------------- offers.csv
CSV.write(
    joinpath(DATA, "offers.csv"),
    DataFrame(k = ["K1", "K2"], name = ["Firm", "Flexible"], ycon = [5, 1], P = [230.0, 230.0],
        F = [24e6, 12e6], U = [100e6, 40e6], H = [0.0, H_FLEX],
        source = ["Connection year: ~4-year wait (JLL 2026); charges stylised from AEP Ohio tariff",
            "Curtailment between Norris et al. (2025) 0.25% and 0.5% cases; charges stylised from AEP Ohio tariff"]),
)

# ---------------------------------------------------------------- curtailment.csv
order = sortperm(hours.lambda; rev = true)
E2 = zeros(NT)
cum = 0.0
for t in order
    global cum
    cum + hours.w[t] / 2 > H_FLEX + 1e-9 && break
    E2[t] = 1.0
    cum += hours.w[t]
end
CSV.write(joinpath(DATA, "curtailment.csv"),
    DataFrame(k = repeat(["K1", "K2"]; inner = NT), t = repeat(1:NT, 2), E = vcat(zeros(NT), E2)))

# ---------------------------------------------------------------- arrivals.csv
# report appendix: class share × 0.75 C Δt × [1 + 0.2 sin(2π(h − 9)/24)], h = hour of day (peak 15:00, 90%)
prof(t) = UTIL * C * (1 + 0.2 * sin(2π * (hours.hod[t] - 9) / 24))
arr = DataFrame(j = String[], w = String[], t = Int[], A = Float64[])
for w in scen.w, t in 1:NT
    push!(arr, ("U", w, t, SHARE_U * prof(t)))
    push!(arr, ("D", w, t, (1 - SHARE_U) * prof(t)))
end
CSV.write(joinpath(DATA, "arrivals.csv"), arr)

# ---------------------------------------------------------------- summary
println("Wrote base-case CSVs to ", DATA, " (prices: ERCOT DAM 2025, ", HUB, ")")
for b in blocks
    println("  ", rpad(b.name, 7), " week of ", b.start, "  weight ", round(b.w; digits = 2),
        "  mean \$", round(mean(pr.price[b.idx]); digits = 1), "  max \$", round(maximum(pr.price[b.idx]); digits = 0))
end
println("  weighted mean price \$", round(sum(hours.lambda .* hours.w) / sum(hours.w); digits = 1), "/MWh")
println("  K2 curtailment ", round(cum; digits = 1), " h/yr (", Int(sum(E2)), " modelled hours)")
