"""Two-stage stochastic model: what is speed to power worth to a data-centre developer?

Extends the "15.S09 project final" model (../15s09-project, commit 4ef672c + final run) so that
every experiment is the SAME model with options switched on or off (see `Options`).

Stage 1 (before demand is known)
  * one grid offer k:  K0 no grid (islanded), K1 firm (connects in year ycon_K1),
    K2 flexible (connects early, the whole load is curtailable in H hours a year),
    K3 split (a firm share φ plus a curtailable share, which turns firm at year conv_K3).
    With `accelerate`, K1 may also be bought for an earlier year at an upgrade payment.
  * onsite capacity G[i,p] (MW) for each technology i and holding plan p:
      :keep — held for the whole horizon;
      :ret  — retired at grid connection (bridge only): owned plant is sold for a share of its
              book value, rented plant goes back to the lessor.
Stage 2 (per scenario ω, year y, hour t): work served / dropped / overdue per class, plant
  dispatch g[i,p], grid imports q, idle GPUs powered down s.

Plant roles are modelled by WHEN a plant may run (instructions §2.3):
  g[i,p,ω,y,t] ≤ α_i,t · avail_i,y · window_i,p,k(y,t) · G[i,p]
  window (keep) = min(1, a_bridge·1(y < ycon) + a_backup·1(t curtailed) + a_btm)
  window (ret)  = 1(y < ycon)                           (needs a_bridge)
avail_i,y ∈ [0,1] is the share of year y in which technology i has been delivered: the plant is
ordered at the commitment date, the campus is ready `B` years later (start of year 1), and the
plant arrives after its lead time ℓ_i, i.e. avail = clamp(y − max(0, ℓ_i − B), 0, 1).

Solution method: the offer binary is the only choice that changes the operating problem's data,
so each allowed offer is solved as its own model (an LP, or a small MILP when a technology has
a minimum unit size or the islanded reserve constraint is active) and the best is kept. This is
exactly the optimum of the MILP with z_k binary (Σ z_k = 1): z enters only through which offer's
data (connection year, import limit, curtailment, charges) apply, and exactly one is chosen.

Exact reformulations kept from the previous version: cumulative served work S, and years with
identical operating problems solved once and weighted by their summed discount factors.
"""

using CSV, DataFrames, Gurobi, JuMP

const ROOT = dirname(@__DIR__)
const GRB_ENV = Ref{Gurobi.Env}()
grb_env() = (isassigned(GRB_ENV) || (GRB_ENV[] = Gurobi.Env()); GRB_ENV[])
const NEVER = 99                      # "year" of an event that never happens in the horizon
const PLANS = (:keep, :ret)

