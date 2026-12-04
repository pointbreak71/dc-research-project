"""Two-stage stochastic model of how a hyperscaler should secure power for an AI campus
(the formulation in final-project.docx, Section 4).

Stage 1 (one run per grid offer k ∈ {K1 firm, K2 flexible}, keeping the more profitable): capacity
G[i, s] (MW) of technology i ∈ {E reciprocating engines, A aeroderivative turbines, S industrial
simple-cycle turbines, F solid oxide fuel cells, C combined cycle} whose construction starts in year
s ∈ {1, …, 15}. It is in service from year s + L_i. Γ_(i,s) = δ_s K_i + f_i Σ_{y ≥ s+L_i} δ_y: capital
paid at construction start, fixed O&M from commissioning. Site limit on capacity in service.

Stage 2 (each scenario ω, year y, representative-week hour t): work processed x, dropped u and
overdue o per class; powered-on GPUs n; on-site output g, online capacity m, start-ups σ, ramping
d⁺/d⁻ (linear relaxation of unit commitment, blocks cyclic); grid imports q.

Implementation notes (all exact):
  * Years with the same operating problem (grid connected or not, which (i, s) plants are in
    service, θ_ω,y) are solved once and weighted by their summed discount factors.
  * m and σ are only created for technologies with a start-up cost (with c^S = 0, m = g is
    optimal and the minimum-load constraint never binds); d⁺/d⁻ only where the ramp limit < 1 or
    the ramping cost > 0 (otherwise C10–C11 cannot bind, since |g_t − g_{t−1}| ≤ α G^avail).
  * Start years s with s + L_i > 15 are dropped (such plant never enters service).
"""

using CSV, DataFrames, Gurobi, JuMP

const ROOT = dirname(@__DIR__)
const GRB_ENV = Ref{Gurobi.Env}()
grb_env() = (isassigned(GRB_ENV) || (GRB_ENV[] = Gurobi.Env()); GRB_ENV[])

Base.@kwdef mutable struct CaseData
    K::Vector{String}
    J::Vector{String}
    JU::Vector{String}
    W::Vector{String}
    Y::Vector{Int}
    T::Vector{Int}
    I::Vector{String}
    first_of_block::Dict{Int,Bool}
    last_of_block::Dict{Int,Bool}
    hour_in_block::Dict{Int,Int}
    wt::Dict{Int,Float64}
    hot::Dict{Int,Bool}
    lambda::Dict{Int,Float64}
    mask::Dict{Tuple{String,Int},Float64}
    A::Dict{Tuple{String,String,Int},Float64}
    cumA::Dict{Tuple{String,String,Int},Float64}
    p::Dict{String,Float64}
    theta::Dict{Tuple{String,Int},Float64}
    wacc::Float64
    delta::Dict{Int,Float64}
    D::Dict{String,Int}
    r::Dict{String,Float64}
    rho::Dict{String,Float64}
    phi::Dict{String,Float64}
    C::Float64
    e::Float64                 # MW per busy GPU
    e0::Float64                # MW per idle GPU
    PUE::Float64
    Gmax::Float64
    gas::Float64
    capex::Dict{String,Float64}      # USD/MW
    fom::Dict{String,Float64}        # USD/MW-yr
    vom::Dict{String,Float64}
    hr::Dict{String,Float64}         # MMBtu/MWh
    L::Dict{String,Int}              # lead time from campus energisation (years)
    life::Dict{String,Int}
    alpha::Dict{Tuple{String,Int},Float64}
    R::Dict{String,Float64}          # ramp limit, share of capacity per hour (1 = none)
    mu::Dict{String,Float64}         # minimum stable load, share of online capacity
    cS::Dict{String,Float64}         # start-up cost, USD per MW started
    cR::Dict{String,Float64}         # ramping cost, USD per MW ramped
    ycon::Dict{String,Int}
    P::Dict{String,Float64}
    F::Dict{String,Float64}
    U::Dict{String,Float64}
end

cG(d::CaseData, i) = d.hr[i] * d.gas + d.vom[i]
crf(r, n) = r / (1 - (1 + r)^-n)
a(d::CaseData, k, y) = y >= d.ycon[k] ? 1.0 : 0.0
"Share of offer k's import limit available in (y, t)."
gridshare(d::CaseData, k, y, t) = a(d, k, y) * (1 - get(d.mask, (k, t), 0.0))
"Present cost Γ_(i,s) of 1 MW of technology i whose construction starts in year s."
Gamma(d::CaseData, i, s) = d.delta[s] * d.capex[i] + d.fom[i] * sum(d.delta[y] for y in d.Y if y >= s + d.L[i]; init = 0.0)

