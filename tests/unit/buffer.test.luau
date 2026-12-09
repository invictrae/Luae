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
    "local b = buffer.create(32)\n"
        .. "buffer.writei8(b, 0, 0x12)\n"
        .. "buffer.writeu8(b, 1, 0x98)\n"
        .. "buffer.writei16(b, 2, 0x7812)\n"
        .. "buffer.writeu16(b, 4, 0xba98)\n"
        .. "buffer.writei32(b, 8, 0x34567812)\n"
        .. "buffer.writeu32(b, 12, 0xfedcba98)\n"
        .. "print(buffer.readi8(b, 0), buffer.readu8(b, 0))\n"
        .. "print(buffer.readi8(b, 1), buffer.readu8(b, 1))\n"
        .. "print(buffer.readi16(b, 2), buffer.readu16(b, 2))\n"
        .. "print(buffer.readi16(b, 4), buffer.readu16(b, 4))\n"
        .. "print(buffer.readi32(b, 8), buffer.readu32(b, 8))\n"
        .. "print(buffer.readi32(b, 12), buffer.readu32(b, 12))\n"
        .. "buffer.writeu32(b, 16, 0xffffffff)\n"
        .. "print(buffer.readi8(b, 16), buffer.readu8(b, 16), buffer.readi16(b, 16), buffer.readu16(b, 16))\n"
        .. "print(buffer.readi32(b, 16), buffer.readu32(b, 16))\n"
        .. "buffer.writei8(b, 0, 0x1ff)\n"
        .. "buffer.writei16(b, 2, 65535)\n"
        .. "buffer.writeu16(b, 4, -1)\n"
        .. "print(buffer.readi8(b, 0), buffer.readi16(b, 2), buffer.readu16(b, 4))\n",
    "18\t18\n-104\t152\n30738\t30738\n-17768\t47768\n878082066\t878082066\n-19088744\t4275878552\n"
        .. "-1\t255\t-1\t65535\n-1\t4294967295\n-1\t-1\t65535\n",
    "integer round trips at every width"
)

expectOutput(
    "local b = buffer.create(32)\n"
        .. "buffer.writei32(b, 0, 0x3f800000)\n"
        .. "print(buffer.readf32(b, 0))\n"
        .. "buffer.writef32(b, 0, 2.75197)\n"
        .. "print(buffer.readi32(b, 0))\n"
        .. "buffer.writef32(b, 0, 0.1)\n"
        .. "print(buffer.readf32(b, 0) == 0.10000000149011612)\n"
        .. "buffer.writef64(b, 8, 1.437576533064206)\n"
        .. "print(buffer.readi32(b, 8), buffer.readi32(b, 12))\n"
        .. "buffer.writef64(b, 8, 0.1)\n"
        .. "print(buffer.readf64(b, 8) == 0.1)\n",
    "1\n1076895815\ntrue\n1076895760\t1073152080\ntrue\n",
    "float reinterpretation and precision"
)

expectOutput(
    "local b = buffer.create(64)\n"
        .. "buffer.writestring(b, 10, 'hello')\n"
        .. "buffer.writestring(b, 21, '!')\n"
        .. "print(buffer.readstring(b, 10, 12))\n"
        .. "buffer.writestring(b, 10, 'hellommm', 5)\n"
        .. "print(buffer.readstring(b, 10, 5))\n"
        .. "buffer.copy(b, 30, b, 10, 5)\n"
        .. "print(buffer.readstring(b, 30, 5))\n"
        .. "buffer.fill(b, 0, 0x61, 3)\n"
        .. "print(buffer.tostring(b):sub(1, 5), buffer.len(b))\n"
        .. "local s = buffer.fromstring('abcd\\0ef')\n"
        .. "print(buffer.tostring(s) == 'abcd\\0ef', buffer.len(s))\n"
        .. "print(buffer.len(buffer.create(7)), buffer.len(buffer.fromstring('xyz')))\n",
    "hello\0\0\0\0\0\0!\nhello\nhello\naaa\0\0\t64\ntrue\t7\n7\t3\n",
    "string moves, fills and lengths"
)

expectOutput(
    "local b = buffer.create(16)\n"
        .. "buffer.writeu32(b, 0, 0x12345678)\n"
        .. "print(buffer.readbits(b, 0, 8) == buffer.readu8(b, 0))\n"
        .. "print(buffer.readbits(b, 0, 16) == buffer.readu16(b, 0))\n"
        .. "print(buffer.readbits(b, 0, 32) == buffer.readu32(b, 0))\n"
        .. "buffer.writebits(b, 0, 32, 0)\n"
        .. "buffer.writebits(b, 0, 1, 1)\n"
        .. "buffer.writebits(b, 1, 2, 0b10)\n"
        .. "buffer.writebits(b, 3, 3, 0b100)\n"
        .. "buffer.writebits(b, 6, 4, 0b1000)\n"
        .. "buffer.writebits(b, 10, 5, 0b10000)\n"
        .. "buffer.writebits(b, 15, 6, 0b100000)\n"
        .. "buffer.writebits(b, 21, 7, 0b1000000)\n"
        .. "buffer.writebits(b, 28, 8, 0b10000000)\n"
        .. "buffer.writebits(b, 36, 9, 0b100000000)\n"
        .. "buffer.writebits(b, 45, 10, 0b1000000000)\n"
        .. "buffer.writebits(b, 55, 11, 0b10000000000)\n"
        .. "print(buffer.readbits(b, 0, 32) == 0b00001000000100000100001000100101)\n"
        .. "print(buffer.readbits(b, 32, 32) == 0b00000000010000000001000000001000)\n"
        .. "print(buffer.readbits(b, 1, 32) == 0b00000100000010000010000100010010)\n"
        .. "print(buffer.readbits(b, 4, 15) == 0b000010000100010)\n"
        .. "buffer.writebits(b, 0, 0, 0b1)\n"
        .. "print(buffer.readbits(b, 0, 32) == 0b00001000000100000100001000100101)\n"
        .. "print(buffer.readbits(b, 0, 0), buffer.readbits(b, 128, 0))\n"
        .. "buffer.writebits(b, 120, 7, 0x7f)\n"
        .. "print(buffer.readbits(b, 120, 7), buffer.readu8(b, 15))\n",
    "true\ntrue\ntrue\ntrue\ntrue\ntrue\ntrue\ntrue\n0\t0\n127\t127\n",
    "bit windows across byte boundaries"
)