# ============================================================================ data
Base.@kwdef mutable struct CaseData
    K::Vector{String}
    J::Vector{String}
    JU::Vector{String}
    W::Vector{String}
    Y::Vector{Int}
    T::Vector{Int}
    I::Vector{String}
    block::Dict{Int,Int}
    first_of_block::Dict{Int,Bool}
    last_of_block::Dict{Int,Bool}
    hour_in_block::Dict{Int,Int}
    wt::Dict{Int,Float64}
    hot::Dict{Int,Bool}
    lambda::Dict{Int,Float64}
    mask::Dict{Tuple{String,Int},Float64}           # 1 in the offer's curtailment hours
    A::Dict{Tuple{String,String,Int},Float64}
    cumA::Dict{Tuple{String,String,Int},Float64}
    p::Dict{String,Float64}
    theta::Dict{Tuple{String,Int},Float64}
    mu::Dict{Int,Float64}                           # revenue multiplier by year (1 = constant)
    wacc::Float64
    delta::Dict{Int,Float64}
    D::Dict{String,Int}
    r::Dict{String,Float64}
    rho::Dict{String,Float64}
    phi::Dict{String,Float64}
    C::Float64
    e::Float64
    e0::Float64
    PUE::Float64
    Gmax::Float64
    B::Float64                                      # campus build time (years)
    gas::Float64                                    # USD/MMBtu
    # technologies
    own::Dict{String,Bool}
    capex::Dict{String,Float64}                     # USD/MW
    fom::Dict{String,Float64}                       # USD/MW-yr
    lease::Dict{String,Float64}                     # USD/MW-yr (rented plant)
    life::Dict{String,Int}
    resale::Dict{String,Float64}                    # share of book value recovered if sold at connection
    hr::Dict{String,Float64}                        # MMBtu/MWh
    vom::Dict{String,Float64}                       # USD/MWh
    alpha::Dict{Tuple{String,Int},Float64}
    alpha_hot::Dict{String,Float64}
    R::Dict{String,Float64}
    lead::Dict{String,Float64}                      # years from commitment to delivery
    unit::Dict{String,Float64}                      # MW per unit (N+1 reserve)
    Gmin::Dict{String,Float64}                      # minimum build if built at all (MW)
    # offers
    ycon::Dict{String,Int}
    P::Dict{String,Float64}
    F::Dict{String,Float64}
    U::Dict{String,Float64}
    share::Dict{String,Float64}                     # firm share φ_k (K1 = 1, K2 = 0)
    conv::Dict{String,Int}                          # year from which the whole offer is firm
    accel_cost::Float64                             # USD per year of K1 acceleration (NaN = unknown)
    reserve_units::Int                              # islanded campus: N + reserve_units
    legacy::Bool                                    # cost conventions of the previous version
end

cG(d::CaseData, i) = d.hr[i] * d.gas + d.vom[i]
crf(r, n) = r / (1 - (1 + r)^-n)
disc(d::CaseData, y) = 1 / (1 + d.wacc)^y
avail(d::CaseData, i, y) = clamp(y - max(0.0, d.lead[i] - d.B), 0.0, 1.0)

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

"""Rescale arrivals of each class (e.g. to change the urgent share at fixed total volume)."""
function scale_arrivals!(d::CaseData, factor::Dict{String,Float64})
    for (j, w, t) in keys(d.A)
        d.A[j, w, t] *= factor[j]
    end
    return recompute_cumA!(d)
end

set_wacc!(d::CaseData, r) = (d.wacc = r; d.delta = Dict(y => 1 / (1 + r)^y for y in d.Y); d)

col(df, c, default) = hasproperty(df, c) ? df[!, c] : fill(default, nrow(df))

