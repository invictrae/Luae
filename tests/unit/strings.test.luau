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
    "print(string.find('abcabc', 'bc'))\nprint(string.find('abcabc', 'bc', 3))\n"
        .. "print(string.find('abcabc', 'a', -3))\nprint(string.find('abc', 'a', 0))\n"
        .. "print(string.find('abc', 'a', -10))\nprint(string.find('abc', 'z'))\n"
        .. "print(string.find('', ''))\nprint(pcall(string.find, 'x'))",
    "2\t3\n5\t6\n4\t4\n1\t1\n1\t1\nnil\n1\t0\nfalse\tmissing argument #2 to 'find' (string expected)\n",
    "plain find"
)

expectOutput(
    "print(#[[hello]], [[hello]], [==[a]=]b]==])\n"
        .. "print([[\nfirst newline skipped]])\n"
        .. "print([[a\r\nb]] == 'a\\nb', [[raw \\n stays]])\n"
        .. "print('\\65 \\x41 \\u{42} \\z  \n  C')\n"
        .. "print('a\\\nb' == 'a\\nb')\n"
        .. "a = [==[]=]==]\nprint(a)\n"
        .. "b = [====[[===[[=[]]=][====[]]===]===]====]\nprint(b)\n",
    "5\thello\ta]=]b\nfirst newline skipped\ntrue\traw \\n stays\nA A B C\ntrue\n]=\n[===[[=[]]=][====[]]===]===\n",
    "literals and long brackets"
)

expectOutput(
    "--[[ hidden\nprint(1) ]] print(2) --[==[ x ]] ]==]\nprint(3)\n--[= not a long comment\nprint(4)",
    "2\n3\n4\n",
    "long and short comments"
)

expectOutput(
    "print(string.sub('123456789',2,4), string.sub('123456789',-4), string.sub('abc',0,0))\n"
        .. "print(string.sub('123456789',7,6) == '', string.sub('123456789',-10,10))\n"
        .. "print(string.byte('\\0a\\255',1,3))\n"
        .. "print(string.byte('hi',-3), string.byte('hi',9,10), select('#', string.byte('hi',2,1)))\n"
        .. "print(string.char(0,97,255) == '\\0a\\255', string.char() == '')\n"
        .. "print(string.rep('ab',3), string.rep('x',0) == '', string.rep('',10) == '')\n"
        .. "print(string.lower('AB\\0C') == 'ab\\0c', string.upper('ab\\0c') == 'AB\\0C')\n"
        .. "print(string.reverse('ab\\0') == '\\0ba', string.reverse(''))\n"
        .. "print(string.len(''), string.len('\\0\\0'), string.len(123))\n"
        .. "print(('abc'):sub(2), ('abc'):byte(2), ('a'):rep(3))\n",
    "234\t6789\t\ntrue\t123456789\n0\t97\t255\nnil\tnil\t0\ntrue\ttrue\nababab\ttrue\ttrue\ntrue\ttrue\ntrue\t\n0\t2\t3\nbc\t98\taaa\n",
    "string byte, char, sub, rep, case and length"
)

expectOutput(
    "print(pcall(function() return string.byte(string.rep('a', 20000), 1, -1) end))\n"
        .. "print(pcall(function() return string.char(256) end))\n"
        .. "print(pcall(function() return string.char(-1) end))\n"
        .. "print(pcall(function() return string.rep('x', 2e9) end))\n"
        .. "print(pcall(string.len))\nprint(pcall(string.sub, 'a'))\nprint(pcall(string.byte, {}))",
    "false\tcase:1: stack overflow (string slice too long)\n"
        .. "false\tcase:2: invalid argument #1 to 'char' (invalid value)\n"
        .. "false\tcase:3: invalid argument #1 to 'char' (invalid value)\n"
        .. "false\tcase:4: resulting string too large\n"
        .. "false\tmissing argument #1 to 'len' (string expected)\n"
        .. "false\tmissing argument #2 to 'sub' (number expected)\n"
        .. "false\tinvalid argument #1 to 'byte' (string expected, got table)\n",
    "string function errors"
)

