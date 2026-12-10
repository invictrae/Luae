-- The O2 fold cases: every builtin whose result is a literal for constant arguments.
local builtinfold = {}

local function cbool(value: boolean): any
    return { kind = "boolean", value = value }
end

local function cnum(value: number): any
    return { kind = "number", value = value }
end

local function cstring(value: string): any
    return { kind = "string", value = value }
end

local function truncate(value: number): number
    return if value >= 0 then math.floor(value) else math.ceil(value)
end

local function uint32(value: number): number
    return bit32.band(value)
end

local function numberConstant(constant: any): number?
    if constant ~= nil and constant.kind == "number" then
        return constant.value
    end
    return nil
end

local function stringConstant(constant: any): string?
    if constant ~= nil and constant.kind == "string" then
        return constant.value
    end
    return nil
end

local function round(value: number): number
    local rounded = if value >= 0 then math.floor(value) else math.ceil(value)
    if math.abs(value - rounded) >= 0.5 then
        rounded += if value >= 0 then 1 else -1
    end
    return rounded
end

local function isnan(value: number): boolean
    return value ~= value
end

local function isinf(value: number): boolean
    return value == math.huge or value == -math.huge
end

local function isfinite(value: number): boolean
    return value == value and value ~= math.huge and value ~= -math.huge
end

local FOLDABLE = {
    ["math.abs"] = true,
    ["math.acos"] = true,
    ["math.asin"] = true,
    ["math.atan2"] = true,
    ["math.atan"] = true,
    ["math.ceil"] = true,
    ["math.cosh"] = true,
    ["math.cos"] = true,
    ["math.deg"] = true,
    ["math.exp"] = true,
    ["math.floor"] = true,
    ["math.fmod"] = true,
    ["math.ldexp"] = true,
    ["math.log10"] = true,
    ["math.log"] = true,
    ["math.max"] = true,
    ["math.min"] = true,
    ["math.pow"] = true,
    ["math.rad"] = true,
    ["math.sinh"] = true,
    ["math.sin"] = true,
    ["math.sqrt"] = true,
    ["math.tanh"] = true,
    ["math.tan"] = true,
    ["math.clamp"] = true,
    ["math.sign"] = true,
    ["math.round"] = true,
    ["math.lerp"] = true,
    ["math.isnan"] = true,
    ["math.isinf"] = true,
    ["math.isfinite"] = true,
    ["bit32.arshift"] = true,
    ["bit32.band"] = true,
    ["bit32.bnot"] = true,
    ["bit32.bor"] = true,
    ["bit32.bxor"] = true,
    ["bit32.btest"] = true,
    ["bit32.extract"] = true,
    ["bit32.lrotate"] = true,
    ["bit32.lshift"] = true,
    ["bit32.replace"] = true,
    ["bit32.rrotate"] = true,
    ["bit32.rshift"] = true,
    ["string.byte"] = true,
    ["string.char"] = true,
    ["string.len"] = true,
    ["string.sub"] = true,
    type = true,
    typeof = true,
}

local MATH_CONSTANTS = {
    pi = math.pi,
    huge = math.huge,
    nan = 0 / 0,
    e = 2.71828182845904523536,
    phi = 1.61803398874989484820,
    sqrt2 = 1.41421356237309504880,
    tau = 6.28318530717958647692,
}

function builtinfold.isFoldable(owner: string?, method: string): boolean
    local key = if owner == nil then method else owner .. "." .. method
    return FOLDABLE[key] == true
end

function builtinfold.mathConstant(name: string): any?
    local value = MATH_CONSTANTS[name]
    if value == nil then
        return nil
    end
    return cnum(value)
end