function load_case(datadir = joinpath(ROOT, "data"))
    rd(f) = CSV.read(joinpath(datadir, f), DataFrame)
    par = Dict(String(r.name) => Float64(r.value) for r in eachrow(rd("parameters.csv")))
    cls, scen, th, off = rd("classes.csv"), rd("scenarios.csv"), rd("theta_by_year.csv"), rd("offers.csv")
    hrs, cur, arr, tech = rd("hours.csv"), rd("curtailment.csv"), rd("arrivals.csv"), rd("technologies.csv")
    legacy = !hasproperty(tech, :lead_time_yr)          # previous-version data files

    T = Int.(hrs.t)
    hib = Dict(Int(r.t) => Int(r.hour_in_block) for r in eachrow(hrs))
    nb = Int(par["hours_per_block"])
    Y = collect(1:Int(par["n_years"]))
    K = String.(off.k)
    I = String.(tech.i)
    hot = Dict(Int(r.t) => Bool(r.hot) for r in eachrow(hrs))
    wacc = par["WACC"]
    B = get(par, "campus_build_yr", 0.0)
    gas = get(par, "gas_price", 3.75)
    vom = Dict(String(r.i) => Float64(r.vom) for r in eachrow(tech))
    hr = Dict(String(r.i) => Float64(r.heat_rate_MMBtu_per_MWh) for r in eachrow(tech))
    if legacy   # previous version: IG (USD/MW-yr, incl. FOM) paid in years 1..15; plant ready in year yG
        own = Dict(i => true for i in I)
        capex = Dict(String(r.i) => Float64(r.IG) for r in eachrow(tech))   # stored as annual payment
        fom = Dict(i => 0.0 for i in I)
        lead = Dict(String(r.i) => B + Float64(r.yG) - 1 for r in eachrow(tech))
        life = Dict(i => 20 for i in I)
        gas = 1.0
        hr = Dict(String(r.i) => Float64(r.cG) for r in eachrow(tech))       # cG = hr·gas + 0
        vom = Dict(i => 0.0 for i in I)
    else
        own = Dict(String(r.i) => String(r.ownership) == "own" for r in eachrow(tech))
        capex = Dict(String(r.i) => 1000 * Float64(r.capex_per_kW) for r in eachrow(tech))
        fom = Dict(String(r.i) => 1000 * Float64(r.fom_per_kW_yr) for r in eachrow(tech))
        lead = Dict(String(r.i) => Float64(r.lead_time_yr) for r in eachrow(tech))
        life = Dict(String(r.i) => Int(r.life_yr) for r in eachrow(tech))
    end

    d = CaseData(
        K = K, J = String.(cls.j), JU = String.(cls.j[cls.urgent]), W = String.(scen.w), Y = Y, T = T, I = I,
        block = Dict(Int(r.t) => Int(r.block) for r in eachrow(hrs)),
        first_of_block = Dict(t => hib[t] == 1 for t in T),
        last_of_block = Dict(t => hib[t] == nb for t in T),
        hour_in_block = hib,
        wt = Dict(Int(r.t) => Float64(r.w) for r in eachrow(hrs)),
        hot = hot,
        lambda = Dict(Int(r.t) => Float64(r.lambda) for r in eachrow(hrs)),
        mask = Dict((String(r.k), Int(r.t)) => Float64(r.E) for r in eachrow(cur)),
        A = Dict((String(r.j), String(r.w), Int(r.t)) => Float64(r.A) for r in eachrow(arr)),
        cumA = Dict{Tuple{String,String,Int},Float64}(),
        p = Dict(String(r.w) => Float64(r.p) for r in eachrow(scen)),
        theta = Dict((String(r.w), Int(r.y)) => Float64(r.theta) for r in eachrow(th)),
        mu = Dict(y => 1.0 for y in Y),
        wacc = wacc,
        delta = Dict(y => 1 / (1 + wacc)^y for y in Y),
        D = Dict(String(r.j) => Int(r.deadline_h) for r in eachrow(cls)),
        r = Dict(String(r.j) => Float64(r.r) for r in eachrow(cls)),
        rho = Dict(String(r.j) => Float64(r.rho) for r in eachrow(cls)),
        phi = Dict(String(r.j) => Float64(r.phi) for r in eachrow(cls)),
        C = par["C"], e = par["e"], e0 = par["e0"], PUE = par["PUE"], Gmax = par["Gmax"], B = B, gas = gas,
        own = own, capex = capex, fom = fom,
        lease = Dict(zip(I, Float64.(1000 .* col(tech, :lease_per_kW_yr, 0.0)))),
        life = life,
        resale = Dict(zip(I, Float64.(col(tech, :resale_frac, 0.0)))),
        hr = hr, vom = vom,
        alpha = Dict((String(r.i), t) => (hot[t] ? Float64(r.alpha_hot) : Float64(r.alpha_normal)) for r in eachrow(tech) for t in T),
        alpha_hot = Dict(String(r.i) => Float64(r.alpha_hot) for r in eachrow(tech)),
        R = Dict(String(r.i) => Float64(r.ramp) for r in eachrow(tech)),
        lead = lead,
        unit = Dict(zip(I, Float64.(col(tech, :unit_MW, 0.0)))),
        Gmin = Dict(zip(I, Float64.(col(tech, :min_build_MW, 0.0)))),
        ycon = Dict(String(r.k) => Int(r.ycon) for r in eachrow(off)),
        P = Dict(String(r.k) => Float64(r.P) for r in eachrow(off)),
        F = Dict(String(r.k) => Float64(r.F) for r in eachrow(off)),
        U = Dict(String(r.k) => Float64(r.U) for r in eachrow(off)),
        share = Dict(zip(K, Float64.(hasproperty(off, :firm_share) ? off.firm_share : [Float64(h) > 0 ? 0.0 : 1.0 for h in off.H]))),
        conv = Dict(zip(K, Int.(col(off, :convert_year, NEVER)))),
        accel_cost = get(par, "accel_cost_per_year", NaN),
        reserve_units = Int(get(par, "reserve_units", 1)),
        legacy = legacy,
    )
    return recompute_cumA!(d)
