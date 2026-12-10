local lib = require("../conformance/lib")
local manifest = require("../conformance/manifest")

local parsed = lib.parseChild({
    ok = true,
    code = 0,
    stdout = "LOADFAIL\t8\tUnexpected character '.'\n",
    stderr = "",
})
assert(parsed.status == "LOADFAIL", "a LOADFAIL record did not parse: " .. tostring(parsed.status))
assert(parsed.line == "8", "a LOADFAIL line did not parse: " .. tostring(parsed.line))
assert(parsed.message == "Unexpected character '.'", "a LOADFAIL message did not parse: " .. tostring(parsed.message))
assert(parsed.traceback == "-", "a record without a traceback did not default to -")

local traced = lib.parseChild({
    ok = true,
    code = 0,
    stdout = "FAIL\t2\tattempt to call a nil value\tcase:2\n",
    stderr = "",
})
assert(traced.status == "FAIL" and traced.traceback == "case:2", "a traceback did not parse")

local passed = lib.parseChild({ ok = true, code = 0, stdout = "PASS\n", stderr = "" })
assert(passed.status == "PASS", "a PASS record did not parse")

local timedOut = lib.parseChild({ timedOut = true })
assert(timedOut.status == "TIMEOUT", "a killed child was not classified as TIMEOUT")

local crashed = lib.parseChild({ ok = false, code = 1, stdout = "", stderr = "boom\n" })
assert(crashed.status == "FAIL" and crashed.message == "boom", "a crash did not report its first error line")
assert(crashed.crash == true, "a crash was not tagged as one")
assert(parsed.crash ~= true, "a loader record was tagged as a crash")
assert(timedOut.crash ~= true, "a timeout was tagged as a crash")

local annotated = lib.labelHostCrash({ status = "FAIL", line = "-", message = "boom", crash = true })
assert(annotated.message == "host crash: boom", "a host crash was not labelled")
local language = lib.labelHostCrash({ status = "FAIL", line = "8", message = "bad", traceback = "-" })
assert(language.message == "bad", "a language failure was labelled as a host crash")
local rejection = lib.labelHostCrash({ status = "LOADFAIL", line = "-", message = "Unexpected character '.'" })
assert(rejection.status == "LOADFAIL", "a loader rejection stopped being a LOADFAIL")

local function hostManifest(hostBlob: { string }, hostBlobExcluded: { any }): any
    local copy = table.clone(manifest)
    copy.hostBlob = hostBlob
    copy.hostBlobExcluded = hostBlobExcluded
    return copy
end

assert(#lib.hostBlobProblems(manifest) == 0, "the shipped manifest has host blob problems")

local shrunk = table.clone(manifest.hostBlob)
table.remove(shrunk, 1)
local problems = lib.hostBlobProblems(hostManifest(shrunk, manifest.hostBlobExcluded))
assert(
    #problems == 1 and string.find(problems[1], "assert.luau", 1, true) ~= nil,
    "shrinking the host blob allowlist without a written reason did not fail"
)

local recorded = table.clone(manifest.hostBlobExcluded)
table.insert(recorded, { file = "assert.luau", reason = "testing the recorded shrink" })
assert(
    #lib.hostBlobProblems(hostManifest(shrunk, recorded)) == 0,
    "a host blob exclusion with a written reason was rejected"
)

local unreasoned = table.clone(manifest.hostBlobExcluded)
table.insert(unreasoned, { file = "assert.luau", reason = "" })
problems = lib.hostBlobProblems(hostManifest(shrunk, unreasoned))
assert(
    #problems == 1 and string.find(problems[1], "without a written reason", 1, true) ~= nil,
    "a host blob exclusion without a written reason was accepted"
)

local expanded = table.clone(manifest.hostBlob)
table.insert(expanded, "basic.luau")
assert(
    #lib.hostBlobProblems(hostManifest(expanded, manifest.hostBlobExcluded)) == 0,
    "expanding the host blob allowlist was rejected"
)

local duplicated = table.clone(manifest.hostBlob)
table.insert(duplicated, "assert.luau")
assert(
    #lib.hostBlobProblems(hostManifest(duplicated, manifest.hostBlobExcluded)) == 1,
    "a duplicate host blob case was accepted"
)

local duplicateExclusion = table.clone(manifest.hostBlobExcluded)
table.insert(duplicateExclusion, { file = "coroutine.luau", reason = "duplicate" })
problems = lib.hostBlobProblems(hostManifest(manifest.hostBlob, duplicateExclusion))
assert(
    #problems == 1 and string.find(problems[1], "appears twice", 1, true) ~= nil,
    "a duplicate host blob exclusion was accepted"
)

local overlap = table.clone(manifest.hostBlobExcluded)
table.insert(overlap, { file = "assert.luau", reason = "overlaps the allowlist" })
problems = lib.hostBlobProblems(hostManifest(manifest.hostBlob, overlap))
assert(
    #problems == 1 and string.find(problems[1], "both allowlisted and excluded", 1, true) ~= nil,
    "a case in both host blob lists was accepted"
)

local missing = table.clone(manifest.hostBlobExcluded)
table.insert(missing, { file = "apicalls.luau", reason = "not an included case" })
problems = lib.hostBlobProblems(hostManifest(manifest.hostBlob, missing))
assert(
    #problems == 1 and string.find(problems[1], "but not included", 1, true) ~= nil,
    "a host blob exclusion outside the included set was accepted"
)

local source = "one\ntwo\nthree\nfour\n"
local blanked, counts = lib.blank(source, { { from = 2, to = 3 } })
assert(blanked == "one\n\n\nfour\n", "blanking did not keep the line endings")
assert(counts[1] == 2, "blanking did not count both content lines")
assert(lib.lineCount(blanked) == lib.lineCount(source), "blanking changed the line count")

local xfail = manifest.xfails[1]
local pinnedLine = tostring(xfail.line)
local matched = lib.applyXfail(xfail, { status = "FAIL", line = pinnedLine, message = "assertion failed!" })
assert(matched.status == "XFAIL", "a matching failure was not an XFAIL")
assert(matched.message == "assertion failed! (capability table-layout)", "the XFAIL lost its capability")

for _, mismatch in
    {
        { status = "FAIL", line = tostring(xfail.line - 1), message = "assertion failed!" },
        { status = "FAIL", line = pinnedLine, message = "other" },
        { status = "LOADFAIL", line = pinnedLine, message = "assertion failed!" },
        { status = "PASS", line = "-", message = "-" },
    }
do
    assert(lib.applyXfail(xfail, mismatch).status ~= "XFAIL", "a non-matching result became an XFAIL")
end
assert(
    lib.applyXfail(xfail, { status = "PASS", line = "-", message = "-" }).status == "FAIL",
    "a passing XFAIL was not a failure"
)
assert(lib.applyXfail(nil, matched) == matched, "an absent XFAIL changed the result")
assert(lib.xfailKey("basic.luau", "O1") == "basic.luau|O1", "the XFAIL key changed")

local line = lib.oracleFailure("...\\tests\\conformance\\basic.luau(324): ERROR: CHECK failed", "")
assert(line == "324", "an oracle failure line did not parse: " .. tostring(line))

print("conformance: ok")
