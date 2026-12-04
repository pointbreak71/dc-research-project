"""Baseline reproduction: the extended model, fed the previous version's data files
(test/legacy_data, copied from ../15s09-project) and the matching options, must reproduce the
previous version's headline results (test/legacy_results.csv) to solver tolerance.

Usage: julia --project=. test/legacy_check.jl
"""

isdefined(Main, :load_case) || include(joinpath(@__DIR__, "..", "src", "model.jl"))
using CSV, DataFrames, Printf

function legacy_check()
    d = load_case(joinpath(@__DIR__, "legacy_data"))
    @assert d.legacy
    ref = CSV.read(joinpath(@__DIR__, "legacy_results.csv"), DataFrame)
    refv(c) = only(ref.profit[ref.case .== c])
    op = opts(d; firm = true, flexible = true, btm = :all)
    zero = Dict((i, p) => 0.0 for i in d.I for p in PLANS)
    ok = true
    for (case, k, fixG) in (("K1_G0", "K1", zero), ("K2_G0", "K2", zero), ("K1_own", "K1", nothing))
        m = solve!(build_model(d, op, Offer(d, k); fix_G = fixG))
        v, r = objective_value(m), refv(case)
        pass = abs(v - r) <= 1e-5 * abs(r)
        ok &= pass
        Gt = plant_by_tech(d, m)
        println(@sprintf("  %s %-7s new %.6e  previous %.6e  (Δ %.2e)  G_E %.1f G_F %.1f", pass ? "PASS" : "FAIL",
            case, v, r, v - r, Gt["E"], Gt["F"]))
    end
    return ok
end

if abspath(PROGRAM_FILE) == @__FILE__
    legacy_check() || error("baseline does not reproduce")
end
