"""Run every experiment of the final report and write outputs/<experiment>/*.csv.

Usage:  julia --project=. scripts/run_experiments.jl
Each finished task is cached in outputs/cache/ (delete it to recompute everything).
Wall time ≈ 20 min on an 8-core, 8 GB laptop.
"""

include(joinpath(@__DIR__, "experiments.jl"))
using CSV, DataFrames, Printf, Dates, Serialization

const OUT = joinpath(ROOT, "outputs")
const CACHE = joinpath(OUT, "cache")
mkpath(CACHE)
const T0 = time()
say(s...) = (println(@sprintf("[%5.0fs] ", time() - T0), s...); flush(stdout))

tasks = vcat([(:checks, 0), (:base, 0), (:breakeven, 0), (:backup, 0), (:bridge, 0), (:uncertainty, 0)],
             [(:sens, n) for n in eachindex(SENS)])

function run_task(t)
    kind, arg = t
    f = joinpath(CACHE, "$(kind)_$(arg).jls")
    isfile(f) && return deserialize(f)
    t0 = time()
    empty!(SOLVE_LOG)
    res = kind == :checks ? task_checks() : kind == :base ? task_base() : kind == :breakeven ? task_breakeven() :
          kind == :backup ? task_backup() : kind == :bridge ? task_bridge() : kind == :uncertainty ? task_uncertainty() :
          task_sens(arg)
    log = DataFrame(SOLVE_LOG); log.task .= "$(kind)_$(arg)"
    r = (task = t, res = res, log = log, secs = time() - t0)
    serialize(f, r)
    say(@sprintf("done %-16s %5.0fs  (%d solves)", "$(kind) $(arg)", r.secs, nrow(log)))
    GC.gc()
    return r
end

results = [run_task(t) for t in tasks]

cat(name) = reduce((a, b) -> vcat(a, b; cols = :union), [r.res[name] for r in results if haskey(r.res, name)]; init = DataFrame())
w(dir, file, df) = (mkpath(joinpath(OUT, dir)); CSV.write(joinpath(OUT, dir, file), df))
w("base", "base.csv", cat(:base))
w("base", "npv_breakdown.csv", cat(:breakdown))
w("breakeven", "breakeven.csv", cat(:breakeven))
w("breakeven", "flexible_curve.csv", cat(:curve))
w("generation", "backup_by_curtailment.csv", cat(:backup_curve))
w("generation", "backup_first_build.csv", cat(:backup_first))
w("generation", "bridge_by_firm_year.csv", cat(:bridge))
w("uncertainty", "vss_evpi.csv", cat(:vss_evpi))
w("sensitivity", "sensitivity.csv", cat(:sensitivity))
w("sensitivity", "breakeven_by_case.csv", cat(:sens_breakeven))
w("sensitivity", "flexible_curve_by_case.csv", cat(:sens_curve))
ck = cat(:checks)
w("checks", "checks.csv", ck)
logs = reduce(vcat, [r.log for r in results]; cols = :union)
w("checks", "solve_log.csv", logs)
w("checks", "task_times.csv", DataFrame(task = [string(r.task) for r in results], seconds = [r.secs for r in results]))
open(joinpath(OUT, "checks", "run_info.txt"), "w") do io
    println(io, "finished ", now(), "; task time ", round(sum(r.secs for r in results)), " s; ", nrow(logs), " solves; ",
        Sys.MACHINE, ", ", Sys.CPU_THREADS, " threads, ", round(Sys.total_memory() / 2^30; digits = 1), " GB RAM")
end
say("checks: ", count(ck.pass), "/", nrow(ck), " passed")
for r in eachrow(ck); say("  ", r.pass ? "PASS " : "FAIL ", r.check, " — ", r.detail); end
say("done")
