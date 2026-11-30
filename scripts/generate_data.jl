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
    closest to that season's; weight = hours in the season (less the stress week) / 168.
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
# compute economics (Camus/encoord/Princeton ZERO Lab 2025, p. 25)
const REV_PER_MW = 8.0e6              # USD per MW per year, median of $4–12m
const EBITDA = 0.45                   # EBITDA margin
const WACC = 0.08
const GAS = 3.37                      # USD/MMBtu, EIA STEO Nov 2026, Henry Hub 2026 average
const H_FLEX = 44.0                   # K2: 0.5% of hours (Norris et al. 2025)
const H_SPLIT = 70.0                  # K3 conditional share: upper end of 40–70 h/yr (Camus et al. 2025)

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
    wgt = (season_hours[s] - (stress.season == s ? HPW : 0)) / HPW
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
        hot = month(dt) in 6:9 && pr.hod[ix] in 12:19,      # assumption: summer afternoons
    ))
end
hours = DataFrame(rows)
hours.hub = fill(HUB, nrow(hours))
CSV.write(joinpath(DATA, "hours.csv"), hours)

# ---------------------------------------------------------------- compute revenue calibration
# Revenue per MW of IT at θ = 1 is REV_PER_MW. The model's r is the margin BEFORE power costs
# (power is modelled explicitly): EBITDA margin + the power cost share of revenue, the latter
# computed for a grid-supplied campus at θ = 1 with the modelled ERCOT prices.
avg_load = PUE * (E_BUSY * UTIL * C + E_IDLE * (1 - UTIL) * C)          # MW
mean_price = sum(hours.lambda .* hours.w) / sum(hours.w)
power_share = avg_load * 8760 * mean_price / (REV_PER_MW * IT_MW)
margin = EBITDA + power_share
rev_per_gpuh = REV_PER_MW * IT_MW / (UTIL * C * 8760)                  # gross, per served GPU-hour
r_avg = margin * rev_per_gpuh
r_ratio = (U = 5.00, D = 3.50)                                         # urgent : deferrable price ratio (previous version)
k = r_avg / (SHARE_U * r_ratio.U + (1 - SHARE_U) * r_ratio.D)
rU, rD = k * r_ratio.U, k * r_ratio.D

# ---------------------------------------------------------------- parameters.csv
params = DataFrame(name = String[], value = Float64[], unit = String[], type = String[], source = String[])
addp!(n, v, u, ty, s) = push!(params, (n, v, u, ty, s))
addp!("C", C, "GPUs", "Derived", "200 MW IT / 1.7 kW per GPU")
addp!("e", E_BUSY, "MW per busy GPU", "Data", "NVIDIA DGX GB200 user guide: ~120 kW per NVL72 rack of 72 GPUs")
addp!("e0", E_IDLE, "MW per idle GPU", "Assumption", "~30% of busy draw (previous version)")
addp!("PUE", PUE, "-", "Assumption", "new liquid-cooled hyperscale build; Uptime 2025 global average is 1.54")
addp!("Gmax", 300.0, "MW", "Assumption", "~130% of 230 MW peak, room for N+1 (previous version)")
addp!("WACC", WACC, "-", "Assumption", "8% discount rate, as in Camus et al. 2025 p.25")
addp!("n_years", 15.0, "years", "Assumption", "previous version")
addp!("hours_per_block", HPW, "h", "Derived", "one representative week")
addp!("campus_build_yr", 1.5, "years", "Assumption", "data-centre shell 18-24 months (JLL 2026 / industry reporting); midpoint of 12-24 months")
addp!("gas_price", GAS, "USD/MMBtu", "Data", "EIA STEO Nov 2026: Henry Hub 2026 average")
addp!("reserve_units", 1.0, "units", "Assumption", "islanded campus N+1")
addp!("accel_cost_per_year", NaN, "USD", "Assumption", "no credible cost curve: WTP reported only")
addp!("rev_per_MW", REV_PER_MW, "USD/MW-yr", "Data", "Camus et al. 2025 p.25: median \$8m per MW (range \$4-12m)")
addp!("EBITDA_margin", EBITDA, "-", "Data", "Camus et al. 2025 p.25 (Iron Mountain 45.6%, Equinix 49.1%)")
addp!("power_share", power_share, "-", "Derived", "grid energy cost / revenue at θ=1, ERCOT 2025 prices")
addp!("utilisation", UTIL, "-", "Assumption", "average GPU utilisation at θ=1 (previous version)")
CSV.write(joinpath(DATA, "parameters.csv"), params)