end

# ============================================================================ options
"""Availability flags (instructions §2.1). Offers: firm K1, flexible K2, split K3, island K0;
`accelerate` lets K1 be bought for an earlier year. Per technology: bridge / backup / btm roles."""
Base.@kwdef mutable struct Options
    firm::Bool = true
    flexible::Bool = false
    split::Bool = false
    island::Bool = false
    accelerate::Bool = false
    bridge::Dict{String,Bool} = Dict{String,Bool}()
    backup::Dict{String,Bool} = Dict{String,Bool}()
    btm::Dict{String,Bool} = Dict{String,Bool}()
end

"""Convenience constructor: `opts(d; firm=true, flexible=true, bridge=["A","R"], backup=:all)`.
Technology lists accept a vector of ids, `:all` or `:none`."""
function opts(d::CaseData; firm = false, flexible = false, split = false, island = false, accelerate = false,
    bridge = :none, backup = :none, btm = :none)
    pick(v) = v === :all ? Set(d.I) : v === :none ? Set{String}() : Set(String.(v))
    b, k, m = pick(bridge), pick(backup), pick(btm)
    return Options(; firm, flexible, split, island, accelerate,
        bridge = Dict(i => i in b for i in d.I), backup = Dict(i => i in k for i in d.I), btm = Dict(i => i in m for i in d.I))
end

"""One concrete offer to solve: base offer k, connection year and any extra upfront payment."""
struct Offer
    k::String
    ycon::Int
    extra_U::Float64
end
Offer(d::CaseData, k::String) = Offer(k, d.ycon[k], 0.0)
label(o::Offer) = o.extra_U > 0 ? "$(o.k)@y$(o.ycon)" : o.k

"""The offers an Options value allows."""
function offers(d::CaseData, o::Options)
    out = Offer[]
    o.island && "K0" in d.K && push!(out, Offer(d, "K0"))
    if o.firm
        push!(out, Offer(d, "K1"))
        if o.accelerate && !isnan(d.accel_cost)
            for y in 1:d.ycon["K1"]-1
                push!(out, Offer("K1", y, d.accel_cost * (d.ycon["K1"] - y)))
            end
        end
    end
    o.flexible && push!(out, Offer(d, "K2"))
    o.split && "K3" in d.K && push!(out, Offer(d, "K3"))
    return out
end

# ============================================================================ offer data in (y, t)
connected(o::Offer, y) = y >= o.ycon
"Share of the import limit lost to curtailment in (y, t)."
curt(d::CaseData, o::Offer, y, t) = connected(o, y) && y < d.conv[o.k] ? (1 - d.share[o.k]) * get(d.mask, (o.k, t), 0.0) : 0.0
"Share of the import limit available in (y, t)."
gridshare(d::CaseData, o::Offer, y, t) = d.P[o.k] <= 0 ? 0.0 : (connected(o, y) ? 1.0 : 0.0) - curt(d, o, y, t)

"Dispatch window of plant (i, plan) under offer o, in [0, 1]."
function window(d::CaseData, op::Options, o::Offer, i, plan, y, t)
    pre = connected(o, y) ? 0.0 : 1.0
    plan == :ret && return op.bridge[i] ? pre : 0.0
    return min(1.0, (op.bridge[i] ? pre : 0.0) + (op.backup[i] && curt(d, o, y, t) > 0 ? 1.0 : 0.0) + (op.btm[i] ? 1.0 : 0.0))
