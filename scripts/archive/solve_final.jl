"""Results for "15.S09 project final": ERCOT 2025 prices, 200 MW campus, engines + fuel cells.

Layer 0  model checks (operating-model sanity checks, year-aggregation check)
Layer 1  no onsite plant (G = 0): firm (K1) vs flexible (K2); the curtailment hours above
         which firm wins, for firm connection years 1–6; and the reverse framing
Layer 2  onsite plant chosen optimally (engines G_E and fuel cells G_F):
           firm  — plant as a bridge until connection: optimal size by connection year,
                   owned for 15 years (proposal) or held only until connection ("bridge")
           flexible — plant as backup during curtailment: optimal size by curtailment hours
         whether it changes the better contract and the thresholds; VSS at the base case
Layer 3  scenario analysis: demand much lower / higher, urgent share 30% / 80%

K2 connects in year 1 throughout. K2's curtailment is the N highest-price modelled hours in a
fixed price ranking, so more hours only ever add hours; thresholds are found by bisection on N.

Usage: julia --project=. scripts/solve_final.jl        (results in outputs/final/)
"""

include(joinpath(@__DIR__, "..", "src", "model.jl"))
using CSV, DataFrames, JuMP, Printf

const OUT = joinpath(ROOT, "outputs", "final")
mkpath(OUT)
const FIRM_YEARS = 1:6
const T0 = time()
say(s...) = (println(@sprintf("[%5.0fs] ", time() - T0), s...); flush(stdout))
bn(v) = @sprintf("%.2f", v / 1e9)

const BASE = load_case()
const ORDER = sort(BASE.T; by = t -> BASE.lambda["K2", t], rev = true)
const CUMH = cumsum(BASE.wt[t] for t in ORDER)
const NMAX = length(ORDER)
Hn(n) = n == 0 ? 0.0 : CUMH[n]
nfor(X) = something(findlast(n -> Hn(n) <= X + 1e-6, 0:NMAX), 1) - 1
const N_BASE = count(t -> BASE.E["K2", t] > 0.5, BASE.T)
@assert all(BASE.E["K2", t] > 0.5 for t in ORDER[1:N_BASE])     # base curtailment = top N_BASE

# ------------------------------------------------------------------ case set-up
"""A fresh copy of the base data, with a scenario-analysis variant applied."""
function make_case(variant = :base)
    d = load_case()
    if variant == :low_demand
        for k in keys(d.theta); d.theta[k] *= 0.6; end
    elseif variant == :high_demand
        for k in keys(d.theta); d.theta[k] *= 1.25; end
    elseif variant == :urgent30
        scale_arrivals!(d, Dict("U" => 0.30 / 0.60, "D" => 0.70 / 0.40))
    elseif variant == :urgent80
        scale_arrivals!(d, Dict("U" => 0.80 / 0.60, "D" => 0.20 / 0.40))
    end
    return d
end

function configure!(d; firm_year = 4, n = N_BASE, mode = :own)
    d.ycon["K1"], d.ycon["K2"] = firm_year, 1
    for t in d.T; d.E["K2", t] = 0.0; end
    for t in ORDER[1:n]; d.E["K2", t] = 1.0; end
    for i in d.I
        d.yG_end[i] = mode == :bridge ? firm_year - 1 : maximum(d.Y)
    end
    return d
end

"""Solve offer k (plant free unless G given) and summarise."""
function solve_offer(d, k; G = nothing, keep = false, cfg...)
    configure!(d; cfg...)
    m = solve!(build_model(d; fix_offer = k, fix_G = G))
    br = npv_breakdown(d, m)
    ex(c) = sum(br.p .* br[!, c])
    Gv = plant(m)
    r = (
        offer = k, G_E = Gv["E"], G_F = Gv["F"], G_total = Gv["E"] + Gv["F"], profit = objective_value(m),
        profit_S1 = br.profit[1], profit_S2 = br.profit[2], profit_S3 = br.profit[3],
        revenue = ex(:revenue), drop_penalty = ex(:drop_penalty), overdue_penalty = ex(:overdue_penalty),
        fuel = ex(:fuel), grid_energy = ex(:grid_energy), plant_capex_fom = br.plant_capex_fom[1],
        fixed_charges = br.fixed_charges[1], upfront = br.upfront[1],
    )
    return keep ? (r, m, br) : r
end

"""Smallest curtailment (h/yr, interpolated) at which K2 profit falls below target.
`k2(n)` returns K2's profit with the top n hours curtailed (cached by the caller)."""
function threshold(k2, target)
    k2(0) < target && return (X = 0.0, lo = -1, hi = 0)
    k2(NMAX) >= target && return (X = Inf, lo = NMAX, hi = NMAX + 1)
    lo, hi = 0, NMAX
    while hi - lo > 1
        mid = (lo + hi) ÷ 2
        k2(mid) >= target ? (lo = mid) : (hi = mid)
    end
    a, b = k2(lo), k2(hi)
    return (X = Hn(lo) + (a - target) / (a - b) * (Hn(hi) - Hn(lo)), lo = lo, hi = hi)
