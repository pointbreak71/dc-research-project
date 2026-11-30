"""Write the base-case CSVs in data/ for the model in "15.S09 project final".

Sources:
  * Campus, workloads, scenarios, grid offers and the onsite plant (reciprocating engines +
    solid oxide fuel cells): "15.S09 project final", appendix tables 2–5.
  * Grid energy prices: ERCOT day-ahead settlement point prices for 2025 at one hub
    (data/ercot_dam_2025.csv, built by scripts/fetch_ercot_prices.py from ERCOT report
    NP4-180-ER). Default hub: HB_HUBAVG (ERCOT hub average).
  * Made up (stylised, labelled as such): hourly arrival shapes, and which hours count as
    "hot" for plant derating (summer afternoons).

Time structure: 15-year horizon, WACC 8%, five representative weeks of 168 hours
(840 modelled hours a year), picked from the 2025 ERCOT price year:
  * stress week: the Monday-start week holding the most of the year's 100 highest-price
    hours (weight 1, i.e. it stands for itself);
  * one week per season (winter DJF, spring MAM, summer JJA, fall SON): the week whose
    price duration curve and average daily price shape are closest to that season's;
    weight = hours in the season (less the stress week if it falls there) / 168.
Weeks containing a daylight-saving change are not eligible, so every week has 168 hours.
K2's curtailment is the highest-price modelled hours, taken in price order while each one
brings the weighted total closer to 44 h/yr (~0.5% of hours).
"""

using CSV, DataFrames, Dates, Statistics

const ROOT = dirname(@__DIR__)
const DATA = joinpath(ROOT, "data")
const HUB = get(ENV, "ERCOT_HUB", "HB_HUBAVG")
const PRICE_FILE = joinpath(DATA, "ercot_dam_2025.csv")
const HPW = 168

# ---------------------------------------------------------------- campus (final doc, table 3)
const IT_MW = 200.0
const E_BUSY = 0.0017                 # MW per busy GPU (120 kW / 72 GPUs)
const C = round(IT_MW / E_BUSY; digits = -2)   # 117,600 GPUs
const PUE = 1.15
const UTIL = 0.75                     # average utilisation when θ = 1
const SHARE_U = 0.60                  # urgent share of volume
const H_FLEX = 44.0                   # K2 curtailment, ~0.5% of 8,760 h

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

"Distance of a week to its season: mean |Δ| of sorted prices and of the average daily shape."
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
    wgt = (season_hours[s] - (stress.season == s ? HPW : 0)) / HPW
    push!(blocks, (name = s, start = weeks.start[best], idx = weeks.idx[best], w = wgt))
end
push!(blocks, (name = "stress", start = stress.start, idx = stress.idx, w = 1.0))
NT = HPW * length(blocks)

# ---------------------------------------------------------------- parameters.csv
params = DataFrame(name = String[], value = Float64[], unit = String[], source = String[])
addp!(n, v, u, s) = push!(params, (n, v, u, s))
addp!("C", C, "GPUs", "final doc table 3: 200 MW IT / 1.7 kW")
addp!("e", E_BUSY, "MW per busy GPU", "final doc table 3: 120 kW / 72 GPUs (GB200 NVL72)")
addp!("e0", 0.0005, "MW per idle GPU", "final doc table 3 (~30% of busy)")
addp!("PUE", PUE, "-", "proposal 7.1 (facility peak 230 MW = 200 MW x 1.15)")
addp!("Gmax", 300.0, "MW", "final doc table 5: G_E + G_F <= 300 MW")
addp!("WACC", 0.08, "-", "proposal model settings")
addp!("n_years", 15.0, "years", "proposal model settings")
addp!("hours_per_block", HPW, "h", "1 representative week")
CSV.write(joinpath(DATA, "parameters.csv"), params)

# ---------------------------------------------------------------- technologies.csv (final doc table 5)
# IG from the final doc (installed cost x CRF ~0.10 + FOM); cG = heat rate x $3.75/MMBtu + VOM.
CSV.write(
    joinpath(DATA, "technologies.csv"),
    DataFrame(
        i = ["E", "F"],
        name = ["Reciprocating gas engines (~10 MW units, e.g. Wartsila 34SG)", "Solid oxide fuel cells (~300 kW modules, e.g. Bloom)"],
        capex_per_kW = [2240.0, 4000.0],
        fom_per_kW_yr = [40.0, 45.0],
        IG = [270_000.0, 450_000.0],
        heat_rate_MMBtu_per_MWh = [8.295, 6.469],
        vom = [6.40, 0.60],
        cG = [8.295 * 3.75 + 6.40, 6.469 * 3.75 + 0.60],
        alpha_normal = [0.95, 0.98],
        alpha_hot = [0.92, 0.98],
        ramp = [1.0, 0.10],
        yG = [2, 1],
        source = fill("15.S09 project final, table 5", 2),
    ),
)

# ---------------------------------------------------------------- classes.csv (table 4)
CSV.write(
    joinpath(DATA, "classes.csv"),
    DataFrame(
        j = ["U", "D"],
        name = ["Urgent inference/agentic", "Deferrable batch/training"],
        share = [SHARE_U, 1 - SHARE_U],
        deadline_h = [0, 12],
        r = [5.00, 3.50],
        rho = [0.10 * 5.00, 0.10 * 3.50],     # 10% of r per hour overdue
        phi = [0.25 * 5.00, 0.25 * 3.50],     # 25% of r on top of lost revenue
        urgent = [true, false],
    ),
)

