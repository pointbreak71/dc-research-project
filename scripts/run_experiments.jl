"""Run every experiment of the final report and write outputs/<experiment>/*.csv.

Usage:  julia --project=. scripts/run_experiments.jl
Each finished task is cached in outputs/cache/ (delete it to recompute everything).
Wall time ≈ 75 min on an 8-core, 8 GB laptop.
"""

include(joinpath(@__DIR__, "experiments.jl"))
using CSV, DataFrames, Printf, Dates, Serialization

const OUT = joinpath(ROOT, "outputs")
const CACHE = joinpath(OUT, "cache")
mkpath(CACHE)
const T0 = time()
say(s...) = (println(@sprintf("[%5.0fs] ", time() - T0), s...); flush(stdout))

tasks = vcat([(:checks, 0), (:base, 0), (:curt, false), (:curt, true)], [(:urgent, x) for x in SHARES])

function run_task(t)
    kind, arg = t
    f = joinpath(CACHE, "$(kind)_$(arg).jls")
    isfile(f) && return deserialize(f)
    t0 = time()
    empty!(SOLVE_LOG)
    res = kind == :checks ? task_checks() : kind == :base ? task_base() : kind == :curt ? task_curtailment(arg) :
          task_urgent(arg)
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
w("base", "builds.csv", cat(:base_builds))
w("base", "npv_breakdown.csv", cat(:breakdown))
w("sensitivity", "curtailment_curve.csv", cat(:curt_curve))
w("sensitivity", "curtailment_builds.csv", cat(:curt_builds))
w("sensitivity", "curtailment_crossing.csv", cat(:curt_cross))
w("sensitivity", "urgent_share.csv", cat(:urgent))
w("sensitivity", "urgent_share_builds.csv", cat(:urgent_builds))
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