end

function cached_k2(d; G)
    cache = Dict{Int,Any}()
    return (n -> get!(() -> solve_offer(d, "K2"; G, n), cache, n)), cache
end

# ------------------------------------------------------------------ Layer 0: checks
function checks()
    say("Layer 0: model checks")
    d = make_case()
    curt = [t for t in d.T if d.E["K2", t] > 0.5]
    configure!(d)
    m = solve!(build_model(d; fix_offer = "K2", fix_G = 0.0, scenarios = ["S1"]))
    u, x = m[:u], m[:x]
    YG = m.ext[:YG]
    xc = sum(value(x[j, "S1", y, t]) for j in d.J, (y, _, _) in YG, t in curt)
    dropU = sum(value(u["U", "S1", y, t]) for (y, _, _) in YG, t in d.T)
    dropUc = sum(value(u["U", "S1", y, t]) for (y, _, _) in YG, t in curt)
    dropD = sum(value(u["D", "S1", y, t]) for (y, _, _) in YG, t in d.T)
    @assert xc < 1e-3 && abs(dropU - dropUc) < 1e-3 && dropD < 1e-3
    say("  PASS K2, G=0: no compute in curtailment hours, urgent lost only then, deferrable all shifted")
    m = solve!(build_model(d; fix_offer = "K2", fix_G = Dict("E" => d.Gmax, "F" => 0.0), scenarios = ["S1"]))
    drop = sum(value(m[:u][j, "S1", y, t]) for j in d.J, (y, _, _) in m.ext[:YG] if y >= d.yG["E"] for t in d.T)
    @assert drop < 1e-3
    say("  PASS K2, 300 MW engines: nothing dropped once engines run (year $(d.yG["E"]))")
    configure!(d; firm_year = 4)
    m = solve!(build_model(d; fix_offer = "K1", fix_G = 0.0, scenarios = ["S1"]))
    for (y, ys, _) in m.ext[:YG]
        served = sum(value(m[:x][j, "S1", y, t]) for j in d.J, t in d.T)
        arrived = sum(d.theta["S1", y] * d.A[j, "S1", t] for j in d.J, t in d.T)
        @assert abs(served - (y >= 4 ? arrived : 0.0)) < 1e-3 * arrived
    end
    say("  PASS K1, G=0: nothing served before year 4, everything from year 4")
    fixG = Dict("E" => 40.0, "F" => 20.0)
    a = objective_value(solve!(build_model(d; fix_offer = "K1", fix_G = fixG)))
    f = objective_value(solve!(build_model(d; fix_offer = "K1", fix_G = fixG, aggregate_years = false)))
    @assert abs(a - f) <= 1e-6 * abs(f)
    say("  PASS year aggregation exact: $(bn(a)) vs all 15 years $(bn(f)) (USD bn)")
end

# ------------------------------------------------------------------ Layer 1
function layer1()
    say("Layer 1: no onsite plant")
    d = make_case()
    base = DataFrame()
    for k in d.K
        r, m, br = solve_offer(d, k; G = 0.0, keep = true)
        CSV.write(joinpath(OUT, "L1_npv_$k.csv"), br)
        CSV.write(joinpath(OUT, "L1_operations_$k.csv"), operations_summary(d, m))
        push!(base, merge(r, (layer = "L1 no plant",)); promote = true)
        say("  $k: E[profit] \$$(bn(r.profit)) bn")
    end
    CSV.write(joinpath(OUT, "L1_base.csv"), base)

    k1 = Dict(y => solve_offer(d, "K1"; G = 0.0, firm_year = y) for y in FIRM_YEARS)
    k2, cache = cached_k2(d; G = 0.0)
    k2p(n) = k2(n).profit
    thr = DataFrame([(firm_year = y, K1_profit = k1[y].profit, threshold(k2p, k1[y].profit)...) for y in FIRM_YEARS])
    CSV.write(joinpath(OUT, "L1_threshold_by_firm_year.csv"), thr)
    for r in eachrow(thr)
        say(@sprintf("  firm year %d: K1 \$%s bn  → firm wins above %.1f h/yr", r.firm_year, bn(r.K1_profit), r.X))
    end
    rows = NamedTuple[]
    for X in [Hn(N_BASE), 87.6, 175.2, 438.0, 876.0]
        n = nfor(X)
        wins = [y for y in FIRM_YEARS if k1[y].profit > k2p(n)]
        push!(rows, (target_h = X, curtail_h = Hn(n), K2_profit = k2p(n),
            latest_firm_year_that_wins = isempty(wins) ? 0 : maximum(wins), K1y1_minus_K2 = k1[1].profit - k2p(n)))
    end
    CSV.write(joinpath(OUT, "L1_firm_year_by_curtailment.csv"), DataFrame(rows))
    for X in [0, 20, 60, 100, 150, 200, 300, 500, 750, 1000, 1500, 2000, 3000, 4000, 5000, 6000]
        k2(nfor(X))
    end
    CSV.write(joinpath(OUT, "L1_K2_curve.csv"),
        DataFrame([(n = n, curtail_h = Hn(n), profit = cache[n].profit) for n in sort(collect(keys(cache)))]))
    CSV.write(joinpath(OUT, "L1_K1_by_year.csv"), DataFrame([merge((firm_year = y,), k1[y]) for y in FIRM_YEARS]))
    return k1