# ---------------------------------------------------------------- scenarios.csv (table 4)
scen = DataFrame(
    w = ["S1", "S2", "S3"],
    name = ["Demand as expected", "Weaker demand", "Disappointing demand"],
    p = [0.5, 0.3, 0.2],
    theta = [1.0, 0.7, 0.5],
)
CSV.write(joinpath(DATA, "scenarios.csv"), scen)
CSV.write(joinpath(DATA, "theta_by_year.csv"),
    DataFrame([(w = r.w, y = y, theta = r.theta) for r in eachrow(scen) for y in 1:15]))

# ---------------------------------------------------------------- offers.csv (table 2)
CSV.write(
    joinpath(DATA, "offers.csv"),
    DataFrame(
        k = ["K1", "K2"],
        name = ["Firm (late)", "Flexible (early)"],
        ycon = [4, 1],
        P = [230.0, 230.0],
        F = [24e6, 12e6],
        U = [100e6, 40e6],
        H = [0.0, H_FLEX],
    ),
)

# ---------------------------------------------------------------- hours.csv
rows = NamedTuple[]
for (b, blk) in enumerate(blocks), (h, ix) in enumerate(blk.idx)
    dt = pr.date[ix]
    push!(rows, (
        t = (b - 1) * HPW + h, block = b, week = blk.name, week_start = blk.start, date = dt,
        hour_in_block = h, hod = pr.hod[ix], dow = (h - 1) ÷ 24, w = blk.w,
        lambda = pr.price[ix],
        hot = month(dt) in 6:9 && pr.hod[ix] in 12:19,      # made up: summer afternoons
    ))
end
hours = DataFrame(rows)
hours.hub = fill(HUB, nrow(hours))
CSV.write(joinpath(DATA, "hours.csv"), hours)

# ---------------------------------------------------------------- curtailment.csv
# K2 sheds 100% in the highest-price modelled hours, taken in price order while each one
# brings the weighted annual total closer to H_FLEX (a seasonal-week hour counts ~13 real
# hours, so "never exceed" would stop well short). K1 has no curtailment.
order = sortperm(hours.lambda; rev = true)
Eflex = zeros(NT)
cum = 0.0
for t in order
    global cum
    cum + hours.w[t] / 2 > H_FLEX + 1e-9 && break
    Eflex[t] = 1.0
    cum += hours.w[t]
end
CSV.write(joinpath(DATA, "curtailment.csv"),
    DataFrame(k = vcat(fill("K1", NT), fill("K2", NT)), t = vcat(1:NT, 1:NT), E = vcat(zeros(NT), Eflex)))

# ---------------------------------------------------------------- arrivals.csv (made up)
# Urgent work peaks in the afternoon; batch is near-flat with a slight night tilt. Same shape
# in every week and scenario (scenarios differ by θ). Average utilisation 75% of C at θ = 1.
shapeU(t) = (1 + 0.35 * cos(2π * (hours.hod[t] - 16) / 24)) * (hours.dow[t] >= 5 ? 0.9 : 1.0)
shapeD(t) = (1 + 0.10 * cos(2π * (hours.hod[t] - 3) / 24)) * (hours.dow[t] >= 5 ? 1.05 : 1.0)
scaled(shape, target) = (v = [shape(t) for t in 1:NT]; v .* (target / (sum(v) / NT)))
AU = scaled(shapeU, UTIL * SHARE_U * C)
AD = scaled(shapeD, UTIL * (1 - SHARE_U) * C)
arr = DataFrame(j = String[], w = String[], t = Int[], A = Float64[])
for w in scen.w, t in 1:NT
    push!(arr, ("U", w, t, AU[t]))
    push!(arr, ("D", w, t, AD[t]))
end
CSV.write(joinpath(DATA, "arrivals.csv"), arr)

# ---------------------------------------------------------------- summary
println("Wrote base-case CSVs to ", DATA, " (prices: ERCOT DAM 2025, ", HUB, ")")
for b in blocks
    println("  ", rpad(b.name, 7), " week of ", b.start, "  weight ", round(b.w; digits = 2),
        "  mean \$", round(mean(pr.price[b.idx]); digits = 1), "  max \$", round(maximum(pr.price[b.idx]); digits = 0))
end
println("  modelled hours = ", NT, "  Σ w_t = ", round(sum(hours.w); digits = 2))
println("  weighted mean price \$", round(sum(hours.lambda .* hours.w) / 8760; digits = 1),
    "/MWh vs actual 2025 mean \$", round(mean(pr.price); digits = 1))
ct = findall(Eflex .> 0)
println("  K2 curtailment: ", length(ct), " modelled hours = ", round(cum; digits = 1), " h/yr; lowest curtailed price \$",
    round(minimum(hours.lambda[ct]); digits = 0), "; weeks ", unique(hours.week[ct]))
println("  hot hours: ", count(hours.hot), "  peak load at full use = ", round(PUE * E_BUSY * C; digits = 1), " MW")