end

"Is plan p of technology i usable at all (some open hour once delivered)?"
function usable(d::CaseData, op::Options, o::Offer, i, plan)
    plan == :ret && (o.ycon >= NEVER || !op.bridge[i]) && return false
    if plan == :keep && o.ycon < NEVER && !op.backup[i] && !op.btm[i]
        return false            # bridge-only plant is held as :ret (sold / returned at connection)
    end
    return any(avail(d, i, y) > 0 && window(d, op, o, i, plan, y, t) > 0 for y in d.Y for t in d.T)
end

"""Present value of the cost of 1 MW of plan (i, p) under offer o (USD/MW).
Owned: capex annualised with the capital recovery factor over the economic life, charged in each
horizon year from delivery (the book value left after year 15 is the plant's residual value),
plus FOM while held. If retired at connection, the plant is sold for `resale` × book value,
i.e. the remaining annuities (to the end of its life) are charged at (1 − resale).
Rented: lease per MW-yr, paid only in the (shares of) years it is held and usable."""
function plant_cost(d::CaseData, op::Options, o::Offer, i, plan)
    if d.legacy           # previous version: IG·Σδ over years 1..15, plant always held
        return d.capex[i] * sum(values(d.delta))
    end
    held = [y for y in d.Y if avail(d, i, y) > 0 && (plan == :keep || y < o.ycon)]
    isempty(held) && return 0.0
    if d.own[i]
        ann = d.capex[i] * crf(d.wacc, d.life[i])
        c = sum(disc(d, y) * (ann + d.fom[i] * avail(d, i, y)) for y in held)
        if plan == :ret
            y0 = first(held)
            c += (1 - d.resale[i]) * ann * sum(disc(d, y) for y in o.ycon:(y0+d.life[i]-1); init = 0.0)
        end
        return c
    else
        used = [y for y in held if any(window(d, op, o, i, plan, y, t) > 0 for t in d.T)]
        return sum(disc(d, y) * d.lease[i] * avail(d, i, y) for y in used; init = 0.0)
    end
end

fixed_charge_pv(d::CaseData, o::Offer) =
    d.F[o.k] * sum(d.delta[y] for y in d.Y if d.legacy || connected(o, y); init = 0.0)

# ============================================================================ year groups
"""Group years with identical operating problems: (rep year, years, Σδ)."""
function year_groups(d::CaseData, o::Offer; aggregate = true, theta = (w, y) -> d.theta[w, y], W = d.W)
    aggregate || return [(y, [y], d.delta[y]) for y in d.Y]
    sig(y) = (connected(o, y), y < d.conv[o.k], Tuple(avail(d, i, y) for i in d.I), Tuple(theta(w, y) for w in W), d.mu[y])
    groups = Dict{Any,Vector{Int}}()
    for y in d.Y
        push!(get!(groups, sig(y), Int[]), y)
    end
    return sort([(minimum(ys), ys, sum(d.delta[y] for y in ys)) for ys in values(groups)]; by = first)
end

