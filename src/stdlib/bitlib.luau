-- bit32 ported from lbitlib.cpp over the adapter's bit primitives.
local errors = require("../errors")

local bitlib = {}

local INT_MAX = 2147483647
local INT_MIN = -2147483648
local TWO32 = 4294967296
local TWO63 = 9223372036854775808
local ALLONES = 4294967295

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

local function toUnsigned(value: number): number
    if value ~= value or value >= TWO63 or value < -TWO63 then
        return 0
    end
    if value >= 0 then
        value = math.floor(value)
    else
        value = math.ceil(value)
    end
    return value % TWO32
end

local function checkUnsigned(vm: any, args: any, index: number, name: string): number
    return toUnsigned(checkNumber(vm, args, index, name))
end

local function maskOf(width: number): number
    if width >= 32 then
        return ALLONES
    end
    return 2 ^ width - 1
end

function bitlib.create(adapter: any): any
    local bits = adapter.bit

    local function shift(value: number, count: number): number
        if count < 0 then
            count = -count
            value = value % TWO32
            if count >= 32 then
                return 0
            end
            return math.floor(value / 2 ^ count)
        end
        if count >= 32 then
            return 0
        end
        return bits.lshift(value, count)
    end

    local function andAll(args: any): number
        local result = ALLONES
        for index = 1, args.n do
            result = bits.band(result, args[index])
        end
        return result
    end

    local function bandCallback(vm: any, args: any): { any }
        local values = { n = args.n }
        for index = 1, args.n do
            values[index] = checkUnsigned(vm, args, index, "band")
        end
        return { n = 1, [1] = andAll(values) }
    end

    local function btestCallback(vm: any, args: any): { any }
        local values = { n = args.n }
        for index = 1, args.n do
            values[index] = checkUnsigned(vm, args, index, "btest")
        end
        return { n = 1, [1] = andAll(values) ~= 0 }
    end

    local function borCallback(vm: any, args: any): { any }
        local result = 0
        for index = 1, args.n do
            result = bits.bor(result, checkUnsigned(vm, args, index, "bor"))
        end
        return { n = 1, [1] = result }
    end

    local function bxorCallback(vm: any, args: any): { any }
        local result = 0
        for index = 1, args.n do
            result = bits.bxor(result, checkUnsigned(vm, args, index, "bxor"))
        end
        return { n = 1, [1] = result }
    end

    local function bnotCallback(vm: any, args: any): { any }
        return { n = 1, [1] = bits.bnot(checkUnsigned(vm, args, 1, "bnot")) }
    end

    local function lshiftCallback(vm: any, args: any): { any }
        local value = checkUnsigned(vm, args, 1, "lshift")
        local count = checkInteger(vm, args, 2, "lshift")
        return { n = 1, [1] = shift(value, count) }
    end

    local function rshiftCallback(vm: any, args: any): { any }
        local value = checkUnsigned(vm, args, 1, "rshift")
        local count = -checkInteger(vm, args, 2, "rshift")
        return { n = 1, [1] = shift(value, count) }
    end

    local function arshiftCallback(vm: any, args: any): { any }
        local value = checkUnsigned(vm, args, 1, "arshift")
        local count = checkInteger(vm, args, 2, "arshift")
        if count < 0 or bits.band(value, 0x80000000) == 0 then
            return { n = 1, [1] = shift(value, -count) }
        end
        if count >= 32 then
            return { n = 1, [1] = ALLONES }
        end
        return { n = 1, [1] = bits.bor(bits.rshift(value, count), bits.bnot(bits.rshift(ALLONES, count))) }
    end

    local function rotate(value: number, count: number): number
        count = count % 32
        value = value % TWO32
        if count == 0 then
            return value
        end
        return bits.lrotate(value, count)
    end

    local function lrotateCallback(vm: any, args: any): { any }
        local value = checkUnsigned(vm, args, 1, "lrotate")
        local count = checkInteger(vm, args, 2, "lrotate")
        return { n = 1, [1] = rotate(value, count) }
    end

    local function rrotateCallback(vm: any, args: any): { any }
        local value = checkUnsigned(vm, args, 1, "rrotate")
        local count = -checkInteger(vm, args, 2, "rrotate")
        return { n = 1, [1] = rotate(value, count) }
    end

    local function fieldArgs(vm: any, args: any, first: number, name: string): (number, number)
        local field = checkInteger(vm, args, first, name)
        local width = 1
        if args[first + 1] ~= nil then
            width = checkInteger(vm, args, first + 1, name)
        end
        if field < 0 then
            vm.raiseLibrary(errors.invalidArgument(first, name, "field cannot be negative"))
        end
        if width <= 0 then
            vm.raiseLibrary(errors.invalidArgument(first + 1, name, "width must be positive"))
        end
        if field + width > 32 then
            vm.raiseLibrary("trying to access non-existent bits")
        end
        return field, width
    end

    local function extractCallback(vm: any, args: any): { any }
        local value = checkUnsigned(vm, args, 1, "extract")
        local field, width = fieldArgs(vm, args, 2, "extract")
        return { n = 1, [1] = bits.band(bits.rshift(value, field), maskOf(width)) }
    end

    local function replaceCallback(vm: any, args: any): { any }
        local value = checkUnsigned(vm, args, 1, "replace")
        local replacement = checkUnsigned(vm, args, 2, "replace")
        local field, width = fieldArgs(vm, args, 3, "replace")
        local mask = maskOf(width)
        local cleared = bits.band(value, bits.bnot(bits.lshift(mask, field)))
        return { n = 1, [1] = bits.bor(cleared, bits.lshift(bits.band(replacement, mask), field)) }
    end

    local function countlzCallback(vm: any, args: any): { any }
        local value = checkUnsigned(vm, args, 1, "countlz")
        local result = 32
        for index = 0, 31 do
            if bits.band(value, bits.lshift(1, 31 - index)) ~= 0 then
                result = index
                break
            end
        end
        return { n = 1, [1] = result }
    end

    local function countrzCallback(vm: any, args: any): { any }
        local value = checkUnsigned(vm, args, 1, "countrz")
        local result = 32
        for index = 0, 31 do
            if bits.band(value, bits.lshift(1, index)) ~= 0 then
                result = index
                break
            end
        end
        return { n = 1, [1] = result }
    end

    local function byteswapCallback(vm: any, args: any): { any }
        return { n = 1, [1] = bits.byteswap(checkUnsigned(vm, args, 1, "byteswap")) }
    end

    return {
        arshift = arshiftCallback,
        band = bandCallback,
        bnot = bnotCallback,
        bor = borCallback,
        btest = btestCallback,
        bxor = bxorCallback,
        byteswap = byteswapCallback,
        countlz = countlzCallback,
        countrz = countrzCallback,
        extract = extractCallback,
        lrotate = lrotateCallback,
        lshift = lshiftCallback,
        replace = replaceCallback,
        rrotate = rrotateCallback,
        rshift = rshiftCallback,
    }
end

return bitlib