end

# ------------------------------------------------------------------ Layer 2
function layer2(k1_noplant)
    say("Layer 2: onsite plant chosen optimally")
    d = make_case()
    # base case, each option
    base = NamedTuple[]
    for (k, mode) in (("K1", :own), ("K1", :bridge), ("K2", :own))
        r, m, br = solve_offer(d, k; mode, keep = true)
        r0 = solve_offer(d, k; G = 0.0, mode)
        CSV.write(joinpath(OUT, "L2_npv_$(k)_$(mode).csv"), br)
        CSV.write(joinpath(OUT, "L2_operations_$(k)_$(mode).csv"), operations_summary(d, m))
        push!(base, merge((mode = String(mode),), r, (profit_G0 = r0.profit, value_of_plant = r.profit - r0.profit)))
        say(@sprintf("  %s %-6s G_E = %6.1f  G_F = %6.1f MW  E[profit] \$%s bn  (plant adds \$%+.0f m)",
            k, mode, r.G_E, r.G_F, bn(r.profit), (r.profit - r0.profit) / 1e6))
    end
    CSV.write(joinpath(OUT, "L2_base.csv"), DataFrame(base))

    # firm: optimal plant by connection year, owned vs bridge
    firm = NamedTuple[]
    for y in FIRM_YEARS, mode in (:own, :bridge)
        r = solve_offer(d, "K1"; firm_year = y, mode)
        push!(firm, merge((firm_year = y, mode = String(mode)), r,
            (profit_G0 = k1_noplant[y].profit, value_of_plant = r.profit - k1_noplant[y].profit)))
        say(@sprintf("  firm yr %d %-6s: G_E %6.1f G_F %6.1f MW, \$%s bn (plant adds \$%+.0f m)",
            y, mode, r.G_E, r.G_F, bn(r.profit), (r.profit - k1_noplant[y].profit) / 1e6))
    end
    firm = DataFrame(firm)
    CSV.write(joinpath(OUT, "L2_firm_by_year.csv"), firm)

    # flexible: optimal plant vs curtailment, and the curtailment where plant first pays
    k2, cache = cached_k2(d; G = nothing)
    k2g, cache0 = cached_k2(d; G = 0.0)
    builds(n) = k2(n).G_total > 0.5
    lo, hi = 0, NMAX
    if !builds(0)
        while hi - lo > 1
            mid = (lo + hi) ÷ 2
            builds(mid) ? (hi = mid) : (lo = mid)
        end
    end
    say(@sprintf("  flexible: plant first pays between %.1f and %.1f h/yr of curtailment", Hn(lo), Hn(hi)))
    for X in [0, 20, 45, 60, 80, 100, 125, 150, 200, 250, 300, 400, 500, 750, 1000, 1500, 2000, 3000, 4000, 5000, 6000]
        k2(nfor(X)); k2g(nfor(X))
    end

    # thresholds with plant optimised on both sides
    thr = NamedTuple[]
    for y in FIRM_YEARS, mode in ("own", "bridge")
        target = only(firm[(firm.firm_year .== y) .& (firm.mode .== mode), :profit])
        t = threshold(n -> k2(n).profit, target)
        push!(thr, (firm_year = y, K1_mode = mode, K1_profit = target, X = t.X,
            K2_G_E_at_X = t.hi <= NMAX ? k2(t.hi).G_E : NaN, K2_G_F_at_X = t.hi <= NMAX ? k2(t.hi).G_F : NaN))
        say(@sprintf("  firm yr %d (%s plant): firm wins above %.1f h/yr", y, mode, t.X))
    end
    CSV.write(joinpath(OUT, "L2_threshold_by_firm_year.csv"), DataFrame(thr))
    curve = DataFrame([(n = n, curtail_h = Hn(n), G_E = cache[n].G_E, G_F = cache[n].G_F, profit = cache[n].profit,
                        profit_G0 = haskey(cache0, n) ? cache0[n].profit : NaN) for n in sort(collect(keys(cache)))])
    curve.value_of_plant = curve.profit .- curve.profit_G0
    CSV.write(joinpath(OUT, "L2_K2_curve.csv"), curve)
    CSV.write(joinpath(OUT, "L2_flex_first_build.csv"), DataFrame(h_no_plant = [Hn(lo)], h_plant = [Hn(hi)],
        G_E = [k2(hi).G_E], G_F = [k2(hi).G_F]))

    # value of the stochastic solution at the base case (offer and plant both free)
    configure!(d)
    rp = solve!(build_model(d))
    θbar = sum(d.p[w] * d.theta[w, 1] for w in d.W)
    ev = solve!(build_model(d; scenarios = ["S1"], theta_override = Dict("S1" => θbar)))
    kev, Gev = offer_choice(ev), plant(ev)
    eev = objective_value(solve!(build_model(d; fix_offer = kev, fix_G = Gev)))
    ws = [(scenario = w, offer = offer_choice(mw), G_E = plant(mw)["E"], G_F = plant(mw)["F"], profit = objective_value(mw))
          for w in d.W for mw in (solve!(build_model(d; scenarios = [w])),)]
    CSV.write(joinpath(OUT, "L2_wait_and_see.csv"), DataFrame(ws))
    CSV.write(joinpath(OUT, "L2_vss.csv"), DataFrame(rp_offer = [offer_choice(rp)], rp_G_E = [plant(rp)["E"]], rp_G_F = [plant(rp)["F"]],
        rp = [objective_value(rp)], ev_offer = [kev], ev_G_E = [Gev["E"]], ev_G_F = [Gev["F"]], eev = [eev],
        vss = [objective_value(rp) - eev], theta_bar = [θbar]))
    say(@sprintf("  MILP: %s G_E %.1f G_F %.1f \$%s bn;  EV plan %s → EEV \$%s bn;  VSS \$%.1f m",
        offer_choice(rp), plant(rp)["E"], plant(rp)["F"], bn(objective_value(rp)), kev, bn(eev), (objective_value(rp) - eev) / 1e6))
