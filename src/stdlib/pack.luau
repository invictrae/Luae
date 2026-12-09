-- string.pack, string.unpack and string.packsize, ported from lstrlib.cpp over the host primitive floor.
local errors = require("../errors")

local pack = {}

local MAXINTSIZE = 16
local MAXALIGN = 8
local MAXSSIZE = 1073741824
local MAX_CSTACK = 8000
local INT_MAX = 2147483647
local SZINT = 8
local TWO32 = 4294967296
local LLONG_MIN = -9223372036854775808
local LLONG_LIMIT = 9223372036854775808
local TOO_BIG = "memory allocation error: string too big (exceeds maximum of 1073741824 bytes)"

-- Option kinds returned by getOption.
local INT = 1
local UINT = 2
local FLOAT = 3
local CHAR = 4
local STRING = 5
local ZSTR = 6
local PADDING = 7
local PADDALIGN = 8
local NOP = 9

local NATIVE_LITTLE: boolean? = nil

local function nativeLittle(adapter: any): boolean
    if NATIVE_LITTLE == nil then
        local probe = adapter.buffer.create(2)
        adapter.buffer.writeu16(probe, 0, 1)
        NATIVE_LITTLE = adapter.buffer.readu8(probe, 0) == 1
    end
    return NATIVE_LITTLE
end

local function createHeader(adapter: any, name: string): any
    local native = nativeLittle(adapter)
    return {
        byte = adapter.string.byte,
        native = native,
        little = native,
        maxalign = 1,
        name = name,
    }
end

local function checkString(vm: any, args: any, index: number, name: string): string
    if args.n < index then
        vm.raiseLibrary(errors.missingArgumentExpected(index, name, "string"))
    end
    local value = args[index]
    if type(value) == "string" then
        return value
    end
    if type(value) == "number" then
        return vm.adapter.number.tostring(value)
    end
    vm.raiseLibrary(errors.invalidArgumentType(index, name, "string", vm.typeName(value)))
end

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
        return -2147483648
    end
    if value >= 0 then
        value = math.floor(value)
    else
        value = math.ceil(value)
    end
    if value < -2147483648 or value > INT_MAX then
        return -2147483648
    end
    return value
end

-- The C cast truncates toward zero, and out-of-range or NaN doubles become LLONG_MIN on x64.
local function toCInteger(value: number): number
    if value ~= value or value >= LLONG_LIMIT or value < LLONG_MIN then
        return LLONG_MIN
    end
    if value >= 0 then
        return math.floor(value)
    end
    return math.ceil(value)
end

local function splitInteger(value: number): (number, number)
    local high = math.floor(value / TWO32)
    local low = value - high * TWO32
    if high < 0 then
        high += TWO32
    end
    if low < 0 then
        low += TWO32
    end
    return high, low
end

local function integerBytes(adapter: any, value: number, size: number, little: boolean, negative: boolean): string
    local high, low = splitInteger(value)
    local bytes = {}
    local remaining = low
    for index = 1, 4 do
        bytes[index] = remaining % 256
        remaining = math.floor(remaining / 256)
    end
    remaining = high
    for index = 5, 8 do
        bytes[index] = remaining % 256
        remaining = math.floor(remaining / 256)
    end
    for index = 9, size do
        bytes[index] = if negative then 255 else 0
    end
    local text = adapter.string.char(table.unpack(bytes, 1, size))
    if not little then
        text = adapter.string.reverse(text)
    end
    return text
end

local function floatBytes(adapter: any, value: number, size: number, little: boolean, native: boolean): string
    local scratch = adapter.buffer.create(8)
    if size == 4 then
        adapter.buffer.writef32(scratch, 0, value)
    else
        adapter.buffer.writef64(scratch, 0, value)
    end
    local text = adapter.buffer.readstring(scratch, 0, size)
    if little ~= native then
        text = adapter.string.reverse(text)
    end
    return text
end

local function readFloat(
    adapter: any,
    data: string,
    offset: number,
    size: number,
    little: boolean,
    native: boolean
): number
    local bytes = adapter.string.sub(data, offset + 1, offset + size)
    if little ~= native then
        bytes = adapter.string.reverse(bytes)
    end
    local scratch = adapter.buffer.create(8)
    adapter.buffer.writestring(scratch, 0, bytes)
    if size == 4 then
        return adapter.buffer.readf32(scratch, 0)
    end
    return adapter.buffer.readf64(scratch, 0)