# ============================================================================ model
"""
Build the extensive form for one offer `o` under options `op`. Keywords:
  fix_G           Dict((i, plan) => MW) to fix stage-1 capacity (EEV evaluation)
  scenarios       subset of Ω (probabilities renormalised)
  theta_override  Dict(w => θ) used in every year (EV problem)
  aggregate_years merge years with identical operating problems (exact)
"""
function build_model(d::CaseData, op::Options, o::Offer; fix_G = nothing, scenarios = nothing,
    aggregate_years = true, theta_override = nothing, silent = true)
    W = scenarios === nothing ? d.W : scenarios
    pw = Dict(w => d.p[w] / sum(d.p[v] for v in W) for w in W)
    θ(w, y) = theta_override === nothing ? d.theta[w, y] : theta_override[w]
    YG = year_groups(d, o; aggregate = aggregate_years, theta = θ, W = W)
    Yr = [g[1] for g in YG]
    T, J, I = d.T, d.J, d.I
    IP = [(i, p) for i in I for p in PLANS]
    island = o.k == "K0"

    m = Model(() -> Gurobi.Optimizer(grb_env()))
    silent && set_silent(m)
    set_optimizer_attribute(m, "MIPGap", 1e-6)
    nthreads = parse(Int, get(ENV, "GRB_THREADS", "0"))
    nthreads > 0 && set_optimizer_attribute(m, "Threads", nthreads)

    @variable(m, G[I, PLANS] >= 0)
    @variable(m, x[J, W, Yr, T] >= 0)
    @variable(m, u[J, W, Yr, T] >= 0)
    @variable(m, o_[J, W, Yr, T] >= 0)
    @variable(m, S[J, W, Yr, T] >= 0)
    ok = Dict((i, p) => usable(d, op, o, i, p) for (i, p) in IP)
    IPu = Tuple{String,Symbol}[ip for ip in IP if ok[ip]]          # plant plans that can run
    @variable(m, g[IPu, W, Yr, T] >= 0)
    @variable(m, q[W, Yr, T] >= 0)
    @variable(m, s[W, Yr, T] >= 0)

    # ---- stage 1: availability, size limits, minimum builds, islanded reserve
    for (i, p) in IP
        ok[i, p] || fix(G[i, p], 0.0; force = true)
        fix_G !== nothing && ok[i, p] && fix(G[i, p], get(fix_G, (i, p), 0.0); force = true)
    end
    @constraint(m, sum(G[i, p] for (i, p) in IP) <= d.Gmax)
    needb = Tuple{String,Symbol}[(i, p) for (i, p) in IP if ok[i, p] && fix_G === nothing && (d.Gmin[i] > 0 || island)]
    b = Dict(ip => @variable(m, binary = true, base_name = "b[$(ip)]") for ip in needb)
    for (i, p) in needb
        @constraint(m, G[i, p] <= d.Gmax * b[(i, p)])
        d.Gmin[i] > 0 && @constraint(m, G[i, p] >= d.Gmin[i] * b[(i, p)])
    end
    if island && d.reserve_units > 0 && fix_G === nothing
        # N + k: firm capacity (hot-hour rating) less the largest k units of any built type covers peak load
        peak = d.PUE * d.e * d.C
        for (i, p) in needb
            @constraint(m, sum(d.alpha_hot[ii] * G[ii, pp] for (ii, pp) in IP) - d.reserve_units * d.unit[i] * b[(i, p)] >= peak)
        end
    end

    # ---- stage 2
    for w in W, y in Yr, t in T
        for j in J
            prev = d.first_of_block[t] ? 0.0 : S[j, w, y, t-1]
            @constraint(m, S[j, w, y, t] == prev + x[j, w, y, t] + u[j, w, y, t])
            @constraint(m, S[j, w, y, t] <= θ(w, y) * d.cumA[j, w, t])                          # C1 arrivals
            if d.hour_in_block[t] - d.D[j] >= 1                                                 # C2 deadlines
                @constraint(m, S[j, w, y, t] + o_[j, w, y, t] >= θ(w, y) * d.cumA[j, w, t-d.D[j]])
            end
            j in d.JU && fix(o_[j, w, y, t], 0.0; force = true)                                # C3 urgent
            d.last_of_block[t] && @constraint(m, S[j, w, y, t] == θ(w, y) * d.cumA[j, w, t])   # C4 block end
        end
        busy = sum(x[j, w, y, t] for j in J)
        gs = gridshare(d, o, y, t)
        @constraint(m, busy + s[w, y, t] <= d.C)                                                # C5 GPUs
        @constraint(m, s[w, y, t] <= d.C * (1 - gs))                                            # power-down only without grid
        @constraint(m, d.PUE * (d.e * busy + d.e0 * (d.C - busy - s[w, y, t])) ==               # C6 power balance
            sum(g[ip, w, y, t] for ip in IPu; init = 0.0) + q[w, y, t])
        for ip in IPu
            i, p = ip
            cap = d.alpha[i, t] * avail(d, i, y) * window(d, op, o, i, p, y, t)
            if cap <= 0
                fix(g[ip, w, y, t], 0.0; force = true)
                continue
            end
            @constraint(m, g[ip, w, y, t] <= cap * G[i, p])                                     # C7 plant
            if d.R[i] < 1 && !d.first_of_block[t]                                               # C8 ramp
                @constraint(m, g[ip, w, y, t] - g[ip, w, y, t-1] <= d.R[i] * G[i, p])
                @constraint(m, g[ip, w, y, t-1] - g[ip, w, y, t] <= d.R[i] * G[i, p])
            end
        end
        @constraint(m, q[w, y, t] <= d.P[o.k] * gs)                                            # C9 grid
    end

    op_val(w, y) = sum(
        d.wt[t] * (
            d.mu[y] * sum(d.r[j] * x[j, w, y, t] - d.rho[j] * o_[j, w, y, t] - d.phi[j] * u[j, w, y, t] for j in J) -
            sum(cG(d, ip[1]) * g[ip, w, y, t] for ip in IPu; init = 0.0) - d.lambda[t] * q[w, y, t]
        ) for t in T)
    Δ = Dict(gr[1] => gr[3] for gr in YG)
    pc = Dict((i, p) => plant_cost(d, op, o, i, p) for (i, p) in IP)
    first_stage = d.U[o.k] + o.extra_U + fixed_charge_pv(d, o) + sum(pc[i, p] * G[i, p] for (i, p) in IP)
    @objective(m, Max, sum(pw[w] * Δ[y] * op_val(w, y) for w in W, y in Yr) - first_stage)

    m.ext[:W], m.ext[:pw], m.ext[:YG], m.ext[:offer], m.ext[:opts], m.ext[:pc] = W, pw, YG, o, op, pc
    m.ext[:theta] = θ
    m.ext[:IPu] = IPu
    return m