function recompute_cumA!(d::CaseData)
    for j in d.J, w in d.W
        run = 0.0
        for t in d.T
            d.first_of_block[t] && (run = 0.0)
            run += d.A[j, w, t]
            d.cumA[j, w, t] = run
        end
    end
    return d
end

"Rescale arrivals of each class (e.g. to change the urgent share at fixed total volume)."
function scale_arrivals!(d::CaseData, factor::Dict{String,Float64})
    for (j, w, t) in keys(d.A)
        d.A[j, w, t] *= factor[j]
    end
    return recompute_cumA!(d)
end

"Set the urgent share of volume (base 0.6) at fixed total volume."
function set_urgent_share!(d::CaseData, share)
    base = Dict(j => sum(d.A[j, d.W[1], t] for t in d.T) for j in d.J)
    tot = sum(values(base))
    return scale_arrivals!(d, Dict("U" => share * tot / base["U"], "D" => (1 - share) * tot / base["D"]))
end

"Curtail offer k fully in the n highest-price modelled hours (nested in n). Returns h/yr."
function set_curtailment_n!(d::CaseData, k, n)
    order = sort(d.T; by = t -> d.lambda[t], rev = true)
    for t in d.T; d.mask[k, t] = 0.0; end
    for t in order[1:n]; d.mask[k, t] = 1.0; end
    return sum(d.wt[t] for t in order[1:n]; init = 0.0)
end

function load_case(datadir = joinpath(ROOT, "data"))
    rd(f) = CSV.read(joinpath(datadir, f), DataFrame)
    par = Dict(String(r.name) => Float64(r.value) for r in eachrow(rd("parameters.csv")))
    cls, scen, th, off = rd("classes.csv"), rd("scenarios.csv"), rd("theta_by_year.csv"), rd("offers.csv")
    hrs, cur, arr, tech = rd("hours.csv"), rd("curtailment.csv"), rd("arrivals.csv"), rd("technologies.csv")
    T = Int.(hrs.t)
    hib = Dict(Int(r.t) => Int(r.hour_in_block) for r in eachrow(hrs))
    nb = Int(par["hours_per_block"])
    Y = collect(1:Int(par["n_years"]))
    hot = Dict(Int(r.t) => Bool(r.hot) for r in eachrow(hrs))
    wacc = par["WACC"]
    col(c) = Dict(String(r.i) => Float64(r[c]) for r in eachrow(tech))
    d = CaseData(
        K = String.(off.k), J = String.(cls.j), JU = String.(cls.j[cls.urgent]), W = String.(scen.w), Y = Y, T = T,
        I = String.(tech.i),
        first_of_block = Dict(t => hib[t] == 1 for t in T), last_of_block = Dict(t => hib[t] == nb for t in T),
        hour_in_block = hib, wt = Dict(Int(r.t) => Float64(r.w) for r in eachrow(hrs)), hot = hot,
        lambda = Dict(Int(r.t) => Float64(r.lambda) for r in eachrow(hrs)),
        mask = Dict((String(r.k), Int(r.t)) => Float64(r.E) for r in eachrow(cur)),
        A = Dict((String(r.j), String(r.w), Int(r.t)) => Float64(r.A) for r in eachrow(arr)),
        cumA = Dict{Tuple{String,String,Int},Float64}(),
        p = Dict(String(r.w) => Float64(r.p) for r in eachrow(scen)),
        theta = Dict((String(r.w), Int(r.y)) => Float64(r.theta) for r in eachrow(th)),
        wacc = wacc, delta = Dict(y => 1 / (1 + wacc)^y for y in Y),
        D = Dict(String(r.j) => Int(r.deadline_h) for r in eachrow(cls)),
        r = Dict(String(r.j) => Float64(r.r) for r in eachrow(cls)),
        rho = Dict(String(r.j) => Float64(r.rho) for r in eachrow(cls)),
        phi = Dict(String(r.j) => Float64(r.phi) for r in eachrow(cls)),
        C = par["C"], e = par["e"], e0 = par["e0"], PUE = par["PUE"], Gmax = par["Gmax"], gas = par["gas_price"],
        capex = Dict(i => 1000v for (i, v) in col(:capex_per_kW)), fom = Dict(i => 1000v for (i, v) in col(:fom_per_kW_yr)),
        vom = col(:vom), hr = col(:heat_rate_MMBtu_per_MWh),
        L = Dict(String(r.i) => Int(r.lead_yr) for r in eachrow(tech)),
        life = Dict(String(r.i) => Int(r.life_yr) for r in eachrow(tech)),
        alpha = Dict((String(r.i), t) => (hot[t] ? Float64(r.alpha_hot) : Float64(r.alpha_normal)) for r in eachrow(tech) for t in T),
        R = col(:ramp), mu = col(:min_load), cS = col(:startup_per_MW), cR = col(:ramp_cost_per_MW),
        ycon = Dict(String(r.k) => Int(r.ycon) for r in eachrow(off)),
        P = Dict(String(r.k) => Float64(r.P) for r in eachrow(off)),
        F = Dict(String(r.k) => Float64(r.F) for r in eachrow(off)),
        U = Dict(String(r.k) => Float64(r.U) for r in eachrow(off)),
    )
    return recompute_cumA!(d)