end

-- Reads `size` bytes as an integer and converts the exact 64-bit result to double once, as the C cast does.
local function unpackInteger(
    vm: any,
    adapter: any,
    data: string,
    offset: number,
    size: number,
    little: boolean,
    signed: boolean
): number
    local limit = if size <= SZINT then size else SZINT
    local low = 0
    local high = 0
    for index = 0, limit - 1 do
        local fieldIndex = if little then index + 1 else size - index
        local byte = adapter.string.byte(data, offset + fieldIndex)
        if index < 4 then
            low += byte * 2 ^ (8 * index)
        else
            high += byte * 2 ^ (8 * (index - 4))
        end
    end
    if size > SZINT then
        local mask = if signed and high >= 2147483648 then 255 else 0
        for index = limit, size - 1 do
            local fieldIndex = if little then index + 1 else size - index
            if adapter.string.byte(data, offset + fieldIndex) ~= mask then
                vm.raiseLibrary(string.format("%d-byte integer does not fit into Lua Integer", size))
            end
        end
    elseif signed then
        local top = adapter.string.byte(data, offset + (if little then size else 1))
        if top >= 128 then
            if size < 4 then
                low += TWO32 - 2 ^ (8 * size)
                high = 4294967295
            elseif size == 4 then
                high = 4294967295
            else
                high += TWO32 - 2 ^ (8 * (size - 4))
            end
        end
    end
    local sign = if signed and high >= 2147483648 then high - TWO32 else high
    return sign * TWO32 + low
end

local function isDigit(byte: number?): boolean
    return byte ~= nil and byte >= 48 and byte <= 57
end

-- Upstream scans a C string, so the first NUL byte ends the format.
local function scanLength(adapter: any, fmt: string): number
    local zero = adapter.string.find(fmt, "\0", 1, true)
    return if zero == nil then #fmt else zero - 1
end

local function getNum(vm: any, header: any, fmt: string, position: number, default: number): (number, number)
    if not isDigit(header.byte(fmt, position)) then
        return default, position
    end
    local value = 0
    repeat
        value = value * 10 + header.byte(fmt, position) - 48
        position += 1
    until not (isDigit(header.byte(fmt, position)) and value <= math.floor((INT_MAX - 9) / 10))
    if value > MAXSSIZE or isDigit(header.byte(fmt, position)) then
        vm.raiseLibrary("size specifier is too large")
    end
    return value, position
end

local function getNumLimit(vm: any, header: any, fmt: string, position: number, default: number): (number, number)
    local value
    value, position = getNum(vm, header, fmt, position, default)
    if value > MAXINTSIZE or value <= 0 then
        vm.raiseLibrary(string.format("integral size (%d) out of limits [1,%d]", value, MAXINTSIZE))
    end
    return value, position
end

local function getOption(vm: any, header: any, fmt: string, position: number): (number, number, number)
    local opt = header.byte(fmt, position)
    position += 1
    if opt == 98 then
        return INT, 1, position
    elseif opt == 66 then
        return UINT, 1, position
    elseif opt == 104 then
        return INT, 2, position
    elseif opt == 72 then
        return UINT, 2, position
    elseif opt == 108 then
        return INT, 8, position
    elseif opt == 76 then
        return UINT, 8, position
    elseif opt == 106 then
        return INT, 4, position
    elseif opt == 74 then
        return UINT, 4, position
    elseif opt == 84 then
        return UINT, 4, position
    elseif opt == 102 then
        return FLOAT, 4, position
    elseif opt == 100 then
        return FLOAT, 8, position
    elseif opt == 110 then
        return FLOAT, 8, position
    elseif opt == 105 then
        local size
        size, position = getNumLimit(vm, header, fmt, position, 4)
        return INT, size, position
    elseif opt == 73 then
        local size
        size, position = getNumLimit(vm, header, fmt, position, 4)
        return UINT, size, position
    elseif opt == 115 then
        local size
        size, position = getNumLimit(vm, header, fmt, position, 4)
        return STRING, size, position
    elseif opt == 99 then
        local size
        size, position = getNum(vm, header, fmt, position, -1)
        if size == -1 then
            vm.raiseLibrary("missing size for format option 'c'")
        end
        return CHAR, size, position
    elseif opt == 122 then
        return ZSTR, 0, position
    elseif opt == 120 then
        return PADDING, 1, position
    elseif opt == 88 then
        return PADDALIGN, 0, position
    elseif opt == 32 then
        return NOP, 0, position
    elseif opt == 60 then
        header.little = true
    elseif opt == 62 then
        header.little = false
    elseif opt == 61 then
        header.little = header.native
    elseif opt == 33 then
        local align
        align, position = getNumLimit(vm, header, fmt, position, MAXALIGN)
        header.maxalign = align
    else
        vm.raiseLibrary("invalid format option '" .. fmt:sub(position - 1, position - 1) .. "'")
    end
    return NOP, 0, position
