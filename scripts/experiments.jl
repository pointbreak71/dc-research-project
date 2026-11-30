"""Experiment definitions (instructions §4). Loaded by scripts/run_experiments.jl on every worker.
Each task is a function returning a NamedTuple of DataFrames; the driver writes them to outputs/.
"""

include(joinpath(@__DIR__, "..", "src", "model.jl"))
using DataFrames, Printf

const OWNED = ["E", "F", "A", "C"]

# --------------------------------------------------------------------------- configurations
"Branch, id, label and Options builder for every configuration in the main table."
const CONFIGS = [
    ("A", "A0", "Baseline: firm only, wait 4 years, no plant", d -> opts(d; firm = true)),
    ("A", "A1", "+ flexible connection", d -> opts(d; firm = true, flexible = true)),
    ("A", "A2", "+ flexible + backup generation", d -> opts(d; firm = true, flexible = true, backup = :all)),
    ("A", "A3", "+ split connection (firm + conditional firm)", d -> opts(d; firm = true, flexible = true, split = true, backup = :all)),
    ("B", "B1", "Firm + bridge (model picks technology)", d -> opts(d; firm = true, bridge = :all)),
    ("B", "B1o", "Firm + bridge, owned plant only", d -> opts(d; firm = true, bridge = OWNED)),
    ("B", "B2", "Flexible + bridge + backup, no firm", d -> opts(d; flexible = true, bridge = :all, backup = :all)),
    ("B", "B3", "Firm + bridge, rented plant only", d -> opts(d; firm = true, bridge = ["R"])),
    ("B", "B4", "Fully islanded behind the meter (K0)", d -> opts(d; island = true, btm = :all)),
    ("All", "C-All", "All options available", d -> opts(d; firm = true, flexible = true, split = true, island = true,
        bridge = :all, backup = :all, btm = :all)),
]
const VSS_CONFIGS = Set(["A0", "B1", "C-All"])
config_opts(id, d) = only(c[4] for c in CONFIGS if c[2] == id)(d)

"One-row summary of a solved configuration."
function summarise(d, m, vals; extra = (;))
    br = npv_breakdown(d, m)
    Gv = plant(m)
    role = generation_by_role(d, m)
    o = m.ext[:offer]
    ttp = time_to_power(d, m)
    row = (;
        extra...,
        offer = label(o),
        npv = objective_value(m),
        (Symbol("npv_", w) => br.profit[k] for (k, w) in enumerate(br.scenario))...,
        (Symbol("G_", i, "_keep") => Gv[i, :keep] for i in d.I)...,
        (Symbol("G_", i, "_ret") => Gv[i, :ret] for i in d.I)...,
        G_total = sum(values(Gv)),
        gen_bridge_GWh = sum(role[i, :bridge] for i in d.I),
        gen_backup_GWh = sum(role[i, :backup] for i in d.I),
        gen_btm_GWh = sum(role[i, :btm] for i in d.I),
        time_to_power_yr = ttp,
        first_revenue_year = isfinite(ttp) ? floor(Int, ttp) + 1 : 0,
        (Symbol("best_", k) => get(vals, k, NaN) for k in ("K0", "K1", "K2", "K3"))...,
    )
    return row, br
end

function vss_evpi(d, op, rp)
    θbar = sum(d.p[w] * d.theta[w, 1] for w in d.W)
    ev, _ = solve_config(d, op; scenarios = ["S1"], theta_override = Dict("S1" => θbar))
    o, Gev = ev.ext[:offer], plant(ev)
    eev = objective_value(solve!(build_model(d, op, o; fix_G = Gev)))
    ws = Dict(w => solve_config(d, op; scenarios = [w])[1] for w in d.W)
    Ews = sum(d.p[w] * objective_value(ws[w]) for w in d.W)
    rpv = objective_value(rp)
    return (rp = rpv, ev_offer = label(o), ev_G_total = sum(values(Gev)), eev = eev, vss = rpv - eev,
        ws_S1 = objective_value(ws["S1"]), ws_S2 = objective_value(ws["S2"]), ws_S3 = objective_value(ws["S3"]),
        ws_offers = join([label(ws[w].ext[:offer]) for w in d.W], "/"), e_ws = Ews, evpi = Ews - rpv)
end