expectOutput(
    "local b = buffer.create(64)\n"
        .. "buffer.writevectorf32x2(b, 0, vector.create(1.5, -2.25, 99))\n"
        .. "local v2 = buffer.readvectorf32x2(b, 0)\n"
        .. "print(v2.x, v2.y, v2.z)\n"
        .. "buffer.writevectorf32x3(b, 8, vector.create(3, 4, 5))\n"
        .. "print(buffer.readf32(b, 8), buffer.readf32(b, 12), buffer.readf32(b, 16))\n"
        .. "print(buffer.readvectorf32x3(b, 8) == vector.create(3, 4, 5))\n"
        .. "buffer.writef32(b, 32, 0.1)\n"
        .. "local v3 = buffer.readvectorf32x3(b, 32)\n"
        .. "print(v3.x == 0.10000000149011612, v3.y, v3.z)\n",
    "1.5\t-2.25\t0\n3\t4\t5\ntrue\ntrue\t0\t0\n",
    "vector buffer helpers use float32"
)

expectError("buffer.create(-1)", "case:1: invalid argument #1 to 'create' (size)", "negative buffer size")
expectError("return #buffer.create(4)", "case:1: attempt to get length of a buffer value", "no length operator")
expectError("buffer.create(-1000000)", "case:1: invalid argument #1 to 'create' (size)", "large negative size")
expectError("buffer.readi8(buffer.create(8), 8)", "case:1: buffer access out of bounds", "read past the end")
expectError("buffer.readi8(buffer.create(8), -1)", "case:1: buffer access out of bounds", "negative read offset")
expectError("buffer.readi16(buffer.create(8), 7)", "case:1: buffer access out of bounds", "short i16 window")
expectError("buffer.readi16(buffer.create(8), 0x7fffffff)", "case:1: buffer access out of bounds", "huge offset")
expectError(
    "buffer.readi8({}, 0)",
    "case:1: invalid argument #1 to 'readi8' (buffer expected, got table)",
    "buffer type"
)
expectError(
    "buffer.readi8(buffer.create(8))",
    "case:1: missing argument #2 to 'readi8' (number expected)",
    "offset arity"
)
expectError(
    "buffer.writei8(buffer.create(8), 0, {})",
    "case:1: invalid argument #3 to 'writei8' (number expected, got table)",
    "value type"
)
expectError(
    "buffer.readstring(buffer.create(8), 0, -8)",
    "case:1: invalid argument #3 to 'readstring' (size)",
    "negative string size"
)
expectError(
    "buffer.writestring(buffer.create(8), 0, 'abcd', -5)",
    "case:1: invalid argument #4 to 'writestring' (count)",
    "negative string count"
)
expectError("buffer.writestring(buffer.create(8), 0, 'abcd', 50)", "case:1: string length overflow", "count overflow")
expectError(
    "buffer.copy(buffer.create(8), 0, buffer.create(8), 0, 9)",
    "case:1: buffer access out of bounds",
    "copy size"
)
expectError(
    "buffer.copy(buffer.create(8), 0, buffer.create(8), -1, 2)",
    "case:1: buffer access out of bounds",
    "copy offset"
)
expectError("buffer.fill(buffer.create(8), -1, 1)", "case:1: buffer access out of bounds", "fill offset")
expectError("buffer.fill(buffer.create(8), 0, 1, -1)", "case:1: buffer access out of bounds", "fill size")
expectError("buffer.readbits(buffer.create(16), -1, 0)", "case:1: buffer access out of bounds", "bit offset")
expectError("buffer.readbits(buffer.create(16), 128, 1)", "case:1: buffer access out of bounds", "bit end")
expectError("buffer.readbits(buffer.create(16), 0, 64)", "case:1: bit count is out of range of [0; 32]", "bit count")
expectError(
    "buffer.readbits(buffer.create(16), 0, -1)",
    "case:1: bit count is out of range of [0; 32]",
    "negative bits"
)
expectError(
    "buffer.writebits(buffer.create(16), 0, 64, 1)",
    "case:1: bit count is out of range of [0; 32]",
    "write bits"
)
expectError("buffer.readbits(buffer.create(16), 0 / 0, 1)", "case:1: buffer access out of bounds", "NaN bit offset")
expectError("buffer.readvectorf32x3(buffer.create(16), 5)", "case:1: buffer access out of bounds", "vector read window")
expectError(
    "buffer.readvectorf32x2(buffer.create(16), -1)",
    "case:1: buffer access out of bounds",
    "vector read offset"
)
expectError(
    "buffer.writevectorf32x3(buffer.create(16), 5, vector.create(1, 2, 3))",
    "case:1: buffer access out of bounds",
    "vector write window"
)
expectError(
    "buffer.writevectorf32x2(buffer.create(16), 0, 'x')",
    "case:1: invalid argument #3 to 'writevectorf32x2' (vector expected, got string)",
    "vector type"
)