end

"Construction start years: any year from which the plant can still enter service within the horizon."
starts(d::CaseData, k, i) = [s for s in d.Y if s + d.L[i] <= maximum(d.Y)]

"""Group years with identical operating problems: (rep year, years, Σδ)."""
function year_groups(d::CaseData, k, IS; W = d.W, theta = (w, y) -> d.theta[w, y], aggregate = true)
    aggregate || return [(y, [y], d.delta[y]) for y in d.Y]
    sig(y) = (a(d, k, y), Tuple(y >= s + d.L[i] for (i, s) in IS), Tuple(theta(w, y) for w in W))
    groups = Dict{Any,Vector{Int}}()
    for y in d.Y
        push!(get!(groups, sig(y), Int[]), y)
    end
    return sort([(minimum(ys), ys, sum(d.delta[y] for y in ys)) for ys in values(groups)]; by = first)
end

"""
Build the extensive form for grid offer `k`. Keywords:
  techs           technologies that may be built (default all; String[] = no onsite generation)
  fix_G           Dict((i, s) => MW) to fix stage-1 capacity
  scenarios       subset of Ω (probabilities renormalised)
"""
function build_model(d::CaseData, k; techs = d.I, fix_G = nothing, scenarios = nothing, aggregate_years = true, silent = true)
    W = scenarios === nothing ? d.W : scenarios
    pw = Dict(w => d.p[w] / sum(d.p[v] for v in W) for w in W)
    θ(w, y) = d.theta[w, y]
    IS = Tuple{String,Int}[(i, s) for i in techs for s in starts(d, k, i)]
    It = String[i for i in d.I if any(is -> is[1] == i, IS)]
    YG = year_groups(d, k, IS; W, theta = θ, aggregate = aggregate_years)
    Yr = [gr[1] for gr in YG]
    T, J = d.T, d.J
    Iu = String[i for i in It if d.cS[i] > 0]                          # need m (online) and σ (start-ups)
    Ir = String[i for i in It if d.R[i] < 1 || d.cR[i] > 0]            # need d⁺, d⁻
    nb = maximum(values(d.hour_in_block))
    prev(t) = d.first_of_block[t] ? t + nb - 1 : t - 1                 # blocks repeat cyclically

    m = Model(() -> Gurobi.Optimizer(grb_env()))
    silent && set_silent(m)
    nthreads = parse(Int, get(ENV, "GRB_THREADS", "0"))
    nthreads > 0 && set_optimizer_attribute(m, "Threads", nthreads)
    set_optimizer_attribute(m, "Method", 2)                            # barrier
    set_optimizer_attribute(m, "Crossover", 0)
    set_optimizer_attribute(m, "BarConvTol", 1e-9)

    @variable(m, G[IS] >= 0)
    @variable(m, x[J, W, Yr, T] >= 0)
    @variable(m, u[J, W, Yr, T] >= 0)
    @variable(m, o[J, W, Yr, T] >= 0)
    @variable(m, B[J, W, Yr, T] >= 0)                                  # cumulative processed + dropped
    @variable(m, n[W, Yr, T] >= 0)                                     # powered-on GPUs
    @variable(m, g[It, W, Yr, T] >= 0)
    @variable(m, mo[Iu, W, Yr, T] >= 0)                                # online capacity
    @variable(m, sg[Iu, W, Yr, T] >= 0)                                # start-ups
    @variable(m, dp[Ir, W, Yr, T] >= 0)
    @variable(m, dm[Ir, W, Yr, T] >= 0)
    @variable(m, q[W, Yr, T] >= 0)
    if fix_G !== nothing
        for is in IS
            fix(G[is], get(fix_G, is, 0.0); force = true)
        end
    end
    Gav(i, y) = sum((G[(i, s)] for s in starts(d, k, i) if s + d.L[i] <= y && (i, s) in IS); init = 0.0)
    isempty(IS) || @constraint(m, sum(G[is] for is in IS) <= d.Gmax)   # site limit (binding in year 15)

    for w in W, y in Yr, t in T
        for j in J
            pb = d.first_of_block[t] ? 0.0 : B[j, w, y, t-1]
            @constraint(m, B[j, w, y, t] == pb + x[j, w, y, t] + u[j, w, y, t])
            @constraint(m, B[j, w, y, t] <= θ(w, y) * d.cumA[j, w, t])                      # C1
            if d.hour_in_block[t] - d.D[j] >= 1                                             # C2
                @constraint(m, B[j, w, y, t] + o[j, w, y, t] >= θ(w, y) * d.cumA[j, w, t-d.D[j]])
            end
            j in d.JU && fix(o[j, w, y, t], 0.0; force = true)                             # C3
            d.last_of_block[t] && @constraint(m, B[j, w, y, t] == θ(w, y) * d.cumA[j, w, t]) # C4
        end
        busy = sum(x[j, w, y, t] for j in J)
        @constraint(m, busy <= n[w, y, t])                                                  # C5
        @constraint(m, n[w, y, t] <= d.C)
        @constraint(m, d.PUE * (d.e * busy + d.e0 * (n[w, y, t] - busy)) ==                # C6
            sum((g[i, w, y, t] for i in It); init = 0.0) + q[w, y, t])
        for i in It
            if i in Iu
                @constraint(m, mo[i, w, y, t] <= d.alpha[i, t] * Gav(i, y))                 # C7
                @constraint(m, g[i, w, y, t] <= mo[i, w, y, t])                             # C8
                @constraint(m, g[i, w, y, t] >= d.mu[i] * mo[i, w, y, t])
                @constraint(m, sg[i, w, y, t] >= mo[i, w, y, t] - mo[i, w, y, prev(t)])     # C9
            else
                @constraint(m, g[i, w, y, t] <= d.alpha[i, t] * Gav(i, y))                  # C7–C8 with m = g
            end
            if i in Ir
                @constraint(m, g[i, w, y, t] - g[i, w, y, prev(t)] == dp[i, w, y, t] - dm[i, w, y, t])  # C10
                @constraint(m, dp[i, w, y, t] <= d.R[i] * Gav(i, y))                       # C11
                @constraint(m, dm[i, w, y, t] <= d.R[i] * Gav(i, y))
            end
        end
        @constraint(m, q[w, y, t] <= d.P[k] * gridshare(d, k, y, t))                       # C12
    end

    Δ = Dict(gr[1] => gr[3] for gr in YG)
    opv(w, y) = sum(d.wt[t] * (
        sum(d.r[j] * x[j, w, y, t] - d.rho[j] * o[j, w, y, t] - d.phi[j] * u[j, w, y, t] for j in J) -
        sum((cG(d, i) * g[i, w, y, t] for i in It); init = 0.0) - d.lambda[t] * q[w, y, t] -
        sum((d.cS[i] * sg[i, w, y, t] for i in Iu); init = 0.0) -
        sum((d.cR[i] * (dp[i, w, y, t] + dm[i, w, y, t]) for i in Ir if d.cR[i] > 0); init = 0.0)) for t in T)
    first_stage = d.U[k] + d.F[k] * sum(values(d.delta)) + sum((Gamma(d, i, s) * G[(i, s)] for (i, s) in IS); init = 0.0)
    @objective(m, Max, sum(pw[w] * Δ[y] * opv(w, y) for w in W, y in Yr) - first_stage)

    m.ext[:k], m.ext[:W], m.ext[:pw], m.ext[:YG], m.ext[:IS], m.ext[:It], m.ext[:Iu], m.ext[:Ir], m.ext[:theta] = k, W, pw, YG, IS, It, Iu, Ir, θ
    return m