expectOutput(
    "print(string.format('%d %i %u %o %x %X', -1.5, 2, -1, 8, 255, 255))\n"
        .. "print(string.format('%c%c%c', 65, 0, 255) == 'A\\0\\255')\n"
        .. "print(string.format('%5.2f|%-5d|%010d', 3.14159, 42, 23))\n"
        .. "print(string.format('%e %E', 1.5, -1.5))\n"
        .. "print(string.format('%g %G', 0.0001, 1e20))\n"
        .. "print(string.format('%% %s %s', 'x', 12))\n"
        .. "print(string.format('%q', 'x'), string.format('%q', '\\0') == '\"\\\\000\"')\n"
        .. "print(string.format('%q', '\\0') == '\"\\\\000\"', string.format('%q', '\\r') == '\"\\\\r\"')\n"
        .. "print(string.format('\\0%c\\0%c%x\\0', string.byte('\\xe4'), string.byte('b'), 140) == '\\0\\xe4\\0b8c\\0')\n"
        .. "print(string.format('%*', 1/3), string.format('%*', true))\n"
        .. "print(string.format('%*', setmetatable({}, { __tostring = function() return 'ok' end })))\n"
        .. "print(string.format('%*', 'a\\0b') == 'a\\0b')\n"
        .. "print(string.format(''))\n",
    "-1 2 18446744073709551615 10 ff FF\n"
        .. "true\n"
        .. " 3.14|42   |0000000023\n"
        .. "1.500000e+00 -1.500000E+00\n"
        .. "0.0001 1E+20\n"
        .. "% x 12\n"
        .. '"x"\ttrue\n'
        .. "true\ttrue\n"
        .. "true\n"
        .. "0.3333333333333333\ttrue\n"
        .. "ok\n"
        .. "true\n"
        .. "\n",
    "string.format specifiers"
)

expectOutput(
    "print(pcall(string.format, '%?', 1))\n"
        .. "print(pcall(string.format, '%##################d', 1))\n"
        .. "print(pcall(string.format, '%.123d', 1))\n"
        .. "print(pcall(string.format, '%5*d', 1, 2))\n"
        .. "print(pcall(string.format, '%s', {}))\n"
        .. "print(pcall(string.format, '%d', 'x'))\n"
        .. "print(pcall(string.format, '%q', true))\n"
        .. "print(pcall(string.format, '%*'))\n"
        .. "print(pcall(string.format, '%', 1))\n"
        .. "print(pcall(string.format, '%5', 1))\n"
        .. "print(pcall(string.format, '%\\0d', 1))\n"
        .. "print(pcall(string.format))",
    "false\tinvalid option '%?' to 'format'\n"
        .. "false\tinvalid format (repeated flags)\n"
        .. "false\tinvalid format (width or precision too long)\n"
        .. "false\t'%*' does not take a form\n"
        .. "false\tinvalid argument #2 to 'format' (string expected, got table)\n"
        .. "false\tinvalid argument #2 to 'format' (number expected, got string)\n"
        .. "false\tinvalid argument #2 to 'format' (string expected, got boolean)\n"
        .. "false\tmissing argument #2\n"
        .. "false\tinvalid option '%\n"
        .. "false\tinvalid option '%\n"
        .. "false\tinvalid option '%\n"
        .. "false\tmissing argument #1 to 'format' (string expected)\n",
    "string.format errors"
)

