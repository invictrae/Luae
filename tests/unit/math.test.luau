local Luae = require("../../src")
local lune = require("../../src/hosts/lune")

local function capture()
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

local function runCaptured(state: any, lines: { string }, source: string): string
    table.clear(lines)
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == true, tostring(value))
    return table.concat(lines)
end

expectOutput(
    "print(math.abs(-2), math.abs('-4'), 1 / math.abs(-0))\n"
        .. "print(math.floor(1.5), math.ceil(1.5), math.fmod(-3, 2), math.fmod(3, -2))\n"
        .. "print(math.log(8, 2), math.log(100, 10), math.log(16, 4), math.log(math.huge))\n"
        .. "print(math.abs(math.deg(math.pi) - 180) < 1e-10, math.abs(math.rad(180) - math.pi) < 1e-10)\n"
        .. "print(math.sqrt(2) == math.sqrt2, math.exp(1) == math.e, ((1 + math.sqrt(5)) / 2) == math.phi)\n"
        .. "print(math.isnan(math.nan), math.nan ~= math.nan, math.isinf(math.huge), math.isfinite(0))\n"
        .. "print(1 / math.fmod(-0.0, 2), tostring(math.pow(-2, 0.5)))\n",
    "2\t4\tinf\n"
        .. "1\t2\t-1\t1\n"
        .. "3\t2\t2\tinf\n"
        .. "true\ttrue\n"
        .. "true\ttrue\ttrue\n"
        .. "true\ttrue\ttrue\ttrue\n"
        .. "-inf\tnan\n",
    "libm wrappers and constants"
)

expectOutput(
    "print(math.min(1), math.min(1, -1, 2), math.max(1), math.max(1, -1, 2))\n"
        .. "local integral, fraction = math.modf(-3.5)\n"
        .. "print(integral, fraction)\n"
        .. "local mantissa, exponent = math.frexp(math.pi)\n"
        .. "print(mantissa, exponent, math.ldexp(mantissa, exponent) == math.pi)\n"
        .. "print(math.ldexp('0.75', 1), math.log('8', 2), math.max('1', 2), math.clamp('4', 2, 3))\n",
    "1\t-1\t1\t2\n" .. "-3\t-0.5\n" .. "0.7853981633974483\t2\ttrue\n" .. "1.5\t3\t2\t3\n",
    "composites and coercions"
)

expectOutput(
    "local nan = 0 / 0\n"
        .. "print(math.min(2, nan), math.max(2, nan), math.min(nan, 2) ~= math.min(nan, 2))\n"
        .. "print(math.sign(0), math.sign(-0), math.sign(42), math.sign(-42), math.sign(nan), math.sign(math.huge))\n"
        .. "print(1 / math.sign(-0))\n"
        .. "print(math.round(0.5), math.round(-0.5), math.round(3.5), math.round(-3.5), math.round(math.huge))\n"
        .. "print(1 / math.round(-0.0), 1 / math.round(-0.4), 1 / math.round(0.0))\n"
        .. "print(math.clamp(-1, 0, 1), math.clamp(0.5, 0, 1), math.clamp(2, 0, 1), math.clamp(4, 0, 0))\n"
        .. "print(math.map(2.5, 1, 4, 0, 2), math.map(4, 1, 4, 2, 0), math.map(-8, 0, 4, 0, 2))\n"
        .. "print(math.lerp(1, 5, 0), math.lerp(1, 5, 0.5), math.lerp(1, 5, 1.5), math.lerp(1, 5, 1))\n"
        .. "print(math.isnan(nan), math.isnan(10), math.isinf(math.huge), math.isinf(-math.huge))\n"
        .. "print(math.isinf(10), math.isfinite(123.45), math.isfinite(1 / 0), math.isfinite(nan))\n",
    "2\t2\ttrue\n"
        .. "0\t0\t1\t-1\t0\t1\n"
        .. "inf\n"
        .. "1\t-1\t4\t-4\tinf\n"
        .. "-inf\t-inf\tinf\n"
        .. "0\t0.5\t1\t0\n"
        .. "1\t0\t-4\n"
        .. "1\t3\t7\t5\n"
        .. "true\tfalse\ttrue\ttrue\n"
        .. "false\ttrue\tfalse\tfalse\n",
    "nan, infinities and negative zero"
)

