local Luae = require("../../src")
local lune = require("../../src/hosts/lune")

local function expectOutput(source: string, expected: string, label: string?)
    local lines = {}
    local adapter = table.clone(lune)
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    local state = Luae.createState(adapter)
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == true, string.format("%s: %s", label or source, tostring(value)))
    local text = table.concat(lines)
    assert(text == expected, string.format("%s: expected %q, got %q", label or source, expected, text))
end

local function expectError(source: string, expected: string, label: string?)
    local adapter = table.clone(lune)
    adapter.output = { write = function() end }
    local state = Luae.createState(adapter)
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == false, string.format("%s: expected an error", label or source))
    assert(value == expected, string.format("%s: expected %q, got %q", label or source, expected, tostring(value)))
end

expectOutput(
    "print(string.pack('b', -128) == '\\x80', string.pack('b', 127) == '\\x7f')\n"
        .. "print(string.pack('B', 255) == '\\xff', string.pack('h', -0x8000) == '\\0\\x80')\n"
        .. "print(string.pack('>i2', 0x0102) == '\\1\\2', string.pack('<i2', 0x0102) == '\\2\\1')\n"
        .. "print(string.unpack('>I2', '\\255\\254'), string.unpack('<i2', '\\254\\255'))\n"
        .. "print(string.unpack('b', '\\x80'), string.unpack('B', '\\xff'))\n"
        .. "for i = 1, 16 do\n"
        .. "  local s = string.rep('\\xff', i)\n"
        .. "  assert(string.pack('i' .. i, -1) == s and string.packsize('i' .. i) == #s)\n"
        .. "  assert(string.unpack('i' .. i, s) == -1)\n"
        .. "  s = '\\xAA' .. string.rep('\\0', i - 1)\n"
        .. "  assert(string.pack('<I' .. i, 0xAA) == s and string.unpack('<I' .. i, s) == 0xAA)\n"
        .. "  assert(string.pack('>I' .. i, 0xAA) == s:reverse() and string.unpack('>I' .. i, s:reverse()) == 0xAA)\n"
        .. "end\n"
        .. "print('widths ok')\n"
        .. "print(string.unpack('<i1', '\\xf0'), string.unpack('<i2', '\\xf0\\xff'), string.unpack('<i4', '\\xf0\\xff\\xff\\xff'))\n"
        .. "print(string.unpack('>I2', '\\xf0\\xff'), string.unpack('>I4', '\\xf0\\xff\\xff\\xff'))\n"
        .. "print(string.unpack('<i9', '\\xfe\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\xff'))\n"
        .. "print(string.pack('l', -2) == '\\xfe' .. string.rep('\\xff', 7), string.pack('L', -1) == string.rep('\\xff', 8))\n"
        .. "print(string.pack('I10', -1) == string.rep('\\xff', 8) .. '\\0\\0')\n"
        .. "print(string.unpack('I10', '\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\0\\0'))\n"
        .. "print(string.unpack('i10', '\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\xff'))\n"
        .. "print(string.pack('=i4', 2001) == string.pack('i4', 2001))\n",
    "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "65534\t-2\t3\n"
        .. "-128\t255\t2\n"
        .. "widths ok\n"
        .. "-16\t-16\t-16\t5\n"
        .. "61695\t4043309055\t5\n"
        .. "-2\t10\n"
        .. "true\ttrue\n"
        .. "true\n"
        .. "18446744073709552000\t11\n"
        .. "-1\t11\n"
        .. "true\n",
    "integer formats"
)