expectOutput(
    "print(tostring(0), tostring(0/-1), tostring(1/0), tostring(-1/0), tostring(0/0))\n"
        .. "print(tostring(1), tostring(42), tostring(-4294967296), tostring(9007199254740991))\n"
        .. "print(tostring(0.1), tostring(-0.17), tostring(1e+30), tostring(-1e+24))\n"
        .. "print(tostring(5.4536123983019448e-311), tostring(4.9406564584124654e-324))\n"
        .. "print(tostring(3.6984408976312836e+19), tostring(3.0517578125e-05))\n"
        .. "print(tonumber('0x10'), tonumber('0x1p4'), tonumber(' 10 '), tonumber('0b11'))\n"
        .. "print(tonumber('1\\0junk'), tonumber('ff', 16), tonumber('10', 2), tonumber('z', 36))\n"
        .. "print(tonumber('-1', 16), tonumber(nil), tonumber(true))\n"
        .. "print(tonumber(tostring(1e30)) == 1e30, tonumber(tostring(0.1)) == 0.1, tonumber(tostring(-0)) == 0)\n"
        .. "print(pcall(tonumber))\n"
        .. "print(pcall(tonumber, '10', 37))\n"
        .. "print(pcall(tonumber, '10', 'x'))\n"
        .. "print(pcall(tonumber, {}, 2))\n",
    "0\t-0\tinf\t-inf\tnan\n"
        .. "1\t42\t-4294967296\t9007199254740991\n"
        .. "0.1\t-0.17\t1e+30\t-1e+24\n"
        .. "5.453612398302e-311\t5e-324\n"
        .. "36984408976312840000\t0.000030517578125\n"
        .. "16\t16\t10\tnil\n"
        .. "1\t255\t2\t35\n"
        .. "18446744073709552000\tnil\tnil\n"
        .. "true\ttrue\ttrue\n"
        .. "false\tmissing argument #1\n"
        .. "false\tinvalid argument #2 to 'tonumber' (base out of range)\n"
        .. "false\tinvalid argument #2 to 'tonumber' (number expected, got string)\n"
        .. "false\tinvalid argument #1 to 'tonumber' (string expected, got table)\n",
    "tostring and tonumber"
)

expectOutput(
    "print(#string.split('abc', ''), #string.split('', ''))\n"
        .. "local function show(parts) return #parts, table.concat(parts, '|') end\n"
        .. "print(show(string.split('abc', 'b')))\n"
        .. "print(show(string.split('abc', 'c')))\n"
        .. "print(show(string.split('a,b,c')))\n"
        .. "print(show(string.split('', ',')))\n"
        .. "print(show(string.split(',', ',')))\n"
        .. "print(show(string.split('aaaa', 'aa')))\n"
        .. "print(show(string.split('aaa', 'aa')))\n"
        .. "print(show(string.split('abababa', 'aba')))\n"
        .. "print(show(string.split('aabaab', 'ab')))\n"
        .. "print(show(string.split('abc', 'abcd')))\n"
        .. "print(show(string.split('a\\0b\\0\\0c', '\\0')))\n"
        .. "print(show(string.split('a\\0\\0b\\0c', '\\0\\0')))\n"
        .. "print(pcall(string.split))",
    "3\t0\n2\ta|c\n2\tab|\n3\ta|b|c\n1\t\n2\t|\n3\t||\n2\t|a\n3\t|b|\n3\ta|a|\n1\tabc\n4\ta|b||c\n2\ta|b\0c\nfalse\tmissing argument #1 to 'split' (string expected)\n",
    "string.split"
)

