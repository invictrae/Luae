local gates = require("../../bench/gates")
local manifest = require("../../bench/manifest")

manifest.validate()

local function record(median: number, compile: number, bytes: number): any
    return {
        median_s = median,
        min_s = median * 0.98,
        max_s = median * 1.02,
        compile_s = compile,
        chunk_bytes = bytes,
        status = "ok",
    }
end

local function caseRuns(o0: number, o1: number, o2: number): any
    return {
        O0 = record(o0, 0.01, 100),
        O1 = record(o1, 0.011, 100),
        O2 = record(o2, 0.02, 150),
    }
end

local sqrt4 = gates.geomean({ 1, 4 })
assert(math.abs(sqrt4 - 2) < 1e-12, "geomean of 1 and 4 is not 2: " .. tostring(sqrt4))
assert(gates.geomean({}) == 0, "an empty geomean is not zero")
assert(gates.near(0.968, 0.95), "a ratio inside 5% of its threshold did not confirm")
assert(not gates.near(1.2, 0.95), "a ratio far from its threshold asked for a confirmation")

local passing = {
    arith = caseRuns(1.0, 0.7, 0.9),
    calls = caseRuns(1.0, 0.6, 0.8),
}
local passed = gates.evaluate(passing, { "arith", "calls" }, nil)
assert(#passed.failures == 0, "a passing ladder failed: " .. table.concat(passed.failures, "; "))
assert(math.abs(passed.speedGeomean - 1.543) < 0.01, "the speed geomean did not follow the ratios")
assert(math.abs(passed.worstSpeed - 1 / 0.7) < 1e-9, "the worst per-case speed ratio did not follow the cases")

local slow = { arith = caseRuns(1.0, 1.1, 1.0) }
local slowResult = gates.evaluate(slow, { "arith" }, nil)
assert(#slowResult.failures == 2, "a 0.91x O1 case did not fail the floor and the geomean")
assert(math.abs(slowResult.worstSpeed - 1 / 1.1) < 1e-9, "a failing case did not set the worst speed ratio")

local expensive = { arith = caseRuns(1.0, 0.7, 0.9) }
expensive.arith.O1.compile_s = 0.03
expensive.arith.O2.compile_s = 0.05
expensive.arith.O2.chunk_bytes = 250
local costResult = gates.evaluate(expensive, { "arith" }, nil)
assert(#costResult.failures == 5, "the compile and O2 chunk overruns did not all fail")

local regression = gates.evaluate(passing, { "arith", "calls" }, {
    arith = { O1 = { median_s = 0.5 } },
    calls = { O1 = { median_s = 0.5 } },
})
assert(#regression.failures == 2, "a 20-40% baseline regression did not fail per case")

local stable = gates.evaluate({ arith = caseRuns(1.0, 0.7, 0.9) }, { "arith" }, {
    arith = { O1 = { median_s = 0.65 } },
})
assert(#stable.failures == 0, "a regression inside 10% failed")

local noisy = { arith = caseRuns(1.0, 0.7, 0.9) }
noisy.arith.O1.min_s = 0.5
noisy.arith.O1.max_s = 0.9
local noisyResult = gates.evaluate(noisy, { "arith" }, { arith = { O1 = { median_s = 0.1 } } })
assert(#noisyResult.failures == 0, "an unstable case still failed its baseline")
assert(#noisyResult.warnings >= 1, "an unstable case did not warn")

assert(gates.needsConfirmation(caseRuns(1.0, 1.05, 0.9)), "a ratio on the floor did not confirm")
assert(not gates.needsConfirmation(caseRuns(1.0, 1.3, 0.9)), "a comfortable ratio confirmed")

local quick = gates.quick({ arith = { O1 = record(0.9, 0.01, 100) } }, { "arith" }, {
    arith = { O1 = { median_s = 0.8 } },
})
assert(#quick.warnings == 1, "a quick run above the baseline warning did not warn")

local quiet = gates.quick({ arith = { O1 = record(0.82, 0.01, 100) } }, { "arith" }, {
    arith = { O1 = { median_s = 0.8 } },
})
assert(#quiet.warnings == 0, "a quick run inside the baseline warning warned")

print("ok   bench")

assert(
    gates.needsCorpusConfirmation({ arith = caseRuns(1.0, 0.9, 0.95) }, { "arith" }),
    "a corpus speed geomean on its budget did not confirm"
)
local comfortable = { arith = caseRuns(1.0, 0.7, 0.9) }
comfortable.arith.O1.chunk_bytes = 90
assert(not gates.needsCorpusConfirmation(comfortable, { "arith" }), "a comfortable corpus did not stay unconfirmed")