expectOutput(
    "print(string.pack('<f', 1) == '\\0\\0\\x80\\x3F', string.pack('>f', 1) == '\\x3F\\x80\\0\\0')\n"
        .. "print(string.pack('<d', 1) == '\\0\\0\\0\\0\\0\\0\\xF0\\x3F')\n"
        .. "print(string.pack('<d', -0) == '\\0\\0\\0\\0\\0\\0\\0\\x80')\n"
        .. "print(string.pack('<d', 1/0) == '\\0\\0\\0\\0\\0\\0\\xF0\\x7F')\n"
        .. "print(string.pack('<d', -1/0) == '\\0\\0\\0\\0\\0\\0\\xF0\\xFF')\n"
        .. "print(string.pack('<f', 1/0) == '\\0\\0\\x80\\x7F', string.pack('<f', -1/0) == '\\0\\0\\x80\\xFF')\n"
        .. "local nan = string.unpack('<d', string.pack('<d', 0/0))\n"
        .. "print(nan ~= nan, string.unpack('<f', string.pack('<f', 0/0)) ~= string.unpack('<f', string.pack('<f', 0/0)))\n"
        .. "local zero = string.unpack('<d', string.pack('<d', 0/-1))\n"
        .. "print(zero == 0, 1 / zero == -1/0)\n"
        .. "for _, n in ipairs({0, -1.5, 1/0, -1/0, 1e10, -1e9, 0.5, 2000.25}) do\n"
        .. "  assert(string.unpack('<f', string.pack('<f', n)) == n)\n"
        .. "  assert(string.unpack('>f', string.pack('>f', n)) == n)\n"
        .. "  assert(string.unpack('<d', string.pack('<d', n)) == n)\n"
        .. "  assert(string.unpack('>d', string.pack('>d', n)) == n)\n"
        .. "end\n"
        .. "print(string.pack('>d', 0.1) == string.pack('<d', 0.1):reverse())\n"
        .. "print(string.unpack('n', string.pack('n', 2000.7)) == 2000.7)\n",
    "true\ttrue\n"
        .. "true\n"
        .. "true\n"
        .. "true\n"
        .. "true\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\n"
        .. "true\n",
    "float formats"
)

expectOutput(
    "print(string.pack(' < i1 i2 ', 2, 3) == '\\2\\3\\0')\n"
        .. "print(string.packsize('!8 xXi8'), string.packsize('!8 xXi2'), string.packsize('!2 xXi8'), string.packsize('!16 xXi16'))\n"
        .. "local x = string.pack('>!8 b Xh i4 i8 c1 Xi8', -12, 100, 200, '\\xEC')\n"
        .. "print(#x == string.packsize('>!8 b Xh i4 i8 c1 Xi8'))\n"
        .. "print(x == '\\xf4' .. '\\0\\0\\0' .. '\\0\\0\\0\\100' .. '\\0\\0\\0\\0\\0\\0\\0\\xC8' .. '\\xEC' .. '\\0\\0\\0\\0\\0\\0\\0')\n"
        .. "local a, b, c, d, pos = string.unpack('>!8 c1 Xh i4 i8 b Xi8 XI XH', x)\n"
        .. "print(a == '\\xF4', b, c, d, pos - 1 == #x)\n"
        .. "x = string.pack('>!4 c3 c4 c2 z i4 c5 c2 Xi4', 'abc', 'abcd', 'xz', 'hello', 5, 'world', 'xy')\n"
        .. "print(x == 'abcabcdxzhello\\0\\0\\0\\0\\0\\5worldxy\\0')\n"
        .. "local a, b, c, d, e, f, g, pos = string.unpack('>!4 c3 c4 c2 z i4 c5 c2 Xh Xi4', x)\n"
        .. "print(a, b, c, d, e, f, g, pos == #x + 1)\n"
        .. "x = string.pack(' b b Xd b Xb x', 1, 2, 3)\n"
        .. "print(string.packsize(' b b Xd b Xb x'), x == '\\1\\2\\3\\0')\n"
        .. "print(string.packsize('!8 xXi8'))\n"
        .. "print(string.unpack('!8 xXi8', '0123456701234567'))\n"
        .. "print(string.unpack('!2 xXi2', '0123456701234567'))\n",
    "true\n"
        .. "8\t2\t2\t16\n"
        .. "true\n"
        .. "true\n"
        .. "true\t100\t200\t-20\ttrue\n"
        .. "true\n"
        .. "abc\tabcd\txz\thello\t5\tworld\txy\ttrue\n"
        .. "4\ttrue\n"
        .. "8\n"
        .. "9\n"
        .. "3\n",
    "alignment and padding"
)

