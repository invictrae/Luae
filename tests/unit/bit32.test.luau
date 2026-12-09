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
    local state = Luae.createState(lune)
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == false, string.format("%s: expected an error", label or source))
    assert(value == expected, string.format("%s: expected %q, got %q", label or source, expected, tostring(value)))
end

expectOutput(
    "print(bit32.band(), bit32.btest(), bit32.bor(), bit32.bxor())\n"
        .. "local names = {}\n"
        .. "for key in pairs(bit32) do names[#names + 1] = key end\n"
        .. "table.sort(names)\n"
        .. "print(#names, table.concat(names, ','))\n",
    "4294967295\ttrue\t0\t0\n"
        .. "15\tarshift,band,bnot,bor,btest,bxor,byteswap,countlz,countrz,extract,lrotate,lshift,replace,rrotate,rshift\n",
    "surface"
)

expectOutput(
    "print(bit32.band(-1) == 0xffffffff, bit32.band(2^33 - 1) == 0xffffffff, bit32.band(-2^33 - 1) == 0xffffffff)\n"
        .. "print(bit32.band(2^33 + 1) == 1, bit32.band(-2^33 + 1) == 1, bit32.band(-2^40) == 0, bit32.band(2^40) == 0)\n"
        .. "print(bit32.band(-2^40 - 2) == 0xfffffffe, bit32.band(2^40 - 4) == 0xfffffffc)\n"
        .. "print(bit32.band(0 / 0), bit32.band(1 / 0), bit32.band(2^63), bit32.band(2^53))\n",
    "true\ttrue\ttrue\n" .. "true\ttrue\ttrue\ttrue\n" .. "true\ttrue\n" .. "0\t0\t0\t0\n",
    "unsigned coercion"
)

expectOutput(
    "print(bit32.lshift(0x12345678, 4) == 0x23456780, bit32.lshift(0x12345678, -4) == 0x01234567)\n"
        .. "print(bit32.lshift(0x12345678, 32) == 0, bit32.rshift(0x12345678, 8) == 0x00123456)\n"
        .. "print(bit32.arshift(0x12345678, 1) == 0x12345678 / 2, bit32.arshift(0x12345678, -1) == 0x12345678 * 2)\n"
        .. "print(bit32.arshift(-1, 1) == 0xffffffff, bit32.arshift(-1, 24) == 0xffffffff)\n"
        .. "print(bit32.arshift(-1, 32) == 0xffffffff, bit32.arshift(-1, -1) == (-1 * 2) % 2^32)\n"
        .. "print(bit32.lrotate(0x12345678, 4) == 0x23456781, bit32.rrotate(0x12345678, -4) == 0x23456781)\n"
        .. "print(bit32.lrotate(0x12345678, -8) == 0x78123456, bit32.rrotate(0x12345678, 8) == 0x78123456)\n"
        .. "print(bit32.lrotate(0xaaaaaaaa, 2) == 0xaaaaaaaa, bit32.lrotate(0xaaaaaaaa, -2) == 0xaaaaaaaa)\n"
        .. "for i = -50, 50 do assert(bit32.lrotate(0x89abcdef, i) == bit32.lrotate(0x89abcdef, i % 32), 'rotate wrap') end\n"
        .. "print('rotations ok')\n",
    "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "rotations ok\n",
    "shifts and rotations"
)

expectOutput(
    "print(bit32.extract(0x12345678, 0, 4) == 8, bit32.extract(0x12345678, 4, 4) == 7)\n"
        .. "print(bit32.extract(0xa0001111, 28, 4) == 0xa, bit32.extract(0xa0001111, 31) == 1)\n"
        .. "print(bit32.extract(0xf2345679, 0, 32) == 0xf2345679, bit32.extract(42, 1, 3) == 5)\n"
        .. "print(bit32.replace(0x12345678, 5, 28, 4) == 0x52345678)\n"
        .. "print(bit32.replace(0x12345678, 0x87654321, 0, 32) == 0x87654321)\n"
        .. "print(bit32.replace(0, 1, 2) == 2^2, bit32.replace(0, -1, 4) == 2^4)\n"
        .. "print(bit32.replace(-1, 0, 31) == 2^31 - 1, bit32.replace(-1, 0, 1, 2) == 2^32 - 7)\n"
        .. "print(bit32.replace(-1, 0, 1, '2') == 2^32 - 7)\n",
    "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\n"
        .. "true\n"
        .. "true\ttrue\n"
        .. "true\ttrue\n"
        .. "true\n",
    "extract and replace"
)

expectOutput(
    "print(bit32.countlz(0), bit32.countlz(42), bit32.countlz(0x80000000), bit32.countlz(0x7fffffff))\n"
        .. "print(bit32.countrz(0), bit32.countrz(1), bit32.countrz(42), bit32.countrz(0x80000000))\n"
        .. "print(bit32.countrz(0x40000000), bit32.byteswap(0x10203040) == 0x40302010, bit32.byteswap(-1) == 0xffffffff)\n"
        .. "print(bit32.lrotate('0x12345678', 4) == 0x23456781, bit32.arshift('-1', 32) == 0xffffffff)\n"
        .. "print(bit32.bnot('1') == 0xfffffffe, bit32.band(1, 3, '5') == 1, bit32.bxor(1, 3, '5') == 7)\n"
        .. "print(bit32.extract('42', 1, 3) == 5, bit32.byteswap('0xa1b2c3d4') == 0xd4c3b2a1)\n",
    "32\t26\t0\t1\n"
        .. "32\t0\t1\t31\n"
        .. "30\ttrue\ttrue\n"
        .. "true\ttrue\n"
        .. "true\ttrue\ttrue\n"
        .. "true\ttrue\n",
    "counts, byteswap and string coercion"
)

expectOutput(
    "print(bit32.lrotate(1, 2147483647.9), bit32.lrotate(1, 2147483647))\n"
        .. "print(pcall(bit32.extract, 0, 0, 2147483647.9))\n",
    "2147483648\t2147483648\nfalse\ttrying to access non-existent bits\n",
    "fractional shift counts truncate before the range check"
)

expectError("bit32.band({})", "case:1: invalid argument #1 to 'band' (number expected, got table)")
expectError("bit32.bnot('a')", "case:1: invalid argument #1 to 'bnot' (number expected, got string)")
expectError("bit32.lshift(45)", "case:1: missing argument #2 to 'lshift' (number expected)")
expectError("bit32.lshift(45, print)", "case:1: invalid argument #2 to 'lshift' (number expected, got function)")
expectError("bit32.extract(0, -1)", "case:1: invalid argument #2 to 'extract' (field cannot be negative)")
expectError("bit32.extract(0, 0, 0)", "case:1: invalid argument #3 to 'extract' (width must be positive)")
expectError("bit32.extract(0, 32)", "case:1: trying to access non-existent bits")
expectError("bit32.extract(0, 0, 33)", "case:1: trying to access non-existent bits")
expectError("bit32.extract(0, 31, 2)", "case:1: trying to access non-existent bits")