expectOutput(
    "print(math.noise(0.5), math.noise(0.5, 0.5), math.noise(0.5, 0.5, -0.5))\n"
        .. "print(math.noise(455.7204209769105, 340.80410508750134, 121.80087666537628))\n"
        .. "print(math.noise('0.5', '0.5'))\n",
    "0\t-0.25\t0.125\n0.5010709762573242\n-0.25\n",
    "perlin noise"
)

expectOutput(
    "print(select('#', math.randomseed(1)), select('#', math.randomseed(1, 2)))\n"
        .. "math.randomseed(0)\n"
        .. "print(math.random(), math.random(), math.random(), math.random())\n"
        .. "math.randomseed(42)\n"
        .. "print(math.random(), math.random(), math.random())\n"
        .. "math.randomseed(0)\n"
        .. "print(math.random(10), math.random(10), math.random(10), math.random(10), math.random(10), math.random(10))\n"
        .. "math.randomseed(0)\n"
        .. "print(math.random(-5, 5), math.random(-5, 5), math.random(-5, 5), math.random(-5, 5))\n"
        .. "math.randomseed(42)\n"
        .. "print(math.random(10), math.random(10), math.random(10))\n"
        .. "math.randomseed(42)\n"
        .. "print(math.random(-5, 5), math.random(-5, 5), math.random(-5, 5))\n",
    "0\t0\n"
        .. "0.5514556904749074\t0.01723102436113014\t0.883376920906403\t0.9209483679665256\n"
        .. "0.22072993115387124\t0.9202737237894263\t0.7635500080741559\n"
        .. "8\t6\t2\t1\t4\t9\n"
        .. "3\t1\t-4\t-5\n"
        .. "6\t3\t1\n"
        .. "1\t-3\t-5\n",
    "random sequences"
)

expectOutput(
    "math.randomseed(0)\n"
        .. "print(math.random(), math.random(10), math.random(-5, 5))\n"
        .. "print(type(math.random()), math.random(1), math.random(1, 1))\n",
    "0.5514556904749074\t2\t-5\nnumber\t1\t1\n",
    "mixed random calls"
)

expectOutput(
    "math.randomseed(2147483647.9)\n"
        .. "print(math.random())\n"
        .. "math.randomseed(2147483647)\n"
        .. "print(math.random())\n"
        .. "print(math.ldexp(1, 2147483647.9), math.random(2147483647.9) >= 1)\n",
    "0.6803952727960796\n0.6803952727960796\ninf\ttrue\n",
    "fractional integer arguments truncate before the range check"
)

do
    local first, firstLines = capture()
    local second, secondLines = capture()
    assert(runCaptured(first, firstLines, "math.randomseed(42)") == "", "seed first state")
    assert(runCaptured(second, secondLines, "math.randomseed(42)") == "", "seed second state")
    local start = "0.22072993115387124\t0.9202737237894263\n"
    assert(runCaptured(first, firstLines, "print(math.random(), math.random())") == start, "first state start")
    assert(runCaptured(second, secondLines, "print(math.random(), math.random())") == start, "second state start")
    assert(
        runCaptured(first, firstLines, "print(math.random())") == "0.7635500080741559\n",
        "first state continues its own sequence"
    )
    assert(
        runCaptured(second, secondLines, "print(math.random(), math.random())")
            == "0.7635500080741559\t0.5235603366883349\n",
        "second state is unaffected by the first"
    )
end

expectError("math.abs()", "case:1: missing argument #1 to 'abs' (number expected)")
expectError("math.abs({})", "case:1: invalid argument #1 to 'abs' (number expected, got table)")
expectError("math.fmod(3)", "case:1: missing argument #2 to 'fmod' (number expected)")
expectError("math.clamp(1, 2, 1)", "case:1: invalid argument #3 to 'clamp' (max must be greater than or equal to min)")
expectError("math.random(0)", "case:1: invalid argument #1 to 'random' (interval is empty)")
expectError("math.random(5, 1)", "case:1: invalid argument #2 to 'random' (interval is empty)")
expectError("math.random(-2147483648, 2147483647)", "case:1: invalid argument #2 to 'random' (interval is too large)")
expectError("math.random(1, 2, 3)", "case:1: wrong number of arguments")
expectError("math.randomseed()", "case:1: missing argument #1 to 'randomseed' (number expected)")
expectError("math.noise()", "case:1: missing argument #1 to 'noise' (number expected)")
expectError("math.noise(1, {})", "case:1: invalid argument #2 to 'noise' (number expected, got table)")
