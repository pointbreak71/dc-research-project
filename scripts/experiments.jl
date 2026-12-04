"""Experiments of the final report, Section 6 (Steps 1–5 and the sensitivity analysis).
Each task returns a NamedTuple of DataFrames; scripts/run_experiments.jl writes them to outputs/.
"""

include(joinpath(@__DIR__, "..", "src", "model.jl"))
using DataFrames, Printf

const NOGEN = String[]
const FIRM_YEARS = 1:6
const H_GRID = [0, 25, 50, 75, 100, 144, 200, 300, 500, 750, 1000, 1500, 2000]   # h/yr, flexible offer

"Number of top-price modelled hours whose weighted count is closest to H (same rule as the data)."
function n_for(d, H)
    order = sort(d.T; by = t -> d.lambda[t], rev = true)
    n, cum = 0, 0.0
    for t in order
        cum + d.wt[t] / 2 > H + 1e-9 && break
        n += 1; cum += d.wt[t]
    end
    return n
end
hours_for(d, n) = sum(d.wt[t] for t in sort(d.T; by = t -> d.lambda[t], rev = true)[1:n]; init = 0.0)

"Solve offer k and summarise in one row."
function run(d, k; techs = d.I, extra = (;), keep = false, kw...)
    m = solve!(build_model(d, k; techs, kw...))
    br = npv_breakdown(d, m)
    ex(c) = sum(br.p .* br[!, c])
    Gt = plant_by_tech(d, m)
    Gv = plant(m)
    row = (; extra..., offer = k, generation = !isempty(techs), npv = objective_value(m),
        (Symbol("npv_", w) => br.profit[n] for (n, w) in enumerate(br.scenario))...,
        (Symbol("G_", i) => Gt[i] for i in d.I)..., G_total = sum(values(Gt)),
        G_start_1 = sum((v for ((_, s), v) in Gv if s == 1); init = 0.0),
        G_start_later = sum((v for ((_, s), v) in Gv if s > 1); init = 0.0),
        work_summary(d, m)...,
        revenue = ex(:revenue), overdue_penalty = ex(:overdue_penalty), drop_penalty = ex(:drop_penalty),
        fuel = ex(:fuel), wear = ex(:wear), grid_energy = ex(:grid_energy), plant_capital = br.plant_capital[1],
        fixed_charges = br.fixed_charges[1], upfront = br.upfront[1])
    return keep ? (row, m, br) : row
end

# ------------------------------------------------------------------ checks
function task_checks()
    rows = NamedTuple[]
    chk(name, pass, detail) = push!(rows, (check = name, pass = pass, detail = detail))
    d = load_case()
    fixG = Dict(("F", 1) => 50.0, ("S", 5) => 40.0, ("C", 1) => 60.0, ("E", 1) => 20.0)
    a_ = objective_value(solve!(build_model(d, "K1"; fix_G = fixG)))
    b_ = objective_value(solve!(build_model(d, "K1"; fix_G = fixG, aggregate_years = false)))
    chk("year aggregation exact", abs(a_ - b_) <= 1e-6 * abs(b_), @sprintf("%.6e vs %.6e", a_, b_))

    m = solve!(build_model(d, "K2"; techs = NOGEN, scenarios = ["S1"]))
    curt = [t for t in d.T if d.mask["K2", t] > 0]
    YG = m.ext[:YG]
    xc = sum(value(m[:x][j, "S1", y, t]) for j in d.J, (y, _, _) in YG, t in curt)
    dU = sum(value(m[:u]["U", "S1", y, t]) for (y, _, _) in YG, t in d.T)
    dUc = sum(value(m[:u]["U", "S1", y, t]) for (y, _, _) in YG, t in curt)
    dD = sum(value(m[:u]["D", "S1", y, t]) for (y, _, _) in YG, t in d.T)
    chk("flexible, no generation: no compute in curtailed hours; urgent work lost only then", xc < 1e-3 && abs(dU - dUc) < 1e-3,
        @sprintf("compute in curtailed hours %.1e; urgent dropped outside them %.1e; deferrable dropped %.0f GPU-h", xc, dU - dUc, dD))

    m = solve!(build_model(d, "K1"; techs = NOGEN, scenarios = ["S1"]))
    pre = sum(value(m[:x][j, "S1", y, t]) for j in d.J, (y, _, _) in m.ext[:YG] if y < d.ycon["K1"] for t in d.T)
    idle_on = all(value(m[:s_]["S1", y, t]) < 1e-6 for (y, _, _) in m.ext[:YG] if y >= d.ycon["K1"] for t in d.T)
    chk("firm, no generation: no compute before connection; fleet on once connected", pre < 1e-3 && idle_on, @sprintf("%.1e GPU-h before connection", pre))

    m = solve!(build_model(d, "K1"))
    br = npv_breakdown(d, m)
    neg = minimum(Matrix(br[:, [:revenue, :overdue_penalty, :drop_penalty, :fuel, :wear, :grid_energy, :plant_capital, :fixed_charges, :upfront]]))
    chk("NPV components non-negative", neg >= -1e-3, @sprintf("min component %.2e", neg))
    gpre = maximum((value(m[:g][i, w, y, t]) for i in m.ext[:It], w in m.ext[:W], (y, _, _) in m.ext[:YG], t in d.T
        if sum((value(m[:G][(i, s)]) for s in starts(d, "K1", i) if s + d.L[i] <= y); init = 0.0) < 1e-9); init = 0.0)
    chk("no generation before commissioning", gpre < 1e-6, @sprintf("max output %.1e MW", gpre))
    return (checks = DataFrame(rows),)
