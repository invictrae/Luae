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

local source = "one\ntwo\nthree\nfour\n"
local blanked, counts = lib.blank(source, { { from = 2, to = 3 } })
assert(blanked == "one\n\n\nfour\n", "blanking did not keep the line endings")
assert(counts[1] == 2, "blanking did not count both content lines")
assert(lib.lineCount(blanked) == lib.lineCount(source), "blanking changed the line count")

local xfail = manifest.xfails[1]
local matched = lib.applyXfail(xfail, { status = "FAIL", line = "324", message = "assertion failed!" })
assert(matched.status == "XFAIL", "a matching failure was not an XFAIL")
assert(matched.message == "assertion failed! (capability table-layout)", "the XFAIL lost its capability")

for _, mismatch in
    {
        { status = "FAIL", line = "323", message = "assertion failed!" },
        { status = "FAIL", line = "324", message = "other" },
        { status = "LOADFAIL", line = "324", message = "assertion failed!" },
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