end

const SOLVE_LOG = NamedTuple[]
function solve!(m)
    optimize!(m)
    termination_status(m) in (OPTIMAL, LOCALLY_SOLVED) || error("Solve failed: $(termination_status(m))")
    push!(SOLVE_LOG, (offer = m.ext[:k], vars = num_variables(m), cons = num_constraints(m; count_variable_in_set_constraints = false),
        solve_s = solve_time(m)))
    return m
end

plant(m) = Dict{Tuple{String,Int},Float64}(is => value(m[:G][is]) for is in m.ext[:IS])
plant_by_tech(d, m) = (Gv = plant(m); Dict(i => sum((v for ((ii, _), v) in Gv if ii == i); init = 0.0) for i in d.I))

"""NPV components (USD) per scenario. plant_capital is Σ Γ G (capital at construction start + fixed O&M)."""
function npv_breakdown(d::CaseData, m)
    x, u, o, g, q, sg = m[:x], m[:u], m[:o], m[:g], m[:q], m[:sg]
    k = m.ext[:k]
    Gv = plant(m)
    capex = sum((Gamma(d, i, s) * v for ((i, s), v) in Gv); init = 0.0)
    fixed = d.F[k] * sum(values(d.delta))
    rows = NamedTuple[]
    for w in m.ext[:W]
        rev = pen_o = pen_u = fuel = grid = starts_ = 0.0
        for (y, _, Δ) in m.ext[:YG], t in d.T
            wt = Δ * d.wt[t]
            rev += wt * sum(d.r[j] * value(x[j, w, y, t]) for j in d.J)
            pen_o += wt * sum(d.rho[j] * value(o[j, w, y, t]) for j in d.J)
            pen_u += wt * sum(d.phi[j] * value(u[j, w, y, t]) for j in d.J)
            fuel += wt * sum((cG(d, i) * value(g[i, w, y, t]) for i in m.ext[:It]); init = 0.0)
            grid += wt * d.lambda[t] * value(q[w, y, t])
            starts_ += wt * sum((d.cS[i] * value(sg[i, w, y, t]) for i in m.ext[:Iu]); init = 0.0)
        end
        push!(rows, (scenario = w, p = m.ext[:pw][w], revenue = rev, overdue_penalty = pen_o, drop_penalty = pen_u,
            fuel = fuel, startup = starts_, grid_energy = grid, plant_capital = capex, fixed_charges = fixed, upfront = d.U[k],
            profit = rev - pen_o - pen_u - fuel - starts_ - grid - capex - fixed - d.U[k]))
    end
    return DataFrame(rows)