function task_config(id)
    d = load_case()
    br_, label_ = only((c[1], c[3]) for c in CONFIGS if c[2] == id)
    op = config_opts(id, d)
    m, vals = solve_config(d, op)
    row, br = summarise(d, m, vals; extra = (branch = br_, config = id, label = label_))
    br.config .= id
    out = (config = DataFrame([row]), breakdown = br, operations = (ops = operations_summary(d, m); ops.config .= id; ops))
    if id in VSS_CONFIGS
        out = merge(out, (vss = DataFrame([merge((config = id,), vss_evpi(d, op, m))]),))
    end
    return out
end

# --------------------------------------------------------------------------- frontier / acceleration
const FRONTIER = [
    ("Firm, no plant", ["K1"], d -> opts(d; firm = true)),
    ("Firm + bridge", ["K1"], d -> opts(d; firm = true, bridge = :all)),
    ("Firm + rented bridge", ["K1"], d -> opts(d; firm = true, bridge = ["R"])),
    ("Firm + owned bridge", ["K1"], d -> opts(d; firm = true, bridge = OWNED)),
    ("Split, no plant", ["K3"], d -> opts(d; split = true)),
    ("Split, all plant roles", ["K3"], d -> opts(d; split = true, bridge = :all, backup = :all, btm = :all)),
]

"Firm connection arrives in year T (K3's conditional share turns firm at the same time)."
function task_frontier(T)
    rows = NamedTuple[]
    for (name, _, f) in FRONTIER
        d = load_case()
        d.ycon["K1"] = T
        d.conv["K3"] = T
        m, vals = solve_config(d, f(d))
        row, _ = summarise(d, m, vals; extra = (strategy = name, T_firm = T))
        push!(rows, row)
    end
    return (frontier = DataFrame(rows),)
end

# --------------------------------------------------------------------------- sensitivities (around C-All)
set_margin!(d, f) = (for j in d.J; d.r[j] *= f; d.rho[j] *= f; d.phi[j] *= f; end; d)
function set_curtailment!(d, k, H)
    order = sort(d.T; by = t -> d.lambda[t], rev = true)
    for t in d.T; d.mask[k, t] = 0.0; end
    cum = 0.0
    for t in order
        cum + d.wt[t] / 2 > H + 1e-9 && break
        d.mask[k, t] = 1.0
        cum += d.wt[t]
    end
    return cum
end

"(group, label, value, offers affected (nothing = all), modifier)"
const SENS = [
    ("Compute margin", "x0.5", 0.5, nothing, d -> set_margin!(d, 0.5)),
    ("Compute margin", "x2", 2.0, nothing, d -> set_margin!(d, 2.0)),
    ("Compute margin", "x4.4 (previous version)", 4.39, nothing, d -> set_margin!(d, 5.0 / d.r["U"])),
    ("Flexible curtailment (h/yr)", "100", 100.0, ["K2"], d -> set_curtailment!(d, "K2", 100.0)),
    ("Flexible curtailment (h/yr)", "250", 250.0, ["K2"], d -> set_curtailment!(d, "K2", 250.0)),
    ("Flexible curtailment (h/yr)", "500", 500.0, ["K2"], d -> set_curtailment!(d, "K2", 500.0)),
    ("Flexible curtailment (h/yr)", "1000", 1000.0, ["K2"], d -> set_curtailment!(d, "K2", 1000.0)),
    ("Low-demand scenario", "S3 θ = 0.3", 0.3, nothing, d -> (for y in d.Y; d.theta["S3", y] = 0.3; end)),
    ("Low-demand scenario", "p(S3) = 0.4", 0.4, nothing, d -> (d.p["S1"] = 0.3; d.p["S3"] = 0.4)),
    ("Gas price (USD/MMBtu)", "2.00", 2.0, nothing, d -> (d.gas = 2.0)),
    ("Gas price (USD/MMBtu)", "6.00", 6.0, nothing, d -> (d.gas = 6.0)),
    ("Plant lead times", "+1 year", 1.0, nothing, d -> (for i in d.I; d.lead[i] += 1.0; end)),
    ("Plant lead times", "+2 years", 2.0, nothing, d -> (for i in d.I; d.lead[i] += 2.0; end)),
    ("Rental lease", "\$50/kW-month", 600.0, nothing, d -> (d.lease["R"] = 600e3)),
    ("Resale of owned bridge plant", "0% (sunk)", 0.0, nothing, d -> (for i in OWNED; d.resale[i] = 0.0; end)),
    ("Margin decline (weakest assumption)", "10%/yr", 0.10, nothing, d -> (for y in d.Y; d.mu[y] = 0.9^(y - 1); end)),
    ("Margin decline (weakest assumption)", "25%/yr", 0.25, nothing, d -> (for y in d.Y; d.mu[y] = 0.75^(y - 1); end)),
]