end

# ------------------------------------------------------------------ Steps 1–3 base runs
function task_base()
    d = load_case()
    rows = NamedTuple[]
    brs = DataFrame()
    for (step, k, techs, label) in (("1", "K1", NOGEN, "Baseline: firm, no generation"),
                                    ("2", "K2", NOGEN, "Flexible, no generation"),
                                    ("3", "K1", d.I, "Firm + generation"),
                                    ("3", "K2", d.I, "Flexible + generation"))
        r, m, br = run(d, k; techs, keep = true, extra = (step = step, label = label))
        push!(rows, r)
        br.label .= label
        append!(brs, br)
    end
    return (base = DataFrame(rows), breakdown = brs)
end

# ------------------------------------------------------------------ Step 2 break-even curve (no generation)
"""Firm value by connection year, the flexible value curve over curtailment hours and, for each
firm year, the curtailment hours at which the two offers are worth the same (bisection on the
nested set of top-price hours, linear interpolation between neighbours)."""
function breakeven(d; tag = (;))
    k1 = Dict{Int,Float64}()
    for y in FIRM_YEARS
        d.ycon["K1"] = y
        k1[y] = objective_value(solve!(build_model(d, "K1"; techs = NOGEN)))
    end
    d.ycon["K1"] = 5
    NMAX = length(d.T)
    cache = Dict{Int,Float64}()
    k2(n) = get!(cache, n) do
        set_curtailment_n!(d, "K2", n)
        objective_value(solve!(build_model(d, "K2"; techs = NOGEN)))
    end
    rows = NamedTuple[]
    for y in FIRM_YEARS
        target = k1[y]
        if k2(0) < target
            X = 0.0
        elseif k2(NMAX) >= target
            X = Inf
        else
            lo, hi = 0, NMAX
            while hi - lo > 1
                mid = (lo + hi) ÷ 2
                k2(mid) >= target ? (lo = mid) : (hi = mid)
            end
            a_, b_ = k2(lo), k2(hi)
            X = hours_for(d, lo) + (a_ - target) / (a_ - b_) * (hours_for(d, hi) - hours_for(d, lo))
        end
        push!(rows, (; tag..., firm_year = y, K1_npv = target, breakeven_h = X))
    end
    for H in H_GRID
        k2(n_for(d, H))
    end
    curve = DataFrame([(; tag..., n = n, curtail_h = hours_for(d, n), K2_npv = v) for (n, v) in sort(collect(cache))])
    set_curtailment_n!(d, "K2", n_for(d, 144.0))
    return DataFrame(rows), curve
end

function task_breakeven()
    d = load_case()
    be, curve = breakeven(d; tag = (case = "base",))
    return (breakeven = be, curve = curve)
end