end

"""Work and generation per year (averaged over the 15 years, expected over scenarios)."""
function work_summary(d::CaseData, m)
    x, u, o, B, g = m[:x], m[:u], m[:o], m[:B], m[:g]
    θ = m.ext[:theta]
    served = dropped = deferred = arrived = 0.0
    gen = Dict(i => 0.0 for i in d.I)
    first_rev = 0
    for w in m.ext[:W], (y, ys, _) in m.ext[:YG]
        pw, ny = m.ext[:pw][w], length(ys)
        yserved = 0.0
        for j in d.J
            for t in d.T
                wt = pw * ny * d.wt[t]
                xv = value(x[j, w, y, t])
                served += wt * xv; yserved += xv
                dropped += wt * value(u[j, w, y, t])
                arrived += wt * θ(w, y) * d.A[j, w, t]
                deferred += wt * max(0.0, xv - θ(w, y) * d.A[j, w, t])  # served work that arrived in an earlier hour
            end
        end
        for i in m.ext[:It], t in d.T
            gen[i] += pw * ny * d.wt[t] * value(g[i, w, y, t])
        end
        if yserved > 1e-6
            first_rev = first_rev == 0 ? minimum(ys) : min(first_rev, minimum(ys))
        end
    end
    n = length(d.Y)
    return (served_mGPUh_yr = served / n / 1e6, deferred_mGPUh_yr = deferred / n / 1e6, dropped_mGPUh_yr = dropped / n / 1e6,
        arrived_mGPUh_yr = arrived / n / 1e6, first_revenue_year = first_rev,
        (Symbol("gen_", i, "_GWh_yr") => gen[i] / n / 1e3 for i in d.I)...)
end
