local lib = require("../release/lib")

assert(lib.parseTag("luae-v0.1.0") == "0.1.0", "a release tag did not parse")
assert(lib.parseTag("luae-v0.1") == nil, "a partial version parsed")
assert(lib.parseTag("luae-v0.1.0-rc1") == nil, "a pre-release tag parsed")
assert(lib.parseTag("v0.1.0") == nil, "a tag without the package parsed")

local changelog = table.concat({
    "# Changelog",
    "",
    "## [0.2.0] - 2026-12-12",
    "- second",
    "",
    "## [0.1.0] - 2026-12-10",
    "- first",
    "- more",
    "",
    "## [0.0.1] - 2026-12-01",
    "- old",
}, "\n")
local section = lib.changelogSection(changelog, "0.1.0")
assert(
    section == "## [0.1.0] - 2026-12-10\n- first\n- more",
    "the wrong changelog section was extracted: " .. tostring(section)
)
assert(lib.changelogSection(changelog, "0.3.0") == nil, "a missing changelog section was found")
assert(
    lib.changelogSection("## [0.1.0] - 2026-12-10\r\n- first\r\n", "0.1.0") == "## [0.1.0] - 2026-12-10\n- first",
    "a CRLF changelog section was not normalized"
)

local payload = {
    {
        check_runs = {
            { id = 1, name = "oracle", status = "completed", conclusion = "failure", details_url = "old" },
            { id = 2, name = "conformance", status = "completed", conclusion = "success" },
        },
    },
    {
        check_runs = {
            { id = 3, name = "oracle", status = "completed", conclusion = "success", details_url = "new" },
        },
    },
}
local oracle = lib.latestCheckRun(payload, "oracle")
assert(oracle ~= nil and oracle.id == 3, "the newest oracle check-run was not chosen")
assert(lib.checkRunProblem(oracle, "oracle") == nil, "a green check-run failed")
assert(
    lib.checkRunProblem(lib.latestCheckRun(payload, "conformance"), "conformance") == nil,
    "a green conformance check-run failed"
)
assert(
    lib.checkRunProblem({ id = 4, name = "oracle", status = "in_progress" }, "oracle") ~= nil,
    "an unfinished check-run passed"
)
assert(
    lib.checkRunProblem({ id = 5, name = "oracle", status = "completed", conclusion = "failure" }, "oracle") ~= nil,
    "a failed check-run passed"
)
assert(lib.checkRunProblem(nil, "oracle") ~= nil, "a missing check-run passed")

local commit = "5d0e79e61d11ac01888802afabf2476d4e18a0f4"
assert(lib.pinProblem(commit, "0.749", commit, "0.749") == nil, "a matching pin failed")
assert(lib.pinProblem("abc", "0.749", commit, "0.749") ~= nil, "a wrong checkout commit passed")
assert(lib.pinProblem(commit, "0.748", commit, "0.749") ~= nil, "a wrong checkout tag passed")
assert(lib.pinProblem(nil, nil, commit, "0.749") ~= nil, "a missing checkout passed")

local summary = {
    speed_geomean = 1.234,
    speed_floor = 0.97,
    compile_o1_geomean = 1.42,
    chunk_o1_geomean = 1.01,
    baseline = "bench/baselines/windows-x86_64-0.11.2.json",
}
local metrics, problem = lib.metrics(summary)
assert(metrics ~= nil and problem == nil, "a complete bench summary was rejected")
local missing, missingProblem = lib.metrics({ speed_geomean = 1.234 })
assert(missing == nil and missingProblem ~= nil, "an incomplete bench summary was accepted")

local block = lib.compatibilityBlock({
    version = "0.1.0",
    tag = "luae-v0.1.0",
    luau_version = "0.749",
    luau_commit = commit,
}, metrics :: any, "https://example.test/run/1")
assert(
    block:find("Luau 0.749, upstream tag `0.749`, commit `" .. commit .. "`", 1, true) ~= nil,
    "the block lost the pin"
)
assert(block:find("(https://example.test/run/1)", 1, true) ~= nil, "the block lost the oracle run link")
assert(
    block:find("O1 1.23× O0, per-case floor 0.97×, compile 1.42×, chunk 1.01×", 1, true) ~= nil,
    "the block lost the ratios"
)
assert(
    block:find("baseline `bench/baselines/windows-x86_64-0.11.2.json`", 1, true) ~= nil,
    "the block lost the baseline"
)

local unlinked = lib.compatibilityBlock({
    luau_version = "0.749",
    luau_commit = commit,
}, metrics :: any, nil)
assert(unlinked:find("built from that commit\n", 1, true) ~= nil, "an unlinked oracle line gained a trailing space")

print("ok   release")
