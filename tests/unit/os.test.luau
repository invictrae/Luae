local Luae = require("../../src")
local lune = require("../../src/hosts/lune")

local function capture(): (any, { string })
    local lines = {}
    local adapter = table.clone(lune)
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    return Luae.createState(adapter), lines
end

local function expectOutput(source: string, expected: string, label: string?)
    local state, lines = capture()
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == true, string.format("%s: %s", label or source, tostring(value)))
    local text = table.concat(lines)
    assert(text == expected, string.format("%s: expected %q, got %q", label or source, expected, text))
end

local function expectError(source: string, expected: string, label: string?)
    local state = Luae.createState(lune)
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == false, string.format("%s: expected an error", label or source))
    assert(value == expected, string.format("%s: expected %q, got %q", label or source, expected, tostring(value)))
end

expectOutput(
    "print(os.time({year=1970, month=1, day=1, hour=0, min=0, sec=0}))\n"
        .. "print(os.time({year=1969, month=12, day=31, hour=23, min=59, sec=59}))\n"
        .. "print(os.time({year=2000, month=6, day=10}))\n"
        .. "print(os.time({year=2000, month=6, day=10, hour=0, min=0, sec=0}))\n"
        .. "print(os.time({year=2000, month=6, day=10, hour=0, min=0, sec=-86400}))\n"
        .. "print(os.time({year=2000, month=6, day=10, hour=0, min=-600, sec=0}))\n"
        .. "print(os.time({year=2000, month=-60, day=10, hour=0, min=0, sec=0}))\n"
        .. "print(os.time({year=2100, month=6, day=-10000, hour=0, min=0, sec=0}))\n"
        .. "print(os.time({year='2000', month=6, day=10, hour=0}))\n",
    "0\nnil\n960638400\n960595200\n960508800\n960559200\n787017600\n3251404800\n960595200\n",
    "os.time UTC field arithmetic"
)

expectOutput(
    "local t = 960595200\n"
        .. "print(os.time(os.date('!*t', t)) == t)\n"
        .. "print(os.date('!%Y-%m-%d %H:%M:%S', t))\n"
        .. "print(os.date('', -1) == nil, os.date('!', -1) == '')\n"
        .. "print(os.date(string.rep('%d', 3), t) == string.rep(os.date('%d', t), 3))\n"
        .. "print(os.date('%', t), os.date('%%', t), os.date('!%d', 0))\n",
    "true\n2000-06-10 00:00:00\ntrue\ttrue\ntrue\n%\t%\t01\n",
    "os.date round trip and specifiers"
)

expectOutput(
    "local D = os.date('!*t', 0)\n"
        .. "print(D.year, D.month, D.day, D.hour, D.min, D.sec)\n"
        .. "print(D.wday, D.yday, D.isdst)\n"
        .. "local L = os.date('*t')\n"
        .. "print(type(L.isdst) == 'boolean' or L.isdst == nil)\n"
        .. "L.isdst = nil\n"
        .. "print(type(os.time(L)))\n",
    "1970\t1\t1\t0\t0\t0\n5\t1\tfalse\ntrue\nnumber\n",
    "os.date table fields"
)

expectOutput(
    "print(os.difftime(10, 4), os.difftime(4, 10), os.difftime(5))\n" .. "print(type(os.clock()))\n",
    "6\t-6\t5\nnumber\n",
    "os.difftime and os.clock"
)

expectError("os.time({hour=12})", "case:1: field 'day' missing in date table", "missing day")
expectError("os.time({year=2000, month=6})", "case:1: field 'day' missing in date table", "missing day with year")
expectError("os.time({year=2000, month=6, day='day'})", "case:1: field 'day' missing in date table", "non-numeric day")
expectError("os.time('x')", "case:1: invalid argument #1 to 'time' (table expected, got string)", "table check")
expectError("os.date('%9')", "case:1: invalid argument #1 to 'date' (invalid conversion specifier)", "bad specifier")
expectError("os.date('%Ea')", "case:1: invalid argument #1 to 'date' (invalid conversion specifier)", "bad modifier")
expectError("os.date('%O')", "case:1: invalid argument #1 to 'date' (invalid conversion specifier)", "bad modifier O")
expectError("os.date(true)", "case:1: invalid argument #1 to 'date' (string expected, got boolean)", "format type")
expectError("os.date('%d', 'x')", "case:1: invalid argument #2 to 'date' (number expected, got string)", "time type")
expectError("os.difftime()", "case:1: missing argument #1 to 'difftime' (number expected)", "difftime arity")