end

# ------------------------------------------------------------------ Layer 3
const VARIANTS = [
    (:base, "Base case"),
    (:low_demand, "Demand 40% lower (θ × 0.6)"),
    (:high_demand, "Demand 25% higher (θ × 1.25)"),
    (:urgent30, "Urgent share 30% (from 60%)"),
    (:urgent80, "Urgent share 80% (from 60%)"),
]

function layer3()
    say("Layer 3: scenario analysis (firm connects year 4)")
    rows = NamedTuple[]
    for (v, label) in VARIANTS
        d = make_case(v)
        k1g0 = solve_offer(d, "K1"; G = 0.0)
        k1own = solve_offer(d, "K1"; mode = :own)
        k1br = solve_offer(d, "K1"; mode = :bridge)
        k2g0, _ = cached_k2(d; G = 0.0)
        k2pl, _ = cached_k2(d; G = nothing)
        t0 = threshold(n -> k2g0(n).profit, k1g0.profit)
        town = threshold(n -> k2pl(n).profit, k1own.profit)
        tbr = threshold(n -> k2pl(n).profit, k1br.profit)
        b = k2pl(N_BASE)
        push!(rows, (
            variant = String(v), label = label,
            K1_G0 = k1g0.profit, K2_G0 = k2g0(N_BASE).profit,
            K1_own = k1own.profit, K1_own_G_E = k1own.G_E, K1_own_G_F = k1own.G_F,
            K1_bridge = k1br.profit, K1_bridge_G_E = k1br.G_E, K1_bridge_G_F = k1br.G_F,
            K2 = b.profit, K2_G_E = b.G_E, K2_G_F = b.G_F,
            X_G0 = t0.X, X_plant_own = town.X, X_plant_bridge = tbr.X,
        ))
        r = rows[end]
        say(@sprintf("  %-32s G=0: K1 \$%s K2 \$%s (X %.0f h) | plant: K1 own \$%s, bridge \$%s, K2 \$%s (X own %.0f, bridge %.0f h)",
            label, bn(r.K1_G0), bn(r.K2_G0), r.X_G0, bn(r.K1_own), bn(r.K1_bridge), bn(r.K2), r.X_plant_own, r.X_plant_bridge))
        CSV.write(joinpath(OUT, "L3_scenarios.csv"), DataFrame(rows))
    end
end

checks()
k1 = layer1()
layer2(k1)
layer3()
say("Done. Wrote ", OUT)