expectOutput(
    "local s = string.rep('abc', 1000)\n"
        .. "assert(string.pack('zB', s, 247) == s .. '\\0\\xF7')\n"
        .. "local s1, b = string.unpack('zB', s .. '\\0\\xF9')\n"
        .. "print(s1 == s, b)\n"
        .. "print(string.unpack('s', string.pack('s', s)) == s)\n"
        .. "for i = 2, 16 do\n"
        .. "  local packed = string.pack('s' .. i, s)\n"
        .. "  assert(string.unpack('s' .. i, packed) == s and #packed == #s + i)\n"
        .. "end\n"
        .. "print('length prefixes ok')\n"
        .. "print(string.pack('c0', '') == '', string.packsize('c0') == 0, string.unpack('c0', '') == '')\n"
        .. "print(string.pack('c3', '123') == '123', string.pack('c8', '123456') == '123456\\0\\0')\n"
        .. "print(string.pack('c88', '') == string.rep('\\0', 88))\n"
        .. "print(string.pack('c188', 'ab') == 'ab' .. string.rep('\\0', 188 - 2))\n"
        .. "local v = string.pack('<s2', 'a\\0b')\n"
        .. "print(v == '\\3\\0a\\0b', string.unpack('<s2', v) == 'a\\0b')\n"
        .. "local a, b, c = string.unpack('!4 z c3', 'abcdefghi\\0xyz')\n"
        .. "print(a, b, c)\n"
        .. "print(string.packsize('c1073741824') == 2^30)\n"
        .. "local big = string.rep('c268435456', 8)\n"
        .. "print(pcall(string.packsize, big))\n",
    "true\t249\n"
        .. "true\n"
        .. "length prefixes ok\n"
        .. "true\ttrue\ttrue\n"
        .. "true\ttrue\n"
        .. "true\n"
        .. "true\n"
        .. "true\ttrue\n"
        .. "abcdefghi\txyz\t14\n"
        .. "true\n"
        .. "false\tinvalid argument #1 to 'packsize' (format result too large)\n",
    "fixed, prefixed and zero-terminated strings"
)

expectOutput(
    "local x = string.pack('i4i4i4i4', 1, 2, 3, 4)\n"
        .. "for pos = 1, 16, 4 do\n"
        .. "  local i, p = string.unpack('i4', x, pos)\n"
        .. "  assert(i == (pos - 1) / 4 + 1 and p == pos + 4)\n"
        .. "end\n"
        .. "for pos = 0, 12 do\n"
        .. "  local i, p = string.unpack('!4 i4', x, pos + 1)\n"
        .. "  assert(i == (pos + 3 - (pos + 3) % 4) / 4 + 1 and p == i * 4 + 1)\n"
        .. "end\n"
        .. "local i, p = string.unpack('!4 i4', x, -4)\n"
        .. "print(i, p)\n"
        .. "i, p = string.unpack('!4 i4', x, -7)\n"
        .. "print(i, p)\n"
        .. "i, p = string.unpack('!4 i4', x, -#x)\n"
        .. "print(i, p)\n"
        .. "i, p = string.unpack('!4 i4', x, 0)\n"
        .. "print(i, p)\n"
        .. "for pos = 1, #x + 1 do\n"
        .. "  assert(string.unpack('c0', x, pos) == '')\n"
        .. "end\n"
        .. "print('positions ok')\n",
    "4\t17\n" .. "4\t17\n" .. "1\t5\n" .. "1\t5\n" .. "positions ok\n",
    "initial positions"
)

expectOutput(
    "local format = string.rep('b', 7997)\n"
        .. "local data = string.rep('\\0', 7997)\n"
        .. "print(select('#', string.unpack(format, data)))\n"
        .. "print(pcall(string.unpack, string.rep('b', 7998), string.rep('\\0', 7998)))\n"
        .. "print(string.pack('B', '255') == '\\255', string.packsize('i') == 4)\n"
        .. "print(string.pack('b x b', 1, 2) == '\\1\\0\\2')\n",
    "7998\n" .. "false\tstack overflow (too many results)\n" .. "true\ttrue\n" .. "true\n",
    "result limits and argument skipping"
)

expectOutput(
    "print(string.pack('b\\0garbage', 1) == '\\1')\n"
        .. "print(string.packsize('\\0i4'), string.packsize('i4\\0z'))\n"
        .. "print(string.unpack('\\0i4', 'abcd'))\n"
        .. "print(pcall(string.pack, 'X\\0i4', 1))\n"
        .. "print(pcall(string.unpack, '\\0z', 'abc'))\n",
    "true\n"
        .. "0\t4\n"
        .. "1\n"
        .. "false\tinvalid argument #1 to 'pack' (invalid next option for option 'X')\n"
        .. "true\t1\n",
    "NUL-terminated formats"
)

