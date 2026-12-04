"""Experiments of final-project.docx, Section 5.2.
  1. Firm vs flexible offer, no on-site generation.
  2. Both offers with on-site generation; the optimal generation mix.
  3. Sensitivity: the flexible offer's curtailed hours (0–2,190 h/yr) and the urgent share of work
     (0–100% in steps of 10 points), each with and without generation, all else at base values.
Each task returns a NamedTuple of DataFrames; scripts/run_experiments.jl writes them to outputs/.
"""

include(joinpath(@__DIR__, "..", "src", "model.jl"))
using DataFrames, Printf

const NOGEN = String[]
const H_GRID = [0, 144, 250, 500, 750, 1000, 1250, 1500, 1750, 2000, 2190]    # h/yr, flexible offer
const SHARES = 0.0:0.1:1.0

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

"Solve offer k and summarise in one row (plus the plant by technology and start year)."
function run(d, k; techs = d.I, extra = (;), keep = false, kw...)
    m = solve!(build_model(d, k; techs, kw...))
    br = npv_breakdown(d, m)
    ex(c) = sum(br.p .* br[!, c])
    Gt = plant_by_tech(d, m)
    row = (; extra..., offer = k, generation = !isempty(techs), npv = objective_value(m),
        (Symbol("npv_", w) => br.profit[n] for (n, w) in enumerate(br.scenario))...,
        (Symbol("G_", i) => Gt[i] for i in d.I)..., G_total = sum(values(Gt)),
        work_summary(d, m)...,
        revenue = ex(:revenue), overdue_penalty = ex(:overdue_penalty), drop_penalty = ex(:drop_penalty),
        fuel = ex(:fuel), startup = ex(:startup), grid_energy = ex(:grid_energy), plant_capital = br.plant_capital[1],
        fixed_charges = br.fixed_charges[1], upfront = br.upfront[1])
    builds = DataFrame([(; extra..., offer = k, tech = i, start_year = s, in_service = s + d.L[i], MW = v)
                        for ((i, s), v) in sort(collect(plant(m))) if v > 0.05])
    return keep ? (row, builds, m, br) : (row, builds)
end

# ------------------------------------------------------------------ checks
function task_checks()
    rows = NamedTuple[]
    chk(name, pass, detail) = push!(rows, (check = name, pass = pass, detail = detail))
    d = load_case()
    fixG = Dict(("F", 1) => 50.0, ("S", 3) => 40.0, ("C", 1) => 60.0, ("A", 6) => 20.0)
    a_ = objective_value(solve!(build_model(d, "K1"; fix_G = fixG)))
    b_ = objective_value(solve!(build_model(d, "K1"; fix_G = fixG, aggregate_years = false)))
    chk("year aggregation exact", abs(a_ - b_) <= 1e-6 * abs(b_), @sprintf("%.6e vs %.6e", a_, b_))

    m = solve!(build_model(d, "K2"; techs = NOGEN, scenarios = ["S1"]))
    curt = [t for t in d.T if d.mask["K2", t] > 0]
    YG = m.ext[:YG]
    xc = sum(value(m[:x][j, "S1", y, t]) for j in d.J, (y, _, _) in YG, t in curt)
    dU = sum(value(m[:u]["U", "S1", y, t]) for (y, _, _) in YG, t in d.T)
    dUc = sum(value(m[:u]["U", "S1", y, t]) for (y, _, _) in YG, t in curt)
    chk("flexible, no generation: no compute in curtailed hours; urgent work lost only then", xc < 1e-3 && abs(dU - dUc) < 1e-2 * max(1, dU),
        @sprintf("compute in curtailed hours %.1e; urgent dropped outside them %.1e of %.1e", xc, dU - dUc, dU))

    m = solve!(build_model(d, "K1"; techs = NOGEN, scenarios = ["S1"]))
    pre = sum(value(m[:x][j, "S1", y, t]) for j in d.J, (y, _, _) in m.ext[:YG] if y < d.ycon["K1"] for t in d.T)
    chk("firm, no generation: no compute before connection", pre < 1e-3, @sprintf("%.1e GPU-h before connection", pre))

    m = solve!(build_model(d, "K2"))
    br = npv_breakdown(d, m)
    neg = minimum(Matrix(br[:, [:revenue, :overdue_penalty, :drop_penalty, :fuel, :startup, :plant_capital, :fixed_charges, :upfront]]))
    chk("NPV cost components non-negative", neg >= -1e-3, @sprintf("min component %.2e", neg))
    Gav(i, y) = sum((value(m[:G][(i, s)]) for s in starts(d, "K2", i) if s + d.L[i] <= y); init = 0.0)
    gpre = maximum((value(m[:g][i, w, y, t]) for i in m.ext[:It], w in m.ext[:W], (y, _, _) in m.ext[:YG], t in d.T if Gav(i, y) < 1e-6); init = 0.0)
    chk("no generation before commissioning", gpre < 1e-4, @sprintf("max output %.1e MW", gpre))
    viol = maximum((d.mu[i] * value(m[:mo][i, w, y, t]) - value(m[:g][i, w, y, t]) for i in m.ext[:Iu], w in m.ext[:W],
                    (y, _, _) in m.ext[:YG], t in d.T); init = 0.0)
    chk("minimum stable load respected", viol < 1e-4, @sprintf("max violation %.1e MW", viol))
    return (checks = DataFrame(rows),)