# ---------------------------------------------------------------- technologies.csv
# EIA = Assumptions to AEO2026, Electricity Market Module, Table 3 (2025$); ICE from AEO2023 Table 3
# (2022$) because AEO2025/26 no longer list it.
tech = DataFrame(
    i = ["E", "F", "A", "C", "R"],
    name = ["Reciprocating gas engines (owned)", "Solid oxide fuel cells (owned)", "Aeroderivative gas turbines (owned)",
        "Combined-cycle gas turbine (owned)", "Rented mobile gas generation (lease)"],
    ownership = ["own", "own", "own", "own", "rent"],
    capex_per_kW = [2240.0, 8287.0, 2275.0, 1086.0, 0.0],
    fom_per_kW_yr = [39.57, 37.77, 9.99, 16.23, 0.0],
    lease_per_kW_yr = [0.0, 0.0, 0.0, 0.0, 300.0],
    life_yr = [20, 20, 20, 30, 1],
    resale_frac = [0.5, 0.5, 0.5, 0.0, 0.0],
    heat_rate_MMBtu_per_MWh = [8.295, 6.469, 9.447, 6.226, 9.447],
    vom = [6.40, 0.72, 5.97, 3.49, 5.97],
    alpha_normal = [0.95, 0.98, 0.95, 0.95, 0.95],
    alpha_hot = [0.92, 0.98, 0.88, 0.90, 0.88],
    ramp = [1.0, 0.10, 1.0, 1.0, 1.0],
    lead_time_yr = [2.0, 0.25, 2.0, 5.0, 0.25],
    unit_MW = [10.0, 0.3, 34.0, 300.0, 2.5],
    min_build_MW = [0.0, 0.0, 0.0, 0.0, 0.0],
    source = [
        "EIA AEO2023 Table 3, internal combustion engine (2022\$); lead time EIA 2 yr",
        "EIA AEO2026 Table 3, fuel cells (2025\$, total overnight); lead time Bloom Energy 'as little as 90 days'",
        "EIA AEO2026 Table 3, CT aeroderivative (2025\$); lead time EIA 2 yr; unit GE LM2500XPRESS (~34 MW: 29 units ~1 GW)",
        "EIA AEO2026 Table 3, CC single-shaft (2025\$); lead time 5 yr: earliest new CC online 2030+ (Wood Mackenzie via APPA, Jul 2025)",
        "Assumption: lease \$25/kW-month incl. O&M (no published rate found); performance as aeroderivative; 2.5 MW units (VoltaGrid at xAI)",
    ],
    type = ["Data", "Data", "Data", "Data+Assumption", "Assumption"],
)
tech.cG = tech.heat_rate_MMBtu_per_MWh .* GAS .+ tech.vom
CSV.write(joinpath(DATA, "technologies.csv"), tech)

# ---------------------------------------------------------------- classes.csv
CSV.write(
    joinpath(DATA, "classes.csv"),
    DataFrame(
        j = ["U", "D"],
        name = ["Urgent inference/agentic", "Deferrable batch/training"],
        share = [SHARE_U, 1 - SHARE_U],
        deadline_h = [0, 12],
        r = [rU, rD],
        rho = [0.10 * rU, 0.10 * rD],     # 10% of r per hour overdue
        phi = [0.25 * rU, 0.25 * rD],     # 25% of r on top of lost revenue
        urgent = [true, false],
        source = fill("Calibrated: margin before power = (EBITDA + power share) x revenue per served GPU-hour (Camus et al. 2025); urgent:deferrable ratio 5:3.5 and penalties are assumptions", 2),
    ),
)

# ---------------------------------------------------------------- scenarios.csv
scen = DataFrame(
    w = ["S1", "S2", "S3"],
    name = ["Demand as expected", "Weaker demand", "Disappointing demand"],
    p = [0.5, 0.3, 0.2],
    theta = [1.0, 0.7, 0.5],
    source = fill("Assumption (previous version): utilisation 75% / 52% / 37%", 3),
)
CSV.write(joinpath(DATA, "scenarios.csv"), scen)
CSV.write(joinpath(DATA, "theta_by_year.csv"),
    DataFrame([(w = r.w, y = y, theta = r.theta) for r in eachrow(scen) for y in 1:15]))

# ---------------------------------------------------------------- offers.csv
CSV.write(
    joinpath(DATA, "offers.csv"),
    DataFrame(
        k = ["K0", "K1", "K2", "K3"],
        name = ["No grid (islanded)", "Firm (late)", "Flexible (early)", "Split: firm + conditional firm"],
        ycon = [99, 4, 1, 1],
        P = [0.0, 230.0, 230.0, 230.0],
        F = [0.0, 24e6, 12e6, 24e6],
        U = [0.0, 100e6, 40e6, 100e6],
        H = [0.0, 0.0, H_FLEX, H_SPLIT],
        firm_share = [0.0, 1.0, 0.0, 0.5],
        convert_year = [99, 99, 99, 4],
        source = [
            "-",
            "Assumption: year 4 (~4-yr average wait, JLL 2026); charges stylised (previous version)",
            "H = 0.5% of hours (Norris et al. 2025); charges stylised (previous version)",
            "Camus et al. 2025: firm 154-326 of 500 MW, conditional firm curtailed 40-70 h/yr until upgrades; firm at K1's year and charges",
        ],
    ),
)

# ---------------------------------------------------------------- curtailment.csv
order = sortperm(hours.lambda; rev = true)
function mask_for(H)
    E = zeros(NT)
    cum = 0.0
    for t in order
        cum + hours.w[t] / 2 > H + 1e-9 && break
        E[t] = 1.0
        cum += hours.w[t]
    end
    return E, cum
end
E2, h2 = mask_for(H_FLEX)
E3, h3 = mask_for(H_SPLIT)
CSV.write(joinpath(DATA, "curtailment.csv"),
    DataFrame(k = repeat(["K0", "K1", "K2", "K3"]; inner = NT), t = repeat(1:NT, 4),
        E = vcat(zeros(NT), zeros(NT), E2, E3)))

# ---------------------------------------------------------------- arrivals.csv (stylised shapes)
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
println("  weighted mean price \$", round(mean_price; digits = 1), "/MWh vs actual 2025 mean \$", round(mean(pr.price); digits = 1))
println("  K2 curtailment ", round(h2; digits = 1), " h/yr (", Int(sum(E2)), " modelled h); K3 ", round(h3; digits = 1), " h/yr (", Int(sum(E3)), ")")
println("  revenue per served GPU-h \$", round(rev_per_gpuh; digits = 3), "; power share ", round(power_share; digits = 4),
    "; margin ", round(margin; digits = 4), "; r_U \$", round(rU; digits = 3), " r_D \$", round(rD; digits = 3))
println("  annual margin before power at θ=1: \$", round(r_avg * UTIL * C * 8760 / 1e9; digits = 3), " bn")