expectOutput(
    'print(`hello {"world"}`, `2 + 2 = {2 + 2}`, `{1} {2} {3}`)\n'
        .. "local name = 'Luau'\n"
        .. "print(`Welcome to {\n name\n}!`)\n"
        .. "local missing\n"
        .. "print(`This {missing} does not exist`)\n"
        .. "print(`Escaped brace: \\{}`, `Escaped backslash \\\\`, `Escaped backtick \\``)\n"
        .. "print(`Backslash \\ that escapes the space`)\n"
        .. "print(`1 {`2 {`3 {4}`}`}`)\n"
        .. "print(`\\u{0041}\\t`)\n"
        .. "print(`\\0{123}\\0` == '\\000123\\0')\n"
        .. "print(`100% {5}%`, `{100}%`)\n"
        .. "local combo = {5, 2}\n"
        .. "print(`The lock combinations are: {table.concat(combo, ', ')}`)\n"
        .. "print((`abc`):sub(2))\n",
    "hello world\t2 + 2 = 4\t1 2 3\n"
        .. "Welcome to Luau!\n"
        .. "This nil does not exist\n"
        .. "Escaped brace: {}\tEscaped backslash \\\tEscaped backtick `\n"
        .. "Backslash  that escapes the space\n"
        .. "1 2 3 4\n"
        .. "A\t\n"
        .. "true\n"
        .. "100% 5%\t100%\n"
        .. "The lock combinations are: 5, 2\n"
        .. "bc\n",
    "interpolated strings"
)

expectOutput(
    "local calls = 0\n"
        .. "local function nextValue() calls += 1 return calls end\n"
        .. "print(`{nextValue()} {nextValue()} {calls}`)\n"
        .. "print(calls)\n"
        .. "local function shadowsString(string) return `Value is {string}` end\n"
        .. "print(shadowsString('hello'), shadowsString(1))",
    "1 2 2\n2\nValue is hello\tValue is 1\n",
    "interpolation evaluates each expression once in order"
)

expectOutput(
    "local s = string.rep('a', 8000)\n"
        .. "print(select('#', string.byte(s, 1, 7997)))\n"
        .. "print(pcall(function() return select('#', string.byte(s, 1, 7998)) end))\n"
        .. "print(pcall(function() return select('#', string.byte(s, 1, 7997, 1)) end))\n"
        .. "print(string.char(65.9) == 'A', string.sub(123, 2) == '23')\n"
        .. "print('a\\0b' .. 1 == 'a\\0b1', 1 .. 2 .. 3)\n"
        .. "print(#string.rep('\\0', 3))",
    "7997\n"
        .. "false\tcase:3: stack overflow (string slice too long)\n"
        .. "false\tcase:4: stack overflow (string slice too long)\n"
        .. "true\ttrue\n"
        .. "true\t123\n"
        .. "3\n",
    "string limits, coercion and NUL concatenation"
)

expectError(
    'local x = "a\\\nb"\nx.y = 1',
    "case:3: attempt to index string with 'y'",
    "an escaped newline advances the source line"
)
expectError(
    "local x = [[\na\nb]]\nx.y = 1",
    "case:4: attempt to index string with 'y'",
    "a long string advances the source line"
)

expectOutput(
    "print(pcall(string.rep, 'x', 1/0))\n"
        .. "print(pcall(string.rep, 'x', 2147483648))\n"
        .. "print(pcall(string.rep, 'x', -2147483649))\n"
        .. "print(select('#', string.byte('abc', 1, 2147483648)))\n"
        .. "print(select('#', string.byte('abc', 1, 1/0)))\n"
        .. "print(select('#', string.byte('abc', 2147483648)))\n"
        .. "print(string.sub('abc', 2147483647.9) == '', select('#', select(2147483647.9, 5, 6)))\n"
        .. "print(pcall(string.char, 0/0))\n"
        .. "print(pcall(tonumber, '10', 0/0))\n"
        .. "print(pcall(tonumber, '10', 1/0))\n"
        .. "local big = string.char(table.unpack(table.create(7999, 65)))\n"
        .. "print(#big, big:sub(1, 3))",
    "true\t\n"
        .. "true\t\n"
        .. "true\t\n"
        .. "0\n"
        .. "0\n"
        .. "0\n"
        .. "true\t0\n"
        .. "false\tinvalid argument #1 to 'char' (invalid value)\n"
        .. "false\tinvalid argument #2 to 'tonumber' (base out of range)\n"
        .. "false\tinvalid argument #2 to 'tonumber' (base out of range)\n"
        .. "7999\tAAA\n",
    "out-of-range numbers convert like luaL_checkinteger"
)

print("strings: ok")