local function foldMath(method: string, args: { any }): any?
    local count = #args
    local first = numberConstant(args[1])
    if first == nil then
        return nil
    end
    if count == 1 then
        if method == "max" or method == "min" then
            return cnum(first)
        end
        if method == "abs" then
            return cnum(math.abs(first))
        elseif method == "acos" then
            return cnum(math.acos(first))
        elseif method == "asin" then
            return cnum(math.asin(first))
        elseif method == "atan" then
            return cnum(math.atan(first))
        elseif method == "ceil" then
            return cnum(math.ceil(first))
        elseif method == "cosh" then
            return cnum(math.cosh(first))
        elseif method == "cos" then
            return cnum(math.cos(first))
        elseif method == "deg" then
            return cnum(first / (math.pi / 180))
        elseif method == "exp" then
            return cnum(math.exp(first))
        elseif method == "floor" then
            return cnum(math.floor(first))
        elseif method == "log10" then
            return cnum(math.log10(first))
        elseif method == "log" then
            return cnum(math.log(first))
        elseif method == "rad" then
            return cnum(first * (math.pi / 180))
        elseif method == "sinh" then
            return cnum(math.sinh(first))
        elseif method == "sin" then
            return cnum(math.sin(first))
        elseif method == "sqrt" then
            return cnum(math.sqrt(first))
        elseif method == "tanh" then
            return cnum(math.tanh(first))
        elseif method == "tan" then
            return cnum(math.tan(first))
        elseif method == "sign" then
            return cnum(if first > 0 then 1 elseif first < 0 then -1 else 0)
        elseif method == "round" then
            return cnum(round(first))
        elseif method == "isnan" then
            return cbool(isnan(first))
        elseif method == "isinf" then
            return cbool(isinf(first))
        elseif method == "isfinite" then
            return cbool(isfinite(first))
        end
        return nil
    end
    if method == "atan2" and count == 2 then
        local second = numberConstant(args[2])
        if second ~= nil then
            return cnum(math.atan2(first, second))
        end
    elseif method == "fmod" and count == 2 then
        local second = numberConstant(args[2])
        if second ~= nil then
            return cnum(math.fmod(first, second))
        end
    elseif method == "ldexp" and count == 2 then
        local second = numberConstant(args[2])
        if second ~= nil then
            return cnum(math.ldexp(first, truncate(second)))
        end
    elseif method == "log" and count == 2 then
        local second = numberConstant(args[2])
        if second ~= nil then
            if second == 2 then
                return cnum(math.log(first, 2))
            elseif second == 10 then
                return cnum(math.log10(first))
            end
            return cnum(math.log(first) / math.log(second))
        end
    elseif method == "pow" and count == 2 then
        local second = numberConstant(args[2])
        if second ~= nil then
            return cnum(first ^ second)
        end
    elseif method == "max" or method == "min" then
        local result = first
        for index = 2, count do
            local value = numberConstant(args[index])
            if value == nil then
                return nil
            end
            if (method == "max" and value > result) or (method == "min" and value < result) then
                result = value
            end
        end
        return cnum(result)
    elseif method == "clamp" and count == 3 then
        local minimum = numberConstant(args[2])
        local maximum = numberConstant(args[3])
        if minimum ~= nil and maximum ~= nil and minimum <= maximum then
            local value = first
            if value < minimum then
                value = minimum
            end
            if value > maximum then
                value = maximum
            end
            return cnum(value)
        end
    elseif method == "lerp" and count == 3 then
        local second = numberConstant(args[2])
        local third = numberConstant(args[3])
        if second ~= nil and third ~= nil then
            if third == 1 then
                return cnum(second)
            end
            return cnum(first + (second - first) * third)
        end
    end
    return nil
end

