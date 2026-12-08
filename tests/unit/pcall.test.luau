local Luae = require("../../src")
local lune = require("../../src/hosts/lune")

local function newState(): any
    local adapter = table.clone(lune)
    adapter.output = {
        write = function() end,
    }
    return Luae.createState(adapter)
end

local function runScript(source: string, chunkName: string?, capabilities: any?): (boolean, any, string?)
    local state = newState()
    local script, message =
        state:createScript(source, { chunkName = chunkName or "=case", capabilities = capabilities })
    assert(script ~= nil, tostring(message))
    return script:run()
end

local function expectResults(source: string, expected: { any }, label: string, capabilities: any?)
    local packed = table.pack(runScript(source, nil, capabilities))
    local count = expected.n or #expected
    assert(packed.n == count + 1, string.format("%s: expected %d results, got %d", label, count + 1, packed.n))
    assert(packed[1] == true, string.format("%s: the script failed with %s", label, tostring(packed[2])))
    for index = 1, count do
        local actual = packed[index + 1]
        assert(
            actual == expected[index],
            string.format(
                "%s: result %d expected %s, got %s",
                label,
                index,
                tostring(expected[index]),
                tostring(actual)
            )
        )
    end
end

local function expectFailure(source: string, value: any, label: string): (string?, string?)
    local ok, failed, traceback = runScript(source)
    assert(ok == false, string.format("%s: the script succeeded", label))
    assert(failed == value, string.format("%s: expected %s, got %s", label, tostring(value), tostring(failed)))
    return failed, traceback
end

-- how pcall packs its results
expectResults("return pcall(function(a, b) return a, b, 42 end, 1, 2)", { true, 1, 2, 42 }, "pcall success")
expectResults("return pcall(function() error('x') end)", { false, "case:1: x" }, "pcall failure")
expectResults("return pcall(function() error('x', 0) end)", { false, "x" }, "pcall unprotected value")
expectResults("return pcall(function() error('x', -1) end)", { false, "x" }, "negative error level")
expectResults(
    "return pcall(function() return pcall(function() error('in') end) end)",
    { true, false, "case:1: in" },
    "nested pcall"
)
expectResults(
    "return pcall(pcall, pcall, function() return 42 end)",
    { true, true, true, 42 },
    "pcall targets a builtin"
)
expectResults("return pcall(1)", { false, "attempt to call a number value" }, "pcall non-function")
expectFailure("return pcall()", "case:1: missing argument #1", "pcall without arguments")

-- every value type comes through pcall unchanged
expectResults(
    "local t = {}\n"
        .. "local f = function() return 7 end\n"
        .. "local a, b = pcall(function() error(t) end)\n"
        .. "local c, d = pcall(function() error(f) end)\n"
        .. "local e, g = pcall(function() error(false) end)\n"
        .. "local h, i = pcall(function() error() end)\n"
        .. "return a, b == t, c, d == f, e, g, h, i == nil",
    { false, true, false, true, false, false, false, true },
    "pcall preserves values"
)

-- how xpcall packs its results
expectResults("return xpcall(function(a, b) return a, b, 42 end, error, 1, 2)", { true, 1, 2, 42 }, "xpcall success")
expectResults(
    "return xpcall(function() error('x') end, function(e) return e end)",
    { false, "case:1: x" },
    "xpcall handler result"
)
expectResults(
    "return xpcall(function() error('x') end, function(e) return 1, 2 end)",
    { false, 1 },
    "xpcall handler keeps one result"
)
expectResults(
    "return xpcall(function() error('x') end, function(e) error('again') end)",
    { false, "error in error handling" },
    "xpcall handler failure"
)
expectResults(
    "return xpcall(function() error(false) end, function(e) return e, 2 end)",
    { false, false },
    "xpcall preserves the error value"
)
expectResults("return xpcall(function() return 42 end, error)", { true, 42 }, "xpcall with error as handler")
expectResults(
    "return pcall(xpcall, function() end)",
    { false, "missing argument #2 to 'xpcall' (function expected)" },
    "xpcall missing handler"
)
expectResults(
    "return pcall(xpcall, function() end, true)",
    { false, "invalid argument #2 to 'xpcall' (function expected, got boolean)" },
    "xpcall handler type"
)

-- assert arity and error messages
expectResults("return assert(1, 2, 3)", { 1, 2, 3 }, "assert passes values")
expectResults("return pcall(assert, false)", { false, "assertion failed!" }, "assert without message")
expectResults("return pcall(assert, nil)", { false, "assertion failed!" }, "assert nil")
expectResults("return pcall(assert, false, 'custom')", { false, "custom" }, "assert custom message")
expectResults("return pcall(assert, false, 42)", { false, "42" }, "assert numeric message")
expectResults("return pcall(assert)", { false, "missing argument #1" }, "assert without arguments")
expectResults(
    "return pcall(assert, false, true)",
    { false, "invalid argument #2 to 'assert' (string expected, got boolean)" },
    "assert message type"
)
expectResults(
    "return pcall(function() assert(false) end)",
    { false, "case:1: assertion failed!" },
    "assert caller line"
)

