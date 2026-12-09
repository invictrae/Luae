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
    "local names = {}\n"
        .. "for key in pairs(utf8) do names[#names + 1] = key end\n"
        .. "table.sort(names)\n"
        .. "print(#names, table.concat(names, ','))\n"
        .. "print(utf8.charpattern == '[\\0-\\127\\194-\\244][\\128-\\191]*')\n"
        .. "print(#utf8.charpattern)\n",
    "6\tchar,charpattern,codepoint,codes,len,offset\n" .. "true\n" .. "14\n",
    "surface"
)

expectOutput(
    "local subject = '汉字/漢字'\n"
        .. "local codes = {utf8.codepoint(subject, 1, -1)}\n"
        .. "print(#codes, codes[1], codes[2], codes[3], codes[4], codes[5])\n"
        .. "print(utf8.len(subject), utf8.len(subject, 2) == nil)\n"
        .. "print(utf8.char(table.unpack(codes)) == subject)\n"
        .. "print(utf8.offset(subject, 1), utf8.offset(subject, 2), utf8.offset(subject, 3), utf8.offset(subject, 4))\n"
        .. "print(utf8.offset(subject, 5), utf8.offset(subject, 6), utf8.offset(subject, 7) == nil)\n"
        .. "print(utf8.offset(subject, -1), utf8.offset(subject, -2), utf8.offset(subject, -5))\n"
        .. "print(utf8.offset(subject, -6) == nil)\n"
        .. "print(utf8.offset(subject, 0, 1), utf8.offset(subject, 0, 2), utf8.offset(subject, 0, 4), utf8.offset(subject, 0, 13))\n",
    "5\t27721\t23383\t47\t28450\t23383\n"
        .. "5\ttrue\n"
        .. "true\n"
        .. "1\t4\t7\t8\n"
        .. "11\t14\ttrue\n"
        .. "11\t8\t1\n"
        .. "true\n"
        .. "1\t1\t4\t11\n",
    "decoding and offsets"
)

expectOutput(
    "local first, second = utf8.len('abc\\227def')\n"
        .. "print(first == nil, second)\n"
        .. "print(utf8.len('\\244\\159\\191') == nil, utf8.len('汉字\\128') == nil, utf8.len('hel\\128lo') == nil)\n"
        .. "print(utf8.len('\\192\\128') == nil, utf8.len('\\244\\159\\191\\191') == nil)\n"
        .. "print(pcall(function() for _ in utf8.codes('ab\\255') do end end))\n",
    "true\t4\n" .. "true\ttrue\ttrue\n" .. "true\ttrue\n" .. "false\tcase:5: invalid UTF-8 code\n",
    "invalid sequences"
)

expectOutput(
    "print(utf8.codepoint('\\237\\159\\191'), utf8.codepoint('\\238\\128\\128'))\n"
        .. "print(pcall(utf8.codepoint, '\\237\\160\\128'), pcall(utf8.codepoint, '\\237\\191\\191'))\n"
        .. "print(utf8.codepoint('áéí\\128', 1, 6))\n"
        .. "print(utf8.codepoint('abc', 2), utf8.codepoint('abc', 2, 2), utf8.codepoint('abc', 4, 3) == nil)\n",
    "55295\t57344\n" .. "false\tfalse\tinvalid UTF-8 code\n" .. "225\t233\t237\n" .. "98\t98\ttrue\n",
    "codepoints and surrogates"
)

expectOutput(
    "print(utf8.char() == '', utf8.char(0, 97, 98, 99, 1) == '\\0abc\\1')\n"
        .. "print(utf8.codepoint(utf8.char(0x10FFFF)), #utf8.char(0xD800))\n"
        .. "print(utf8.char('97') == 'a', utf8.char(0x7F, 0x80, 0x7FF, 0x800, 0xFFFF, 0x10000) == '\\127\\194\\128\\223\\191\\224\\160\\128\\239\\191\\191\\240\\144\\128\\128')\n",
    "true\ttrue\n" .. "1114111\t3\n" .. "true\ttrue\n",
    "char encoding"
)

expectOutput(
    "local parts = {}\n"
        .. "for position, code in utf8.codes('αλφ') do parts[#parts + 1] = position .. ':' .. code end\n"
        .. "print(table.concat(parts, ','))\n"
        .. "local iterator = utf8.codes('')\n"
        .. "print(iterator('', 2) == nil, iterator('', -1) == nil, iterator('', nil) == nil)\n"
        .. "for position, code in utf8.codes(123) do print(position, code) end\n"
        .. "print(utf8.len(123), #utf8.char())\n"
        .. "local sizes = {}\n"
        .. "for character in string.gmatch('aé', utf8.charpattern) do sizes[#sizes + 1] = #character end\n"
        .. "print(table.concat(sizes, ','))\n",
    "1:945,3:955,5:966\n" .. "true\ttrue\ttrue\n" .. "1\t49\n" .. "2\t50\n" .. "3\t51\n" .. "3\t0\n" .. "1,2\n",
    "codes and patterns"
)

expectOutput(
    "local iterator = utf8.codes('abc')\n"
        .. "print(iterator('abc', 2147483647.9) == nil)\n"
        .. "print(pcall(utf8.codepoint, 'abc', 2147483647.9))\n",
    "true\nfalse\tinvalid argument #3 to 'codepoint' (out of range)\n",
    "fractional positions truncate before the range check"
)

expectError("utf8.len('abc', 0)", "case:1: invalid argument #2 to 'len' (initial position out of string)")
expectError("utf8.len('abc', 1, 4)", "case:1: invalid argument #3 to 'len' (final position out of string)")
expectError("utf8.codepoint('abc', 0)", "case:1: invalid argument #2 to 'codepoint' (out of range)")
expectError("utf8.codepoint('abc', 1, 4)", "case:1: invalid argument #3 to 'codepoint' (out of range)")
expectError("utf8.codepoint('ab\\255', 1, -1)", "case:1: invalid UTF-8 code")
expectError("utf8.offset('abc', 1, 5)", "case:1: invalid argument #3 to 'offset' (position out of range)")
expectError("utf8.offset('\\128', 1)", "case:1: initial position is a continuation byte")
expectError("utf8.codes()", "case:1: missing argument #1 to 'codes' (string expected)")
expectError("local f = utf8.codes('')\nf(nil)", "case:2: invalid argument #1 (string expected, got nil)")
expectError("utf8.char(-1)", "case:1: invalid argument #1 to 'char' (value out of range)")
expectError("utf8.char(0x110000)", "case:1: invalid argument #1 to 'char' (value out of range)")
expectError("utf8.char(97, -1)", "case:1: invalid argument #2 to 'char' (value out of range)")
expectError("utf8.codepoint(string.rep('a', 7998), 1, -1)", "case:1: stack overflow (string slice too long)")