end

local function isPowerOfTwo(value: number): boolean
    return value == 1 or value == 2 or value == 4 or value == 8 or value == 16
end

local function getDetails(
    vm: any,
    header: any,
    total: number,
    fmt: string,
    position: number
): (number, number, number, number)
    local kind, size
    kind, size, position = getOption(vm, header, fmt, position)
    local align = size
    if kind == PADDALIGN then
        local nextByte = header.byte(fmt, position)
        if nextByte == nil or nextByte == 0 then
            vm.raiseLibrary(errors.invalidArgument(1, header.name, "invalid next option for option 'X'"))
        end
        local nextKind
        nextKind, align, position = getOption(vm, header, fmt, position)
        if nextKind == CHAR or align == 0 then
            vm.raiseLibrary(errors.invalidArgument(1, header.name, "invalid next option for option 'X'"))
        end
    end
    local ntoalign = 0
    if align > 1 and kind ~= CHAR then
        if align > header.maxalign then
            align = header.maxalign
        end
        if not isPowerOfTwo(align) then
            vm.raiseLibrary(errors.invalidArgument(1, header.name, "format asks for alignment not power of 2"))
        end
        ntoalign = (align - total % align) % align
    end
    return kind, size, ntoalign, position
end

function pack.pack(vm: any, args: any): { any }
    local adapter = vm.adapter
    local fmt = checkString(vm, args, 1, "pack")
    local header = createHeader(adapter, "pack")
    local chunks = {}
    local count = 0
    local total = 0
    local position = 1
    local argument = 1
    local length = scanLength(adapter, fmt)
    while position <= length do
        local kind, size, ntoalign
        kind, size, ntoalign, position = getDetails(vm, header, total, fmt, position)
        total += ntoalign + size
        if total > MAXSSIZE then
            vm.raiseLibrary(TOO_BIG)
        end
        if ntoalign > 0 then
            count += 1
            chunks[count] = adapter.string.rep("\0", ntoalign)
        end
        argument += 1
        if kind == INT then
            local value = toCInteger(checkNumber(vm, args, argument, "pack"))
            if size < SZINT then
                local limit = 2 ^ (size * 8 - 1)
                if not (-limit <= value and value < limit) then
                    vm.raiseLibrary(errors.invalidArgument(argument, "pack", "integer overflow"))
                end
            end
            count += 1
            chunks[count] = integerBytes(adapter, value, size, header.little, value < 0)
        elseif kind == UINT then
            local value = toCInteger(checkNumber(vm, args, argument, "pack"))
            if size < SZINT and (value < 0 or value >= 2 ^ (size * 8)) then
                vm.raiseLibrary(errors.invalidArgument(argument, "pack", "unsigned overflow"))
            end
            count += 1
            chunks[count] = integerBytes(adapter, value, size, header.little, false)
        elseif kind == FLOAT then
            local value = checkNumber(vm, args, argument, "pack")
            count += 1
            chunks[count] = floatBytes(adapter, value, size, header.little, header.native)
        elseif kind == CHAR then
            local value = checkString(vm, args, argument, "pack")
            if #value > size then
                vm.raiseLibrary(errors.invalidArgument(argument, "pack", "string longer than given size"))
            end
            count += 1
            chunks[count] = value
            if #value < size then
                count += 1
                chunks[count] = adapter.string.rep("\0", size - #value)
            end
        elseif kind == STRING then
            local value = checkString(vm, args, argument, "pack")
            local valueLength = #value
            if size < 8 and (valueLength >= 2 ^ (size * 8)) then
                vm.raiseLibrary(errors.invalidArgument(argument, "pack", "string length does not fit in given size"))
            end
            count += 1
            chunks[count] = integerBytes(adapter, valueLength, size, header.little, false)
            count += 1
            chunks[count] = value
            total += valueLength
            if total > MAXSSIZE then
                vm.raiseLibrary(TOO_BIG)
            end
        elseif kind == ZSTR then
            local value = checkString(vm, args, argument, "pack")
            if adapter.string.find(value, "\0", 1, true) ~= nil then
                vm.raiseLibrary(errors.invalidArgument(argument, "pack", "string contains zeros"))
            end
            count += 1
            chunks[count] = value
            count += 1
            chunks[count] = "\0"
            total += #value + 1
            if total > MAXSSIZE then
                vm.raiseLibrary(TOO_BIG)
            end
        elseif kind == PADDING then
            count += 1
            chunks[count] = "\0"
        end
        if kind == PADDING or kind == PADDALIGN or kind == NOP then
            argument -= 1
        end
    end
    return { n = 1, [1] = table.concat(chunks) }
end

function pack.packsize(vm: any, args: any): { any }
    local adapter = vm.adapter
    local fmt = checkString(vm, args, 1, "packsize")
    local header = createHeader(adapter, "packsize")
    local total = 0
    local position = 1
    local length = scanLength(adapter, fmt)
    while position <= length do
        local kind, size, ntoalign
        kind, size, ntoalign, position = getDetails(vm, header, total, fmt, position)
        if kind == STRING or kind == ZSTR then
            vm.raiseLibrary(errors.invalidArgument(1, "packsize", "variable-length format"))
        end
        size += ntoalign
        if total > MAXSSIZE - size then
            vm.raiseLibrary(errors.invalidArgument(1, "packsize", "format result too large"))
        end
        total += size
    end
    return { n = 1, [1] = total }
end

function pack.unpack(vm: any, args: any): { any }
    local adapter = vm.adapter
    local fmt = checkString(vm, args, 1, "unpack")
    local data = checkString(vm, args, 2, "unpack")
    local length = #data
    local position = 1
    if args[3] ~= nil then
        position = checkInteger(vm, args, 3, "unpack")
    end
    if position < 0 then
        position += length + 1
    end
    if position < 0 then
        position = 0
    end
    local cursor = position - 1
    if cursor < 0 then
        cursor = 0
    end
    if cursor > length then
        vm.raiseLibrary(errors.invalidArgument(3, "unpack", "initial position out of string"))
    end
    local native = nativeLittle(adapter)
    local header = createHeader(adapter, "unpack")
    local output = { n = 0 }
    local count = 0
    local formatPosition = 1
    local formatLength = scanLength(adapter, fmt)
    while formatPosition <= formatLength do
        local kind, size, ntoalign
        kind, size, ntoalign, formatPosition = getDetails(vm, header, cursor, fmt, formatPosition)
        if ntoalign + size > length - cursor then
            vm.raiseLibrary(errors.invalidArgument(2, "unpack", "data string too short"))
        end
        cursor += ntoalign
        if args.n + count + 2 > MAX_CSTACK then
            vm.raiseLibrary("stack overflow (too many results)")
        end
        if kind == INT then
            count += 1
            output[count] = unpackInteger(vm, adapter, data, cursor, size, header.little, true)
        elseif kind == UINT then
            count += 1
            output[count] = unpackInteger(vm, adapter, data, cursor, size, header.little, false)
        elseif kind == FLOAT then
            count += 1
            output[count] = readFloat(adapter, data, cursor, size, header.little, native)
        elseif kind == CHAR then
            count += 1
            output[count] = adapter.string.sub(data, cursor + 1, cursor + size)
        elseif kind == STRING then
            local valueLength = unpackInteger(vm, adapter, data, cursor, size, header.little, false)
            if valueLength > length - cursor - size then
                vm.raiseLibrary(errors.invalidArgument(2, "unpack", "data string too short"))
            end
            count += 1
            output[count] = adapter.string.sub(data, cursor + size + 1, cursor + size + valueLength)
            cursor += valueLength
        elseif kind == ZSTR then
            local zero = adapter.string.find(data, "\0", cursor + 1, true)
            if zero == nil then
                vm.raiseLibrary(errors.invalidArgument(2, "unpack", "unfinished string for format 'z'"))
            end
            local valueLength = zero - cursor - 1
            count += 1
            output[count] = adapter.string.sub(data, cursor + 1, cursor + valueLength)
            cursor += valueLength + 1
        end
        cursor += size
    end
    output.n = count + 1
    output[count + 1] = cursor + 1
    return output
end

return pack
