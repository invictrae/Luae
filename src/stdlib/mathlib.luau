-- math library on top of the host libm floor, with random from the VM's own PCG32
local errors = require("../errors")
local pcg32 = require("./pcg32")

local mathlib = {}

local INT_MAX = 2147483647
local INT_MIN = -2147483648
local TWO32 = 4294967296
local TWO64 = 18446744073709551616
local UINT_MAX = 4294967295

local function checkNumber(vm: any, args: any, index: number, name: string): number
    if args.n < index then
        vm.raiseLibrary(errors.missingArgumentExpected(index, name, "number"))
    end
    local value = tonumber(args[index])
    if value == nil then
        vm.raiseLibrary(errors.invalidArgumentType(index, name, "number", vm.typeName(args[index])))
    end
    return value
end

local function checkInteger(vm: any, args: any, index: number, name: string): number
    local value = checkNumber(vm, args, index, name)
    if value ~= value then
        return INT_MIN
    end
    if value >= 0 then
        value = math.floor(value)
    else
        value = math.ceil(value)
    end
    if value < INT_MIN or value > INT_MAX then
        return INT_MIN
    end
    return value
end

function mathlib.create(adapter: any): any
    local libm = adapter.math
    local huge = libm.huge
    local rng = pcg32.create(adapter)
    rng.seed(0)

    local function unary(name: string): any
        local target = libm[name]
        return function(vm: any, args: any): { any }
            return { n = 1, [1] = target(checkNumber(vm, args, 1, name)) }
        end
    end

    local function binary(name: string): any
        local target = libm[name]
        return function(vm: any, args: any): { any }
            local left = checkNumber(vm, args, 1, name)
            local right = checkNumber(vm, args, 2, name)
            return { n = 1, [1] = target(left, right) }
        end
    end

    local function logCallback(vm: any, args: any): { any }
        local value = checkNumber(vm, args, 1, "log")
        if args[2] == nil then
            return { n = 1, [1] = libm.log(value) }
        end
        local base = checkNumber(vm, args, 2, "log")
        return { n = 1, [1] = libm.log(value, base) }
    end

    local function frexpCallback(vm: any, args: any): { any }
        local mantissa, exponent = libm.frexp(checkNumber(vm, args, 1, "frexp"))
        return { n = 2, [1] = mantissa, [2] = exponent }
    end

    local function modfCallback(vm: any, args: any): { any }
        local integral, fraction = libm.modf(checkNumber(vm, args, 1, "modf"))
        return { n = 2, [1] = integral, [2] = fraction }
    end

    local function ldexpCallback(vm: any, args: any): { any }
        local value = checkNumber(vm, args, 1, "ldexp")
        local exponent = checkInteger(vm, args, 2, "ldexp")
        return { n = 1, [1] = libm.ldexp(value, exponent) }
    end

    local function minCallback(vm: any, args: any): { any }
        local result = checkNumber(vm, args, 1, "min")
        for index = 2, args.n do
            local value = checkNumber(vm, args, index, "min")
            if value < result then
                result = value
            end
        end
        return { n = 1, [1] = result }
    end

    local function maxCallback(vm: any, args: any): { any }
        local result = checkNumber(vm, args, 1, "max")
        for index = 2, args.n do
            local value = checkNumber(vm, args, index, "max")
            if value > result then
                result = value
            end
        end
        return { n = 1, [1] = result }
    end

    local function clampCallback(vm: any, args: any): { any }
        local value = checkNumber(vm, args, 1, "clamp")
        local minimum = checkNumber(vm, args, 2, "clamp")
        local maximum = checkNumber(vm, args, 3, "clamp")
        if not (minimum <= maximum) then
            vm.raiseLibrary(errors.invalidArgument(3, "clamp", "max must be greater than or equal to min"))
        end
        local result = if value < minimum then minimum else value
        if result > maximum then
            result = maximum
        end
        return { n = 1, [1] = result }
    end

    local function signCallback(vm: any, args: any): { any }
        local value = checkNumber(vm, args, 1, "sign")
        if value > 0 then
            return { n = 1, [1] = 1.0 }
        elseif value < 0 then
            return { n = 1, [1] = -1.0 }
        end
        return { n = 1, [1] = 0.0 }
    end

    local function mapCallback(vm: any, args: any): { any }
        local value = checkNumber(vm, args, 1, "map")
        local inputMinimum = checkNumber(vm, args, 2, "map")
        local inputMaximum = checkNumber(vm, args, 3, "map")
        local outputMinimum = checkNumber(vm, args, 4, "map")
        local outputMaximum = checkNumber(vm, args, 5, "map")
        local result = outputMinimum
            + (value - inputMinimum) * (outputMaximum - outputMinimum) / (inputMaximum - inputMinimum)
        return { n = 1, [1] = result }
    end

    local function lerpCallback(vm: any, args: any): { any }
        local first = checkNumber(vm, args, 1, "lerp")
        local second = checkNumber(vm, args, 2, "lerp")
        local alpha = checkNumber(vm, args, 3, "lerp")
        if alpha == 1.0 then
            return { n = 1, [1] = second }
        end
        return { n = 1, [1] = first + (second - first) * alpha }
    end

    local function isnanCallback(vm: any, args: any): { any }
        local value = checkNumber(vm, args, 1, "isnan")
        return { n = 1, [1] = value ~= value }
    end

    local function isinfCallback(vm: any, args: any): { any }
        local value = checkNumber(vm, args, 1, "isinf")
        return { n = 1, [1] = value == huge or value == -huge }
    end

    local function isfiniteCallback(vm: any, args: any): { any }
        local value = checkNumber(vm, args, 1, "isfinite")
        return { n = 1, [1] = value == value and value ~= huge and value ~= -huge }
    end

    local function noiseCallback(vm: any, args: any): { any }
        local x = checkNumber(vm, args, 1, "noise")
        local y = 0
        local z = 0
        if args[2] ~= nil then
            y = checkNumber(vm, args, 2, "noise")
        end
        if args[3] ~= nil then
            z = checkNumber(vm, args, 3, "noise")
        end
        return { n = 1, [1] = libm.noise(x, y, z) }
    end

    local function randomCallback(vm: any, args: any): { any }
        if args.n == 0 then
            local low = rng.next()
            local high = rng.next()
            return { n = 1, [1] = (high * TWO32 + low) / TWO64 }
        elseif args.n == 1 then
            local upper = checkInteger(vm, args, 1, "random")
            if upper < 1 then
                vm.raiseLibrary(errors.invalidArgument(1, "random", "interval is empty"))
            end
            return { n = 1, [1] = 1 + rng.mulHigh(upper, rng.next()) }
        elseif args.n == 2 then
            local lower = checkInteger(vm, args, 1, "random")
            local upper = checkInteger(vm, args, 2, "random")
            if lower > upper then
                vm.raiseLibrary(errors.invalidArgument(2, "random", "interval is empty"))
            end
            local span = (upper - lower) % TWO32
            if span >= UINT_MAX then
                vm.raiseLibrary(errors.invalidArgument(2, "random", "interval is too large"))
            end
            return { n = 1, [1] = lower + rng.mulHigh(span + 1, rng.next()) }
        end
        vm.raiseLibrary("wrong number of arguments")
    end

    local function randomseedCallback(vm: any, args: any): { any }
        rng.seed(checkInteger(vm, args, 1, "randomseed"))
        return { n = 0 }
    end

    return {
        abs = unary("abs"),
        acos = unary("acos"),
        asin = unary("asin"),
        atan = unary("atan"),
        atan2 = binary("atan2"),
        ceil = unary("ceil"),
        clamp = clampCallback,
        cos = unary("cos"),
        cosh = unary("cosh"),
        deg = unary("deg"),
        e = 2.71828182845904523536,
        exp = unary("exp"),
        floor = unary("floor"),
        fmod = binary("fmod"),
        frexp = frexpCallback,
        huge = huge,
        isfinite = isfiniteCallback,
        isinf = isinfCallback,
        isnan = isnanCallback,
        ldexp = ldexpCallback,
        lerp = lerpCallback,
        log = logCallback,
        log10 = unary("log10"),
        map = mapCallback,
        max = maxCallback,
        min = minCallback,
        modf = modfCallback,
        nan = 0 / 0,
        noise = noiseCallback,
        phi = 1.61803398874989484820,
        pi = 3.14159265358979323846,
        pow = binary("pow"),
        rad = unary("rad"),
        random = randomCallback,
        randomseed = randomseedCallback,
        round = unary("round"),
        sign = signCallback,
        sin = unary("sin"),
        sinh = unary("sinh"),
        sqrt = unary("sqrt"),
        sqrt2 = 1.41421356237309504880,
        tan = unary("tan"),
        tanh = unary("tanh"),
        tau = 6.28318530717958647692,
    }
end

return mathlib