end

function solve!(m)
    optimize!(m)
    termination_status(m) == OPTIMAL || error("Solve failed: $(termination_status(m))")
    return m
end

plant(m) = Dict((string(i), p) => value(m[:G][i, p]) for i in axes(m[:G], 1) for p in PLANS)
plant_by_tech(d, m) = (Gv = plant(m); Dict(i => Gv[i, :keep] + Gv[i, :ret] for i in d.I))

"""Solve every offer `op` allows and return (best model, Dict(offer label => objective))."""
const SOLVE_LOG = NamedTuple[]

function solve_config(d::CaseData, op::Options; only = nothing, kw...)
    best, vals = nothing, Dict{String,Float64}()
    for o in offers(d, op)
        only !== nothing && !(o.k in only) && continue
        t0 = time()
        m = build_model(d, op, o; kw...)
        t1 = time()
        solve!(m)
        push!(SOLVE_LOG, (offer = label(o), vars = num_variables(m),
            cons = num_constraints(m; count_variable_in_set_constraints = false),
            binaries = count(is_binary, all_variables(m)), build_s = t1 - t0, solve_s = solve_time(m)))
        vals[label(o)] = objective_value(m)
        (best === nothing || objective_value(m) > objective_value(best) + 1e-6) && (best = m)
    end
    best === nothing && error("no offer available under these options")
    return best, vals
end