-- error levels pick the target frame
expectResults(
    "local function g() error('a', 1) end\n" .. "local function f()\n" .. "g()\n" .. "end\n" .. "return pcall(f)",
    { false, "case:1: a" },
    "error level one"
)
expectResults(
    "local function g() error('a', 2) end\n" .. "local function f()\n" .. "g()\n" .. "end\n" .. "return pcall(f)",
    { false, "case:3: a" },
    "error level two"
)
expectResults(
    "local function g() error('a', 3) end\n" .. "local function f()\n" .. "g()\n" .. "end\n" .. "return pcall(f)",
    { false, "a" },
    "error level over the stack"
)
expectResults(
    "local function g() error('a', 4) end\n" .. "local function f()\n" .. "g()\n" .. "end\n" .. "return pcall(f)",
    { false, "case:5: a" },
    "error level past the protected frame"
)
expectResults(
    "local function g() error('a', 1.9) end\nreturn pcall(g)",
    { false, "case:1: a" },
    "error level truncates"
)
expectResults("return pcall(function() error(42) end)", { false, "case:1: 42" }, "numeric error value")
expectResults("return pcall(function() error(42, 0) end)", { false, 42 }, "numeric error value at level zero")
expectResults("return pcall(function() error(nil, 99) end)", table.pack(false, nil), "nil error value")
expectResults(
    "return pcall(function() error('x', true) end)",
    { false, "case:1: invalid argument #2 to 'error' (number expected, got boolean)" },
    "error level type"
)
expectResults("return pcall(function() error('x', 2) end)", { false, "x" }, "error level targets the pcall frame")

-- tracebacks for unrecovered errors
local _, traceback = expectFailure(
    "local function inner()\n"
        .. "error('boom')\n"
        .. "end\n"
        .. "local function outer()\n"
        .. "inner()\n"
        .. "end\n"
        .. "outer()",
    "case:2: boom",
    "traceback value"
)
assert(
    traceback == "[C] function error\ncase:2 function inner\ncase:5 function outer\ncase:7\n",
    "traceback frames: " .. tostring(traceback)
)

local _, _, shortTraceback = runScript("error('x')", "@dir/file.luau")
assert(shortTraceback == "[C] function error\ndir/file.luau:1\n", "short source: " .. tostring(shortTraceback))

_, traceback = expectFailure(
    "local function f(n)\n" .. "if n == 0 then error('deep') end\n" .. "return f(n - 1)\n" .. "end\n" .. "f(25)",
    "case:2: deep",
    "compacted traceback value"
)
local compactedExpected = "[C] function error\n"
    .. "case:2 function f\n"
    .. string.rep("case:3 function f\n", 8)
    .. "... (+8 frames)\n"
    .. string.rep("case:3 function f\n", 9)
    .. "case:5\n"
assert(traceback == compactedExpected, "compacted traceback: " .. tostring(traceback))

local _, _, longTraceback = runScript(
    "local function f(n) if n == 0 then error('x') end return f(n - 1) end\nf(18)",
    "=" .. string.rep("n", 255)
)
assert(#longTraceback == 4095, "traceback budget: " .. tostring(#longTraceback))

-- frame limit and handler headroom
expectResults(
    "local function r(n)\n"
        .. "if n == 0 then return 0 end\n"
        .. "return r(n - 1)\n"
        .. "end\n"
        .. "return pcall(r, 19997)",
    { true, 0 },
    "the frame budget allows 20000 frames"
)
expectResults(
    "local function r(n)\n"
        .. "if n == 0 then return 0 end\n"
        .. "return r(n - 1)\n"
        .. "end\n"
        .. "return pcall(r, 19998)",
    { false, "case:3: stack overflow" },
    "the frame budget rejects 20001 frames"
)
expectResults(
    "local function r(n)\n"
        .. "if n == 0 then return 0 end\n"
        .. "return r(n - 1)\n"
        .. "end\n"
        .. "return xpcall(function() return r(20000) end, function(e) return e end)",
    { false, "case:3: stack overflow" },
    "an xpcall handler catches stack overflow"
)
expectResults(
    "local function r(n)\n"
        .. "if n == 0 then return 0 end\n"
        .. "return r(n - 1)\n"
        .. "end\n"
        .. "return xpcall(function() error('x') end, function(e) return r(23000) end)",
    { false, "error in error handling" },
    "a handler overflow becomes error in error handling"
)

-- truncating library messages
expectResults(
    "local ok, err = pcall(function() assert(false, long) end)\n" .. "return #err, #'case:1: ' + 511",
    { 519, 519 },
    "assert truncates its message",
    { long = string.rep("z", 600) }
)

do
    local method = string.rep("m", 600)
    local ok, value = runScript("local t = {}\nt:" .. method .. "()")
    assert(ok == false, "the long method error was caught")
    assert(#value == 519, "the runtime message length is " .. tostring(#value))
    assert(value:sub(1, 8) == "case:2: ", "the runtime message lost its prefix")
end

print("pcall: ok")
