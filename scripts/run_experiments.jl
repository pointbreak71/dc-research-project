"""Run every experiment and write outputs/<experiment>/*.csv (one driver for all results).

Usage:  julia --project=. scripts/run_experiments.jl            (serial by default; NWORKERS=k for k processes)
Tasks run in parallel worker processes (Distributed); each Gurobi solve uses
GRB_THREADS = CPU threads ÷ NWORKERS. Serial wall time ≈ 40 min on an 8-core, 8 GB laptop.
"""

using Distributed, CSV, DataFrames, Printf, Dates

const ROOT = dirname(@__DIR__)
const NW = parse(Int, get(ENV, "NWORKERS", "1"))     # >1 needs ~2 GB RAM per worker
ENV["GRB_THREADS"] = NW == 1 ? "0" : string(max(1, Sys.CPU_THREADS ÷ NW))
NW > 1 && addprocs(NW; exeflags = "--project=$(ROOT)", env = ["GRB_THREADS" => ENV["GRB_THREADS"]])
@everywhere include(joinpath($ROOT, "scripts", "experiments.jl"))

const OUT = joinpath(ROOT, "outputs")
const T0 = time()
say(s...) = (println(@sprintf("[%5.0fs] ", time() - T0), s...); flush(stdout))

tasks = vcat(
    [(:checks, nothing)],
    [(:config, c[2]) for c in CONFIGS],
    [(:frontier, T) for T in 1:6],
    [(:sens, n) for n in eachindex(SENS)],
)
# longest first so the pool stays busy
prio(t) = t[1] == :sens && SENS[t[2]][1] |> startswith("Margin decline") ? 0 : t[1] == :config && t[2] == "C-All" ? 1 :
          t[1] == :frontier ? 2 : 3
sort!(tasks; by = prio)

const CACHE = joinpath(OUT, "cache")
mkpath(CACHE)
@everywhere using Serialization
cachefile(t) = joinpath(CACHE, replace(string(t[1], "_", t[2]), r"[^A-Za-z0-9_-]" => "") * ".jls")

@everywhere function run_task(t)
    kind, arg = t
    t0 = time()
    empty!(SOLVE_LOG)
    res = kind == :checks ? task_checks() : kind == :config ? task_config(arg) :
          kind == :frontier ? task_frontier(arg) : task_sens(arg)
    log = DataFrame(SOLVE_LOG)
    log.task .= string(kind, ":", arg)
    GC.gc()
    return (task = t, res = res, log = log, secs = time() - t0)
end

say("running ", length(tasks), " tasks on ", NW, " workers (", ENV["GRB_THREADS"], " Gurobi threads each)")
# each finished task is cached in outputs/cache/ so a crash or rerun does not repeat it
# (delete outputs/cache/ to recompute everything)
function run_cached(t)
    f = cachefile(t)
    isfile(f) && return deserialize(f)
    r = run_task(t)
    serialize(f, r)
    println(@sprintf("  done %-22s %6.0fs", string(t), r.secs)); flush(stdout)
    return r
end
results = pmap(run_cached, tasks)

# ---------------------------------------------------------------- collect and write
collect_tables(name) = reduce((a, b) -> vcat(a, b; cols = :union),
    [r.res[name] for r in results if haskey(r.res, name)]; init = DataFrame())
order_cfg = Dict(c[2] => k for (k, c) in enumerate(CONFIGS))
w(dir, file, df) = (mkpath(joinpath(OUT, dir)); CSV.write(joinpath(OUT, dir, file), df))

cfg = sort(collect_tables(:config), :config; by = c -> order_cfg[c])
w("configs", "config_table.csv", cfg)
w("configs", "npv_breakdown.csv", sort(collect_tables(:breakdown), :config; by = c -> order_cfg[c]))
w("configs", "operations.csv", collect_tables(:operations))
w("configs", "vss_evpi.csv", sort(collect_tables(:vss), :config; by = c -> order_cfg[c]))
fr = sort(collect_tables(:frontier), [:strategy, :T_firm])
w("frontier", "frontier.csv", fr)

# WTP for one year of acceleration: NPV(T) − NPV(T+1), per strategy
wtp = NamedTuple[]
for g in groupby(fr, :strategy), k in 1:nrow(g)-1
    push!(wtp, (strategy = g.strategy[k], from_year = g.T_firm[k+1], to_year = g.T_firm[k], wtp = g.npv[k] - g.npv[k+1],
        wtp_S3 = g.npv_S3[k] - g.npv_S3[k+1]))
end
w("frontier", "wtp_acceleration.csv", DataFrame(wtp))

# sensitivities: for cases that re-solve only some offers, the C-All answer is the best of the
# re-solved offers and the base case's other offers
sens = collect_tables(:sensitivity)
base = only(eachrow(cfg[cfg.config .== "C-All", :]))
sens.best_K0 = [r.affected == "all" ? r.best_K0 : base.best_K0 for r in eachrow(sens)]
sens.best_K1 = [r.affected == "all" ? r.best_K1 : base.best_K1 for r in eachrow(sens)]
sens.best_K3 = [r.affected == "all" ? r.best_K3 : base.best_K3 for r in eachrow(sens)]
sens.all_options_npv = [maximum(filter(!isnan, [r.best_K0, r.best_K1, r.best_K2, r.best_K3])) for r in eachrow(sens)]
sens.all_options_offer = [["K0", "K1", "K2", "K3"][argmax(replace([r.best_K0, r.best_K1, r.best_K2, r.best_K3], NaN => -Inf))] for r in eachrow(sens)]
sens.order = [findfirst(s -> s[1] == r.group && s[2] == r.case, SENS) for r in eachrow(sens)]
sort!(sens, :order)
w("sensitivity", "sensitivity.csv", select(sens, Not(:order)))
w("checks", "checks.csv", collect_tables(:checks))

logs = reduce(vcat, [r.log for r in results]; cols = :union)
w("checks", "solve_log.csv", logs)
w("checks", "task_times.csv", DataFrame(task = [string(r.task) for r in results], seconds = [r.secs for r in results]))
open(joinpath(OUT, "checks", "run_info.txt"), "w") do io
    println(io, "finished ", now(), "; wall time ", round(time() - T0; digits = 0), " s; workers ", NW,
        "; Gurobi threads each ", ENV["GRB_THREADS"], "; machine ", Sys.MACHINE, ", ", Sys.CPU_THREADS, " threads, ",
        round(Sys.total_memory() / 2^30; digits = 1), " GB RAM; ", Sys.cpu_info()[1].model)
end
ck = collect_tables(:checks)
say("checks: ", count(ck.pass), "/", nrow(ck), " passed")
for r in eachrow(ck); say("  ", r.pass ? "PASS " : "FAIL ", r.check, " — ", r.detail); end
for r in eachrow(cfg)
    say(@sprintf("  %-6s %-5s E[NPV] %.3f bn  S3 %.3f bn  plant %.0f MW  ttp %.2f", r.config, r.offer, r.npv / 1e9, r.npv_S3 / 1e9, r.G_total, r.time_to_power_yr))
end
say("done; outputs in ", OUT)