# ------------------------------------------------------------------ Steps 3–4 generation
"Flexible offer with generation over curtailment hours, and the threshold where backup first pays."
function task_backup()
    d = load_case()
    res = Dict{Int,NamedTuple}()
    solve_n(n) = get!(res, n) do
        H = set_curtailment_n!(d, "K2", n)
        g = run(d, "K2"; extra = (curtail_h = H,))
        g0 = objective_value(solve!(build_model(d, "K2"; techs = NOGEN)))
        merge(g, (npv_nogen = g0, value_of_generation = g.npv - g0))
    end
    for H in H_GRID
        solve_n(n_for(d, H))
    end
    ns = sort(collect(keys(res)))
    builds(n) = solve_n(n).G_total > 0.5
    first_build = nothing
    for (a_, b_) in zip(ns[1:end-1], ns[2:end])
        if !builds(a_) && builds(b_)
            lo, hi = a_, b_
            while hi - lo > 1
                mid = (lo + hi) ÷ 2
                builds(mid) ? (hi = mid) : (lo = mid)
            end
            first_build = (h_without = hours_for(d, lo), h_with = hours_for(d, hi), techs = solve_n(hi))
            break
        end
    end
    curve = DataFrame([res[n] for n in sort(collect(keys(res)))])
    fb = first_build === nothing ? DataFrame(note = ["generation built at every curtailment level tested"]) :
         DataFrame([merge((h_no_build = first_build.h_without, h_first_build = first_build.h_with), first_build.techs)])
    return (backup_curve = curve, backup_first = fb)
end

"Firm offer with generation as the wait for the grid lengthens."
function task_bridge()
    d = load_case()
    rows = NamedTuple[]
    for y in 1:8
        d.ycon["K1"] = y
        g = run(d, "K1"; extra = (firm_year = y,))
        g0 = objective_value(solve!(build_model(d, "K1"; techs = NOGEN)))
        push!(rows, merge(g, (npv_nogen = g0, value_of_generation = g.npv - g0)))
    end
    return (bridge = DataFrame(rows),)
end

# ------------------------------------------------------------------ Step 5 uncertainty
function task_uncertainty()
    d = load_case()
    best(f) = (vals = Dict(k => f(k) for k in d.K); kbest = argmax(k -> objective_value(vals[k]), d.K); (kbest, vals[kbest], vals))
    rp_k, rp, _ = best(k -> solve!(build_model(d, k)))
    θbar = sum(d.p[w] * d.theta[w, 1] for w in d.W)
    ev_k, ev, _ = best(k -> solve!(build_model(d, k; scenarios = ["S1"], theta_override = Dict("S1" => θbar))))
    eev = objective_value(solve!(build_model(d, ev_k; fix_G = plant(ev))))
    ws = Dict(w => best(k -> solve!(build_model(d, k; scenarios = [w]))) for w in d.W)
    Ews = sum(d.p[w] * objective_value(ws[w][2]) for w in d.W)
    tot(m) = sum(values(plant(m)); init = 0.0)
    return (vss_evpi = DataFrame([(;
        rp_offer = rp_k, rp = objective_value(rp), rp_G = tot(rp), theta_bar = θbar,
        ev_offer = ev_k, ev_G = tot(ev), eev = eev, vss = objective_value(rp) - eev,
        (Symbol("ws_", w) => objective_value(ws[w][2]) for w in d.W)..., (Symbol("ws_offer_", w) => ws[w][1] for w in d.W)...,
        (Symbol("ws_G_", w) => tot(ws[w][2]) for w in d.W)..., e_ws = Ews, evpi = Ews - objective_value(rp))]),)
end

# ------------------------------------------------------------------ sensitivity analysis
set_margin!(d, f) = (for j in d.J; d.r[j] *= f; d.rho[j] *= f; d.phi[j] *= f; end; d)

const SENS = [
    ("Urgent share", "40%", d -> set_urgent_share!(d, 0.4)),
    ("Urgent share", "50%", d -> set_urgent_share!(d, 0.5)),
    ("Urgent share", "60% (base)", d -> d),
    ("Urgent share", "70%", d -> set_urgent_share!(d, 0.7)),
    ("Urgent share", "80%", d -> set_urgent_share!(d, 0.8)),
    ("Compute margin", "-50%", d -> set_margin!(d, 0.5)),
    ("Compute margin", "+50%", d -> set_margin!(d, 1.5)),
    ("Wear cost", "none", d -> (for i in d.I; d.wear[i] = 0.0; end)),
    ("Wear cost", "x3", d -> (for i in d.I; d.wear[i] *= 3; end)),
]

function task_sens(n)
    grp, case, f = SENS[n]
    d = load_case()
    f(d)
    tag = (group = grp, case = case)
    rows = [run(d, k; techs, extra = (; tag..., label = lab))
            for (k, techs, lab) in (("K1", NOGEN, "Firm, no generation"), ("K2", NOGEN, "Flexible, no generation"),
                                    ("K1", d.I, "Firm + generation"), ("K2", d.I, "Flexible + generation"))]
    out = (sensitivity = DataFrame(rows),)
    if grp != "Wear cost"
        be, curve = breakeven(d; tag)
        out = merge(out, (sens_breakeven = be, sens_curve = curve))
    end
    return out
end