function task_sens(n)
    grp, lab, val, affected, f = SENS[n]
    d = load_case()
    f(d)
    op = config_opts("C-All", d)
    m, vals = solve_config(d, op; only = affected)
    row, _ = summarise(d, m, vals; extra = (group = grp, case = lab, value = val, affected = affected === nothing ? "all" : join(affected, ",")))
    return (sensitivity = DataFrame([row]),)
end

# --------------------------------------------------------------------------- checks
function task_checks()
    rows = NamedTuple[]
    chk(name, pass, detail) = push!(rows, (check = name, pass = pass, detail = detail))
    include(joinpath(@__DIR__, "..", "test", "legacy_check.jl"))
    chk("legacy reproduction (3 cases)", Base.invokelatest(getfield(Main, :legacy_check)), "previous version's data and options; see test/legacy_check.jl")

    d = load_case()
    # year aggregation is exact
    op = opts(d; firm = true, bridge = :all, backup = :all)
    fixG = Dict(("R", :ret) => 50.0, ("E", :keep) => 30.0, ("F", :keep) => 10.0)
    a = objective_value(solve!(build_model(d, op, Offer(d, "K1"); fix_G = fixG)))
    b = objective_value(solve!(build_model(d, op, Offer(d, "K1"); fix_G = fixG, aggregate_years = false)))
    chk("year aggregation exact", abs(a - b) <= 1e-6 * abs(b), @sprintf("%.6e vs %.6e", a, b))

    # K2 without plant: no compute in curtailed hours, urgent work dropped only then, deferrable all shifted
    m = solve!(build_model(d, opts(d; flexible = true), Offer(d, "K2"); scenarios = ["S1"]))
    curt = [t for t in d.T if d.mask["K2", t] > 0]
    YG = m.ext[:YG]
    xc = sum(value(m[:x][j, "S1", y, t]) for j in d.J, (y, _, _) in YG, t in curt)
    dU = sum(value(m[:u]["U", "S1", y, t]) for (y, _, _) in YG, t in d.T)
    dUc = sum(value(m[:u]["U", "S1", y, t]) for (y, _, _) in YG, t in curt)
    dD = sum(value(m[:u]["D", "S1", y, t]) for (y, _, _) in YG, t in d.T)
    chk("K2 no plant: curtailment behaviour", xc < 1e-3 && abs(dU - dUc) < 1e-3 && dD < 1e-3,
        @sprintf("compute in curtailed h %.2e; urgent dropped outside curtailment %.2e; deferrable dropped %.2e", xc, dU - dUc, dD))

    # K1 without plant: nothing served before connection
    m = solve!(build_model(d, opts(d; firm = true), Offer(d, "K1"); scenarios = ["S1"]))
    pre = sum(value(m[:x][j, "S1", y, t]) for j in d.J, (y, _, _) in m.ext[:YG] if y < d.ycon["K1"] for t in d.T)
    chk("K1 no plant: no compute before connection", pre < 1e-3, @sprintf("%.2e GPU-h", pre))

    # bridge-only plant never runs after connection; signs of NPV components
    m, _ = solve_config(d, opts(d; firm = true, bridge = :all))
    role = generation_by_role(d, m)
    post = sum(role[i, r] for i in d.I for r in (:backup, :btm))
    chk("bridge plant idle after connection", post < 1e-6, @sprintf("%.2e GWh", post))
    br = npv_breakdown(d, m)
    neg = minimum(Matrix(br[:, [:revenue, :overdue_penalty, :drop_penalty, :fuel, :grid_energy, :plant_capital, :fixed_charges, :upfront]]))
    chk("NPV components non-negative", neg >= -1e-3, @sprintf("min component %.3e", neg))

    # islanded campus: N+1 holds and no work dropped in S1
    m, _ = solve_config(d, opts(d; island = true, btm = :all))
    Gv = plant(m)
    firmcap = sum(d.alpha_hot[i] * Gv[i, p] for i in d.I for p in PLANS)
    largest = maximum(d.unit[i] for i in d.I if Gv[i, :keep] + Gv[i, :ret] > 1e-3)
    peak = d.PUE * d.e * d.C
    chk("islanded N+1 reserve", firmcap - largest >= peak - 1e-3, @sprintf("hot-hour capacity %.1f MW - largest unit %.1f >= peak %.1f", firmcap, largest, peak))
    # enumeration = MILP optimum: best offer value equals max over offers
    return (checks = DataFrame(rows),)
end
