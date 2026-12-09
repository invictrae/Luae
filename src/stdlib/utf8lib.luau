-- utf8, ported from lutf8lib.cpp onto the host's string byte floor
local errors = require("../errors")

local utf8lib = {}

local MAXUNICODE = 0x10FFFF
local MAX_CSTACK = 8000
local INT_MAX = 2147483647
local INT_MIN = -2147483648
-- overlong thresholds indexed by number of continuation bytes
local LIMITS = { 0xFF, 0x7F, 0x7FF, 0xFFFF }
local CHARPATTERN = "[\0-\127\194-\244][\128-\191]*"

local function toInteger(value: number): number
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

local function posrelat(position: number, length: number): number
    if position >= 0 then
        return position
    end
    if -position > length then
        return 0
    end
    return length + position + 1
end

function utf8lib.create(adapter: any, state: any): any
    local byte = adapter.string.byte
    local char = adapter.string.char

    local function checkString(vm: any, args: any, index: number, name: string): string
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "string"))
        end
        local value = args[index]
        if type(value) == "string" then
            return value
        end
        if type(value) == "number" then
            return adapter.number.tostring(value)
        end
        vm.raiseLibrary(errors.invalidArgumentType(index, name, "string", vm.typeName(value)))
    end

    local function checkInteger(vm: any, args: any, index: number, name: string): number
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "number"))
        end
        local value = tonumber(args[index])
        if value == nil then
            vm.raiseLibrary(errors.invalidArgumentType(index, name, "number", vm.typeName(args[index])))
        end
        return toInteger(value)
    end

    local function optInteger(vm: any, args: any, index: number, name: string, default: number): number
        if args.n < index or args[index] == nil then
            return default
        end
        return checkInteger(vm, args, index, name)
    end

    local function byteAt(subject: string, position: number): number
        return byte(subject, position) or 0
    end

    local function isCont(value: number): boolean
        return value >= 0x80 and value < 0xC0
    end

    local function decode(subject: string, position: number): (number?, number?)
        local first = byteAt(subject, position)
        if first < 0x80 then
            return position + 1, first
        end
        local count = 0
        local result = 0
        local current = first
        while current % 128 >= 0x40 do
            count += 1
            local continuation = byteAt(subject, position + count)
            if not isCont(continuation) then
                return nil
            end
            result = result * 64 + continuation % 64
            current = current * 2 % 256
        end
        result += current % 128 * 2 ^ (count * 5)
        if count > 3 or result > MAXUNICODE or result <= LIMITS[count + 1] then
            return nil
        end
        if result >= 0xD800 and result <= 0xDFFF then
            return nil
        end
        return position + count + 1, result
    end

    local function encode(code: number): string
        if code < 0x80 then
            return char(code)
        end
        local bytes = {}
        local count = 0
        local maximum = 0x3F
        while true do
            count += 1
            bytes[count] = 0x80 + code % 64
            code = math.floor(code / 64)
            maximum = math.floor(maximum / 2)
            if code <= maximum then
                break
            end
        end
        bytes[count + 1] = (255 - maximum) * 2 % 256 + code
        local parts = {}
        for index = count + 1, 1, -1 do
            parts[#parts + 1] = char(bytes[index])
        end
        return table.concat(parts)
    end

    local function lenCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "len")
        local length = #subject
        local initial = posrelat(optInteger(vm, args, 2, "len", 1), length)
        local final = posrelat(optInteger(vm, args, 3, "len", -1), length)
        if not (1 <= initial and initial - 1 <= length) then
            vm.raiseLibrary(errors.invalidArgument(2, "len", "initial position out of string"))
        end
        initial -= 1
        final -= 1
        if not (final < length) then
            vm.raiseLibrary(errors.invalidArgument(3, "len", "final position out of string"))
        end
        local count = 0
        while initial <= final do
            local nextPosition = decode(subject, initial + 1)
            if nextPosition == nil then
                return { n = 2, [1] = nil, [2] = initial + 1 }
            end
            initial = nextPosition - 1
            count += 1
        end
        return { n = 1, [1] = count }
    end

    local function codepointCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "codepoint")
        local length = #subject
        local initial = posrelat(optInteger(vm, args, 2, "codepoint", 1), length)
        local final = posrelat(optInteger(vm, args, 3, "codepoint", initial), length)
        if initial < 1 then
            vm.raiseLibrary(errors.invalidArgument(2, "codepoint", "out of range"))
        end
        if final > length then
            vm.raiseLibrary(errors.invalidArgument(3, "codepoint", "out of range"))
        end
        if initial > final then
            return { n = 0 }
        end
        if final - initial >= INT_MAX then
            vm.raiseLibrary("string slice too long")
        end
        local count = final - initial + 1
        if count > MAX_CSTACK or count + args.n > MAX_CSTACK then
            vm.raiseLibrary("stack overflow (string slice too long)")
        end
        local results = { n = 0 }
        local position = initial
        while position <= final do
            local nextPosition, code = decode(subject, position)
            if nextPosition == nil then
                vm.raiseLibrary("invalid UTF-8 code")
            end
            results.n += 1
            results[results.n] = code
            position = nextPosition
        end
        return results
    end

    local function charCallback(vm: any, args: any): { any }
        local parts = {}
        for index = 1, args.n do
            local code = checkInteger(vm, args, index, "char")
            if code < 0 or code > MAXUNICODE then
                vm.raiseLibrary(errors.invalidArgument(index, "char", "value out of range"))
            end
            parts[#parts + 1] = encode(code)
        end
        return { n = 1, [1] = table.concat(parts) }
    end

    local function offsetCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "offset")
        local length = #subject
        local count = checkInteger(vm, args, 2, "offset")
        local default = if count >= 0 then 1 else length + 1
        local position = posrelat(optInteger(vm, args, 3, "offset", default), length)
        if not (1 <= position and position - 1 <= length) then
            vm.raiseLibrary(errors.invalidArgument(3, "offset", "position out of range"))
        end
        position -= 1
        if count == 0 then
            while position > 0 and isCont(byteAt(subject, position + 1)) do
                position -= 1
            end
        else
            if isCont(byteAt(subject, position + 1)) then
                vm.raiseLibrary("initial position is a continuation byte")
            end
            if count < 0 then
                while count < 0 and position > 0 do
                    repeat
                        position -= 1
                    until not (position > 0 and isCont(byteAt(subject, position + 1)))
                    count += 1
                end
            else
                count -= 1
                while count > 0 and position < length do
                    repeat
                        position += 1
                    until not isCont(byteAt(subject, position + 1))
                    count -= 1
                end
            end
        end
        if count == 0 then
            return { n = 1, [1] = position + 1 }
        end
        return { n = 1 }
    end

    local function codesCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "codes")
        local iterator = function(context: any, iteratorArgs: any): { any }
            local text
            if iteratorArgs.n < 1 then
                context.raiseLibrary(errors.missingArgumentExpectedUnnamed(1, "string"))
            end
            local value = iteratorArgs[1]
            if type(value) == "string" then
                text = value
            elseif type(value) == "number" then
                text = adapter.number.tostring(value)
            else
                context.raiseLibrary(errors.invalidArgumentTypeUnnamed(1, "string", context.typeName(value)))
            end
            local index = 0
            if iteratorArgs.n >= 2 and tonumber(iteratorArgs[2]) ~= nil then
                index = toInteger(tonumber(iteratorArgs[2]))
            end
            index -= 1
            local length = #text
            if index < 0 then
                index = 0
            elseif index < length then
                index += 1
                while isCont(byteAt(text, index + 1)) do
                    index += 1
                end
            end
            if index >= length then
                return { n = 0 }
            end
            local nextPosition, code = decode(text, index + 1)
            if nextPosition == nil or isCont(byteAt(text, nextPosition)) then
                context.raiseLibrary("invalid UTF-8 code")
            end
            return { n = 2, [1] = index + 1, [2] = code }
        end
        state.builtinNames[iterator] = ""
        return { n = 3, [1] = iterator, [2] = subject, [3] = 0 }
    end

    return {
        char = charCallback,
        charpattern = CHARPATTERN,
        codepoint = codepointCallback,
        codes = codesCallback,
        len = lenCallback,
        offset = offsetCallback,
    }
end

return utf8lib