local function foldBit32(method: string, args: { any }): any?
    local count = #args
    local first = numberConstant(args[1])
    if first == nil then
        return nil
    end
    if method == "bnot" and count == 1 then
        return cnum(bit32.bnot(first))
    end
    if method == "arshift" and count == 2 then
        local second = numberConstant(args[2])
        if second ~= nil then
            local shift = truncate(second)
            if shift >= 0 and shift < 32 then
                return cnum(bit32.arshift(first, shift))
            end
        end
        return nil
    end
    if (method == "lshift" or method == "rshift") and count == 2 then
        local second = numberConstant(args[2])
        if second ~= nil then
            local shift = truncate(second)
            if shift >= 0 and shift < 32 then
                return cnum(if method == "lshift" then bit32.lshift(first, shift) else bit32.rshift(first, shift))
            end
        end
        return nil
    end
    if method == "lrotate" and count == 2 then
        local second = numberConstant(args[2])
        if second ~= nil then
            return cnum(bit32.lrotate(first, bit32.band(truncate(second), 31)))
        end
        return nil
    end
    if method == "rrotate" and count == 2 then
        local second = numberConstant(args[2])
        if second ~= nil then
            return cnum(bit32.rrotate(first, bit32.band(truncate(second), 31)))
        end
        return nil
    end
    if method == "extract" or method == "replace" then
        local source = uint32(first)
        local value
        local field
        local width = 1
        if method == "extract" then
            if count < 2 then
                return nil
            end
            field = numberConstant(args[2])
            if count >= 3 then
                width = numberConstant(args[3])
            end
        else
            if count < 3 then
                return nil
            end
            local supplied = numberConstant(args[2])
            if supplied == nil then
                return nil
            end
            value = uint32(supplied)
            field = numberConstant(args[3])
            if count >= 4 then
                width = numberConstant(args[4])
            end
        end
        if field == nil or width == nil then
            return nil
        end
        local index = truncate(field)
        width = truncate(width)
        if index < 0 or width <= 0 or index + width > 32 then
            return nil
        end
        local mask = bit32.bnot(bit32.lshift(0xfffffffe, width - 1))
        if method == "extract" then
            return cnum(bit32.band(bit32.rshift(source, index), mask))
        end
        local shifted = bit32.lshift(bit32.band(value, mask), index)
        return cnum(bit32.bor(bit32.band(source, bit32.bnot(bit32.lshift(mask, index))), shifted))
    end
    local result = first
    for index = 2, count do
        local value = numberConstant(args[index])
        if value == nil then
            return nil
        end
        if method == "band" or method == "btest" then
            result = bit32.band(result, value)
        elseif method == "bor" then
            result = bit32.bor(result, value)
        elseif method == "bxor" then
            result = bit32.bxor(result, value)
        else
            return nil
        end
    end
    if method == "btest" then
        return cbool(bit32.band(result) ~= 0)
    end
    if method == "band" or method == "bor" or method == "bxor" then
        return cnum(uint32(result))
    end
    return nil
end

local function foldString(method: string, args: { any }): any?
    local count = #args
    if method == "char" then
        if count >= 128 then
            return nil
        end
        local bytes = table.create(count)
        for index = 1, count do
            local value = numberConstant(args[index])
            if value == nil or value % 1 ~= 0 or value < 0 or value > 255 then
                return nil
            end
            bytes[index] = string.char(value)
        end
        return cstring(table.concat(bytes))
    end
    local text = stringConstant(args[1])
    if text == nil then
        return nil
    end
    if method == "len" and count == 1 then
        return cnum(#text)
    end
    if method == "byte" then
        if count == 1 then
            if #text > 0 then
                return cnum(string.byte(text, 1))
            end
            return nil
        end
        if count == 2 then
            local position = numberConstant(args[2])
            if position ~= nil then
                local index = truncate(position)
                if index > 0 and index <= #text then
                    return cnum(string.byte(text, index))
                end
            end
        end
        return nil
    end
    if method == "sub" and count >= 2 then
        local startValue = numberConstant(args[2])
        if startValue == nil then
            return nil
        end
        local endValue = #text
        if count >= 3 then
            local supplied = numberConstant(args[3])
            if supplied == nil then
                return nil
            end
            endValue = truncate(supplied)
        end
        local start = truncate(startValue)
        if start < 0 then
            start += #text + 1
        end
        if endValue < 0 then
            endValue += #text + 1
        end
        if endValue < 1 then
            return cstring("")
        end
        start = math.max(start, 1)
        endValue = math.min(endValue, #text)
        if start <= endValue then
            return cstring(string.sub(text, start, endValue))
        end
        return cstring("")
    end
    return nil
end

local function foldType(args: { any }): any?
    if #args ~= 1 or args[1].kind == "table" then
        return nil
    end
    local kind = args[1].kind
    if kind == "nil" then
        return cstring("nil")
    elseif kind == "boolean" then
        return cstring("boolean")
    elseif kind == "number" then
        return cstring("number")
    elseif kind == "string" then
        return cstring("string")
    end
    return nil
end

function builtinfold.fold(owner: string?, method: string, args: { any }): any?
    if not builtinfold.isFoldable(owner, method) then
        return nil
    end
    if owner == "math" then
        return foldMath(method, args)
    elseif owner == "bit32" then
        return foldBit32(method, args)
    elseif owner == "string" then
        return foldString(method, args)
    end
    return foldType(args)
end

return builtinfold
