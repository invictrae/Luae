-- The buffer library keeps host byte storage behind our own argument and bounds checks.
local errors = require("../errors")

local bufferlib = {}

local INT_MAX = 2147483647
local INT_MIN = -2147483648
local UINT_MOD = 4294967296
local INT64_MIN = -9223372036854775808
local INT64_LIMIT = 9223372036854775808
local MAX_BUFFER_SIZE = 1073741824

local function truncated(value: number): number
    if value >= 0 then
        return math.floor(value)
    end
    return math.ceil(value)
end

local function toInteger(value: any): number?
    local number = tonumber(value)
    if number == nil then
        return nil
    end
    if number ~= number then
        return INT_MIN
    end
    number = truncated(number)
    if number < INT_MIN or number > INT_MAX then
        return INT_MIN
    end
    return number
end

-- Mirrors (unsigned)(long long)value, where an out-of-range conversion yields INT64_MIN and its low word is zero.
local function toUnsigned(value: any): number?
    local number = tonumber(value)
    if number == nil then
        return nil
    end
    if number ~= number then
        return 0
    end
    number = truncated(number)
    if number < INT64_MIN or number >= INT64_LIMIT then
        return 0
    end
    return number % UINT_MOD
end

function bufferlib.create(adapter: any): any
    local host = adapter.buffer

    local function checkBuffer(vm: any, args: any, index: number, name: string): any
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "buffer"))
        end
        local value = args[index]
        if type(value) ~= "buffer" then
            vm.raiseLibrary(errors.invalidArgumentType(index, name, "buffer", vm.typeName(value)))
        end
        return value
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
        return toInteger(checkNumber(vm, args, index, name)) or INT_MIN
    end

    local function checkUnsigned(vm: any, args: any, index: number, name: string): number
        return toUnsigned(checkNumber(vm, args, index, name)) or 0
    end

    local function optInteger(vm: any, args: any, index: number, name: string, default: number): number
        if args.n < index or args[index] == nil then
            return default
        end
        return checkInteger(vm, args, index, name)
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
            return adapter.number.tostring(value)
        end
        vm.raiseLibrary(errors.invalidArgumentType(index, name, "string", vm.typeName(value)))
    end

    local function checkVector(vm: any, args: any, index: number, name: string): any
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "vector"))
        end
        local value = args[index]
        if type(value) ~= "vector" then
            vm.raiseLibrary(errors.invalidArgumentType(index, name, "vector", vm.typeName(value)))
        end
        return value
    end

    local function checkBounds(vm: any, offset: number, length: number, size: number)
        if offset % UINT_MOD + size > length then
            vm.raiseLibrary("buffer access out of bounds")
        end
    end

    local function reader(name: string, width: number, read: any): any
        return function(vm: any, args: any): { any }
            local value = checkBuffer(vm, args, 1, name)
            local offset = checkInteger(vm, args, 2, name)
            checkBounds(vm, offset, host.len(value), width)
            return { n = 1, [1] = read(value, offset) }
        end
    end

    local function writer(name: string, width: number, write: any, check: any): any
        return function(vm: any, args: any): { any }
            local value = checkBuffer(vm, args, 1, name)
            local offset = checkInteger(vm, args, 2, name)
            local argument = check(vm, args, 3, name)
            checkBounds(vm, offset, host.len(value), width)
            write(value, offset, argument)
            return { n = 0 }
        end
    end

    local function createCallback(vm: any, args: any): { any }
        local size = checkInteger(vm, args, 1, "create")
        if size < 0 then
            vm.raiseLibrary(errors.invalidArgument(1, "create", "size"))
        end
        if size > MAX_BUFFER_SIZE then
            local detail = string.format("buffer too big (exceeds maximum of %d bytes)", MAX_BUFFER_SIZE)
            vm.raiseLibrary("memory allocation error: " .. detail)
        end
        return { n = 1, [1] = host.create(size) }
    end

    local function fromstringCallback(vm: any, args: any): { any }
        return { n = 1, [1] = host.fromstring(checkString(vm, args, 1, "fromstring")) }
    end

    local function tostringCallback(vm: any, args: any): { any }
        local value = checkBuffer(vm, args, 1, "tostring")
        return { n = 1, [1] = host.tostring(value) }
    end

    local function lenCallback(vm: any, args: any): { any }
        local value = checkBuffer(vm, args, 1, "len")
        return { n = 1, [1] = host.len(value) }
    end

    local function readstringCallback(vm: any, args: any): { any }
        local value = checkBuffer(vm, args, 1, "readstring")
        local offset = checkInteger(vm, args, 2, "readstring")
        local size = checkInteger(vm, args, 3, "readstring")
        if size < 0 then
            vm.raiseLibrary(errors.invalidArgument(3, "readstring", "size"))
        end
        checkBounds(vm, offset, host.len(value), size)
        return { n = 1, [1] = host.readstring(value, offset, size) }
    end

    local function writestringCallback(vm: any, args: any): { any }
        local value = checkBuffer(vm, args, 1, "writestring")
        local offset = checkInteger(vm, args, 2, "writestring")
        local text = checkString(vm, args, 3, "writestring")
        local count = optInteger(vm, args, 4, "writestring", #text)
        if count < 0 then
            vm.raiseLibrary(errors.invalidArgument(4, "writestring", "count"))
        end
        if count > #text then
            vm.raiseLibrary("string length overflow")
        end
        checkBounds(vm, offset, host.len(value), count)
        host.writestring(value, offset, text, count)
        return { n = 0 }
    end

    local function copyCallback(vm: any, args: any): { any }
        local target = checkBuffer(vm, args, 1, "copy")
        local targetOffset = checkInteger(vm, args, 2, "copy")
        local source = checkBuffer(vm, args, 3, "copy")
        local sourceLength = host.len(source)
        local sourceOffset = optInteger(vm, args, 4, "copy", 0)
        local size = optInteger(vm, args, 5, "copy", sourceLength - sourceOffset)
        if size < 0 then
            vm.raiseLibrary("buffer access out of bounds")
        end
        checkBounds(vm, sourceOffset, sourceLength, size)
        checkBounds(vm, targetOffset, host.len(target), size)
        host.copy(target, targetOffset, source, sourceOffset, size)
        return { n = 0 }
    end

    local function fillCallback(vm: any, args: any): { any }
        local value = checkBuffer(vm, args, 1, "fill")
        local offset = checkInteger(vm, args, 2, "fill")
        local byte = checkUnsigned(vm, args, 3, "fill")
        local length = host.len(value)
        local size = optInteger(vm, args, 4, "fill", length - offset)
        if size < 0 then
            vm.raiseLibrary("buffer access out of bounds")
        end
        checkBounds(vm, offset, length, size)
        host.fill(value, offset, byte, size)
        return { n = 0 }
    end

    local function bitWindow(vm: any, args: any, name: string): (any, number, number)
        local value = checkBuffer(vm, args, 1, name)
        local raw = checkNumber(vm, args, 2, name)
        local bitOffset = truncated(raw)
        local bitCount = checkInteger(vm, args, 3, name)
        return value, bitOffset, bitCount
    end

    local function readbitsCallback(vm: any, args: any): { any }
        local value, bitOffset, bitCount = bitWindow(vm, args, "readbits")
        if bitOffset ~= bitOffset or bitOffset < 0 then
            vm.raiseLibrary("buffer access out of bounds")
        end
        if bitCount < 0 or bitCount > 32 then
            vm.raiseLibrary("bit count is out of range of [0; 32]")
        end
        if bitOffset + bitCount > host.len(value) * 8 then
            vm.raiseLibrary("buffer access out of bounds")
        end
        local startByte = math.floor(bitOffset / 8)
        local endByte = math.floor((bitOffset + bitCount + 7) / 8)
        local data = 0
        local scale = 1
        for index = startByte, endByte - 1 do
            data += host.readu8(value, index) * scale
            scale *= 256
        end
        local shift = bitOffset % 8
        return { n = 1, [1] = math.floor(data / 2 ^ shift) % 2 ^ bitCount }
    end

    local function writebitsCallback(vm: any, args: any): { any }
        local value, bitOffset, bitCount = bitWindow(vm, args, "writebits")
        local writeValue = checkUnsigned(vm, args, 4, "writebits")
        if bitOffset ~= bitOffset or bitOffset < 0 then
            vm.raiseLibrary("buffer access out of bounds")
        end
        if bitCount < 0 or bitCount > 32 then
            vm.raiseLibrary("bit count is out of range of [0; 32]")
        end
        if bitOffset + bitCount > host.len(value) * 8 then
            vm.raiseLibrary("buffer access out of bounds")
        end
        local startByte = math.floor(bitOffset / 8)
        local endByte = math.floor((bitOffset + bitCount + 7) / 8)
        local data = 0
        local scale = 1
        for index = startByte, endByte - 1 do
            data += host.readu8(value, index) * scale
            scale *= 256
        end
        local shift = bitOffset % 8
        local mask = 2 ^ bitCount
        local low = math.floor(data / 2 ^ shift) % mask
        data = data - low * 2 ^ shift + (writeValue % mask) * 2 ^ shift
        scale = 1
        for index = startByte, endByte - 1 do
            host.writeu8(value, index, math.floor(data / scale) % 256)
            scale *= 256
        end
        return { n = 0 }
    end

    local function readvectorCallback(name: string, count: number): any
        return function(vm: any, args: any): { any }
            local value = checkBuffer(vm, args, 1, name)
            local offset = checkInteger(vm, args, 2, name)
            checkBounds(vm, offset, host.len(value), count * 4)
            local x = host.readf32(value, offset)
            local y = host.readf32(value, offset + 4)
            if count == 2 then
                return { n = 1, [1] = adapter.vector.create(x, y) }
            end
            return { n = 1, [1] = adapter.vector.create(x, y, host.readf32(value, offset + 8)) }
        end
    end

    local function writevectorCallback(name: string, count: number): any
        return function(vm: any, args: any): { any }
            local value = checkBuffer(vm, args, 1, name)
            local offset = checkInteger(vm, args, 2, name)
            local target = checkVector(vm, args, 3, name)
            checkBounds(vm, offset, host.len(value), count * 4)
            host.writef32(value, offset, adapter.vector.component(target, "x"))
            host.writef32(value, offset + 4, adapter.vector.component(target, "y"))
            if count == 3 then
                host.writef32(value, offset + 8, adapter.vector.component(target, "z"))
            end
            return { n = 0 }
        end
    end

    return {
        create = createCallback,
        fromstring = fromstringCallback,
        tostring = tostringCallback,
        len = lenCallback,
        copy = copyCallback,
        fill = fillCallback,
        readstring = readstringCallback,
        writestring = writestringCallback,
        readbits = readbitsCallback,
        writebits = writebitsCallback,
        readi8 = reader("readi8", 1, host.readi8),
        readu8 = reader("readu8", 1, host.readu8),
        readi16 = reader("readi16", 2, host.readi16),
        readu16 = reader("readu16", 2, host.readu16),
        readi32 = reader("readi32", 4, host.readi32),
        readu32 = reader("readu32", 4, host.readu32),
        readf32 = reader("readf32", 4, host.readf32),
        readf64 = reader("readf64", 8, host.readf64),
        writei8 = writer("writei8", 1, host.writei8, checkUnsigned),
        writeu8 = writer("writeu8", 1, host.writeu8, checkUnsigned),
        writei16 = writer("writei16", 2, host.writei16, checkUnsigned),
        writeu16 = writer("writeu16", 2, host.writeu16, checkUnsigned),
        writei32 = writer("writei32", 4, host.writei32, checkUnsigned),
        writeu32 = writer("writeu32", 4, host.writeu32, checkUnsigned),
        writef32 = writer("writef32", 4, host.writef32, checkNumber),
        writef64 = writer("writef64", 8, host.writef64, checkNumber),
        readvectorf32x2 = readvectorCallback("readvectorf32x2", 2),
        readvectorf32x3 = readvectorCallback("readvectorf32x3", 3),
        writevectorf32x2 = writevectorCallback("writevectorf32x2", 2),
        writevectorf32x3 = writevectorCallback("writevectorf32x3", 3),
    }
end

return bufferlib