expectError("string.pack('i0', 0)", "case:1: integral size (0) out of limits [1,16]", "integral size zero")
expectError("string.pack('i17', 0)", "case:1: integral size (17) out of limits [1,16]", "integral size seventeen")
expectError("string.pack('!17', 0)", "case:1: integral size (17) out of limits [1,16]", "alignment out of limits")
expectError("string.pack('i3r', 0)", "case:1: invalid format option 'r'", "invalid format option")
expectError("string.pack('c')", "case:1: missing size for format option 'c'", "missing c size")
expectError("string.packsize('s')", "case:1: invalid argument #1 to 'packsize' (variable-length format)", "packsize s")
expectError("string.packsize('z')", "case:1: invalid argument #1 to 'packsize' (variable-length format)", "packsize z")
expectError(
    "string.pack('!4i3', 0)",
    "case:1: invalid argument #1 to 'pack' (format asks for alignment not power of 2)",
    "alignment power of two"
)
expectError(
    "string.pack('X')",
    "case:1: invalid argument #1 to 'pack' (invalid next option for option 'X')",
    "X without a next option"
)
expectError(
    "string.unpack('XXi', '')",
    "case:1: invalid argument #1 to 'unpack' (invalid next option for option 'X')",
    "X before X"
)
expectError(
    "string.pack('X i', '')",
    "case:1: invalid argument #1 to 'pack' (invalid next option for option 'X')",
    "X before a space"
)
expectError(
    "string.pack('Xc1', '')",
    "case:1: invalid argument #1 to 'pack' (invalid next option for option 'X')",
    "X before a char"
)
expectError("string.pack('b', 128)", "case:1: invalid argument #2 to 'pack' (integer overflow)", "signed high")
expectError("string.pack('b', -129)", "case:1: invalid argument #2 to 'pack' (integer overflow)", "signed low")
expectError("string.pack('i4', 2^31)", "case:1: invalid argument #2 to 'pack' (integer overflow)", "signed int high")
expectError("string.pack('B', -1)", "case:1: invalid argument #2 to 'pack' (unsigned overflow)", "unsigned negative")
expectError("string.pack('B', 256)", "case:1: invalid argument #2 to 'pack' (unsigned overflow)", "unsigned high")
expectError("string.pack('I4', 2^32)", "case:1: invalid argument #2 to 'pack' (unsigned overflow)", "unsigned int high")
expectError(
    "string.pack('s1', string.rep('a', 256))",
    "case:1: invalid argument #2 to 'pack' (string length does not fit in given size)",
    "prefix overflow"
)
expectError(
    "string.pack('c3', '1234')",
    "case:1: invalid argument #2 to 'pack' (string longer than given size)",
    "char overflow"
)
expectError(
    "string.pack('z', 'alo\\0')",
    "case:1: invalid argument #2 to 'pack' (string contains zeros)",
    "z with zero"
)
expectError(
    "string.unpack('i16', string.rep('\\3', 16))",
    "case:1: 16-byte integer does not fit into Lua Integer",
    "wide integer overflow"
)
expectError(
    "string.unpack('c5', 'abcd')",
    "case:1: invalid argument #2 to 'unpack' (data string too short)",
    "short data"
)
expectError(
    "string.unpack('zc10000000', 'alo')",
    "case:1: invalid argument #2 to 'unpack' (unfinished string for format 'z')",
    "unfinished z"
)
expectError(
    "string.unpack('c0', 'abc', 5)",
    "case:1: invalid argument #3 to 'unpack' (initial position out of string)",
    "position past the end"
)
expectError("string.unpack('i9876543210', '')", "case:1: size specifier is too large", "size specifier overflow")
expectError(
    "string.unpack('i987654321', '')",
    "case:1: integral size (987654321) out of limits [1,16]",
    "integral size too large"
)
expectError("string.pack()", "case:1: missing argument #1 to 'pack' (string expected)", "pack without a format")
expectError("string.pack('b')", "case:1: missing argument #2 to 'pack' (number expected)", "pack without a value")
expectError(
    "string.pack('B', true)",
    "case:1: invalid argument #2 to 'pack' (number expected, got boolean)",
    "pack value type"
)
expectError("string.unpack('i')", "case:1: missing argument #2 to 'unpack' (string expected)", "unpack without data")
expectError(
    "string.packsize()",
    "case:1: missing argument #1 to 'packsize' (string expected)",
    "packsize without a format"
)

print("pack: ok")