end

# ------------------------------------------------------------------ Experiments 1 and 2
function task_base()
    d = load_case()
    rows, builds, brs = NamedTuple[], DataFrame(), DataFrame()
    for (exp, k, techs, label) in (("1", "K1", NOGEN, "Firm, no generation"), ("1", "K2", NOGEN, "Flexible, no generation"),
                                   ("2", "K1", d.I, "Firm + generation"), ("2", "K2", d.I, "Flexible + generation"))
        r, b, m, br = run(d, k; techs, keep = true, extra = (experiment = exp, label = label))
        push!(rows, r)
        append!(builds, b; cols = :union)
        br.label .= label
        append!(brs, br)
    end
    return (base = DataFrame(rows), base_builds = builds, breakdown = brs)
end

# ------------------------------------------------------------------ Experiment 3a: curtailed hours
"""Flexible offer over the curtailment grid, with or without generation, and the curtailment at
which it falls to the firm offer's value (bisection on the nested set of top-price hours, linear
interpolation between neighbours)."""
function task_curtailment(gen::Bool)
    d = load_case()
    techs = gen ? d.I : NOGEN
    tag = (generation = gen,)
    firm = objective_value(solve!(build_model(d, "K1"; techs)))
    cache = Dict{Int,Any}()
    solve_n(n) = get!(cache, n) do
        H = set_curtailment_n!(d, "K2", n)
        run(d, "K2"; techs, extra = (; tag..., n = n, curtail_h = H))
    end
    for H in H_GRID
        solve_n(n_for(d, H))
    end
    v(n) = solve_n(n)[1].npv
    NMAX = n_for(d, maximum(H_GRID))
    cross = if v(0) < firm
        0.0
    elseif v(NMAX) >= firm
        Inf
    else
        grid = sort(collect(keys(cache)))
        lo = maximum(n for n in grid if v(n) >= firm); hi = minimum(n for n in grid if v(n) < firm)
        while hi - lo > 1
            mid = (lo + hi) ÷ 2
            v(mid) >= firm ? (lo = mid) : (hi = mid)
        end
        hours_for(d, lo) + (v(lo) - firm) / (v(lo) - v(hi)) * (hours_for(d, hi) - hours_for(d, lo))
    end
    ks = sort(collect(keys(cache)))
    return (curt_curve = DataFrame([cache[n][1] for n in ks]),
            curt_builds = reduce((a, b) -> vcat(a, b; cols = :union), [cache[n][2] for n in ks]; init = DataFrame()),
            curt_cross = DataFrame([(; tag..., firm_npv = firm, crossing_h = cross)]))
end

# ------------------------------------------------------------------ Experiment 3b: urgent share
function task_urgent(share)
    d = load_case()
    set_urgent_share!(d, share)
    rows, builds = NamedTuple[], DataFrame()
    for (k, techs, lab) in (("K1", NOGEN, "Firm, no generation"), ("K2", NOGEN, "Flexible, no generation"),
                            ("K1", d.I, "Firm + generation"), ("K2", d.I, "Flexible + generation"))
        r, b = run(d, k; techs, extra = (urgent_share = share, label = lab))
        push!(rows, r)
        append!(builds, b; cols = :union)
    end
    return (urgent = DataFrame(rows), urgent_builds = builds)
end