# ============================================================================ summaries
"""NPV components (USD) of a solved model, per scenario."""
function npv_breakdown(d::CaseData, m)
    x, u, o_, g, q = m[:x], m[:u], m[:o_], m[:g], m[:q]
    o = m.ext[:offer]
    Gv = plant(m)
    IP = [(i, p) for i in d.I for p in PLANS]
    capex = sum(m.ext[:pc][i, p] * Gv[i, p] for (i, p) in IP)
    fixed = fixed_charge_pv(d, o)
    upfront = d.U[o.k] + o.extra_U
    rows = NamedTuple[]
    for w in m.ext[:W]
        rev = pen_o = pen_u = fuel = grid = 0.0
        for (y, _, Δ) in m.ext[:YG], t in d.T
            wt = Δ * d.wt[t]
            rev += wt * d.mu[y] * sum(d.r[j] * value(x[j, w, y, t]) for j in d.J)
            pen_o += wt * d.mu[y] * sum(d.rho[j] * value(o_[j, w, y, t]) for j in d.J)
            pen_u += wt * d.mu[y] * sum(d.phi[j] * value(u[j, w, y, t]) for j in d.J)
            fuel += wt * sum(cG(d, ip[1]) * value(g[ip, w, y, t]) for ip in m.ext[:IPu]; init = 0.0)
            grid += wt * d.lambda[t] * value(q[w, y, t])
        end
        push!(rows, (
            scenario = w, p = m.ext[:pw][w], revenue = rev, overdue_penalty = pen_o, drop_penalty = pen_u,
            fuel = fuel, grid_energy = grid, plant_capital = capex, fixed_charges = fixed, upfront = upfront,
            profit = rev - pen_o - pen_u - fuel - grid - capex - fixed - upfront,
        ))
    end
    return DataFrame(rows)
end

"""Annual generation (GWh, expected over scenarios, undiscounted sum over the horizon) by role:
bridge = before connection, backup = curtailed hours after connection, btm = other hours."""
function generation_by_role(d::CaseData, m)
    o, g = m.ext[:offer], m[:g]
    out = Dict((i, r) => 0.0 for i in d.I for r in (:bridge, :backup, :btm))
    for w in m.ext[:W], (y, ys, _) in m.ext[:YG], t in d.T, (i, p) in m.ext[:IPu]
        v = m.ext[:pw][w] * length(ys) * d.wt[t] * value(g[(i, p), w, y, t]) / 1e3
        v < 1e-9 && continue
        role = !connected(o, y) ? :bridge : curt(d, o, y, t) > 0 ? :backup : :btm
        out[i, role] += v
    end
    return out
end

"""Years after the campus is ready until it can draw power from any source (0 = immediately)."""
function time_to_power(d::CaseData, m)
    o = m.ext[:offer]
    Gv = plant(m)
    ts = Float64[]
    d.P[o.k] > 0 && o.ycon < NEVER && push!(ts, o.ycon - 1)
    for i in d.I, p in PLANS
        Gv[i, p] > 1e-3 && push!(ts, max(0.0, d.lead[i] - d.B))
    end
    return isempty(ts) ? Inf : minimum(ts)
end

"""Physical outcomes per scenario and year group (annual quantities)."""
function operations_summary(d::CaseData, m)
    x, u, o_, g, q = m[:x], m[:u], m[:o_], m[:g], m[:q]
    θ = m.ext[:theta]
    rows = NamedTuple[]
    for w in m.ext[:W], (y, ys, _) in m.ext[:YG]
        ann(f) = sum(d.wt[t] * f(t) for t in d.T)
        arrived = Dict(j => ann(t -> θ(w, y) * d.A[j, w, t]) for j in d.J)
        push!(rows, (;
            scenario = w, years = "$(minimum(ys))–$(maximum(ys))",
            served_U_pct = 100 * ann(t -> value(x["U", w, y, t])) / arrived["U"],
            served_D_pct = 100 * ann(t -> value(x["D", w, y, t])) / arrived["D"],
            dropped_GPUh = ann(t -> sum(value(u[j, w, y, t]) for j in d.J)),
            overdue_GPUh_h = ann(t -> sum(value(o_[j, w, y, t]) for j in d.J)),
            grid_GWh = ann(t -> value(q[w, y, t])) / 1e3,
            (Symbol("gen_", i, "_GWh") => ann(t -> sum(value(g[ip, w, y, t]) for ip in m.ext[:IPu] if ip[1] == i; init = 0.0)) / 1e3 for i in d.I)...,
        ))
    end
    return DataFrame(rows)
end
