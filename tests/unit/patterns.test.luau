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

expectOutput(
    "print(string.find('abcabc', 'bc'))\n"
        .. "print(string.find('abcabc', 'bc', 3))\n"
        .. "print(string.find('abcabc', 'b.'))\n"
        .. "print(string.find('abcabc', '(b)(c)'))\n"
        .. "print(string.find('abc', '()b'))\n"
        .. "print(string.find('abc', '^b'))\n"
        .. "print(string.find('', ''))\n"
        .. "print(string.find('abc', '', 4), string.find('abc', '', 5))\n"
        .. "print(string.match('abc', ''), string.match('abc', '', 4) == '')\n"
        .. "print(string.match('alo xyzK', '(%w+)K'))\n"
        .. "print(string.match('abc def', '^(((.).).* (%w*))$'))\n"
        .. "print(string.match('abc', '()b()'))\n",
    "2\t3\n5\t6\n2\t3\n2\t3\tb\tc\n2\t2\t2\nnil\n1\t0\n4\tnil\n\ttrue\nxyz\nabc def\tab\ta\tdef\n2\t3\n",
    "find and match captures"
)

expectOutput(
    "local t = {}\n"
        .. "for a, b in string.gmatch('a1 b2', '(%a)(%d)') do t[#t + 1] = a .. b end\n"
        .. "print(table.concat(t, ','))\n"
        .. "local n = 0\n"
        .. "for i in string.gmatch('abcde', '()') do n = i end\n"
        .. "print(n)\n"
        .. "local p = {}\n"
        .. "for i in string.gmatch('xuxx uu ppar r', '()(.)%2') do p[#p + 1] = i end\n"
        .. "print(table.concat(p, ','))\n"
        .. "local f = {}\n"
        .. "for k in string.gmatch('alo alo th02 is 1hat', '()%f[%w%d]') do f[#f + 1] = k end\n"
        .. "print(table.concat(f, ','))\n",
    "a1,b2\n6\n3,6,9\n1,5,9,14,17\n",
    "gmatch iterator values"
)

expectOutput(
    "print(string.find('a\\0o a\\0o a\\0o', 'a\\0o', 2))\n"
        .. "print(string.find('a\\0a\\0a\\0a\\0\\0ab', '\\0ab', 2))\n"
        .. "print(string.find('a\\0o a\\0o a\\0o', 'a%\\0o'))\n"
        .. "print(string.match('abc\\0efg\\0\\1e\\1g', '%b\\0\\1') == '\\0efg\\0\\1e\\1')\n"
        .. "print(string.match('ab\\0\\1\\2c', '[\\0-\\2]+') == '\\0\\1\\2')\n"
        .. "print(string.find('abc\\0\\0', '\\0.') == 4)\n"
        .. "print(string.match('abc\\0\\0\\0', '%\\0+') == '\\0\\0\\0')\n"
        .. "print(string.match('abc\\0\\0\\0', '%\\0%\\0?') == '\\0\\0')\n",
    "5\t7\n9\t11\n1\t3\ntrue\ntrue\ntrue\ntrue\ntrue\n",
    "NUL bytes and balanced matches"
)

expectOutput(
    "print(string.match('  \\n\\r*&\\n\\r   xuxu  \\n\\n', '%g%g%g+'))\n"
        .. "print(string.match('0alo alo', '%x*'), string.match('alo alo', '%C+'))\n"
        .. "print(string.match('a1 Z', '%a'), string.match('a1 Z', '%A'))\n"
        .. "print(string.match('a1', '%d'), string.match('a1', '%D'))\n"
        .. "print(string.match('a1', '%w'), string.match('a1', '%W'))\n"
        .. "print(string.match('a1', '%s') == nil, string.match('a ', '%S'))\n"
        .. "print(string.match('aB', '%u'), string.match('aB', '%l'))\n"
        .. "print(string.match('a.b', '%p'))\n"
        .. "print(string.match('a\\0', '%z') == '\\0', string.match('a', '%Z'))\n"
        .. "print(string.match('a\\0b', '[^%z]'))\n"
        .. "print(string.match('um caracter ? extra', '[^%sa-z]'))\n"
        .. "print(string.match(']]]xb', '[^]]'))\n"
        .. "print(string.match('abc', '[a-]'), string.match('-abc', '[a-]'))\n"
        .. "print(string.match('%]', '[]%%]'))\n",
    "xuxu\n0a\talo alo\na\t1\n1\ta\na\tnil\ntrue\ta\nB\ta\n.\ntrue\ta\na\n?\nx\na\t-\n%\n",
    "character classes and sets"
)

expectOutput(
    "print(string.match('aaab', 'a*'), string.match('aaa', '^.*$'))\n"
        .. "print(string.match('aaa', 'b*') == '', string.match('aaa', 'ab*a'))\n"
        .. "print(string.match('aaa', 'a+'), string.match('aaa', 'b+'))\n"
        .. "print(string.match('aaab', 'a-') == '', string.match('aaa', '^.-$'))\n"
        .. "print(string.match('aabaaabaaabaaaba', 'b.*b'), string.match('aabaaabaaabaaaba', 'b.-b'))\n"
        .. "print(string.match('a$a', '.$'), string.match('a$a', '.%$'), string.match('a$a', '.$.'))\n"
        .. "print(string.match('a$a', '$') == '', string.match('aaab', 'a?b'))\n",
    "aaa\taaa\ntrue\taa\naaa\tnil\ntrue\taaa\nbaaabaaabaaab\tbaaab\na\ta$\ta$a\ntrue\tab\n",
    "quantifiers and anchors"
)

expectOutput(
    "print(string.gsub('ülo ülo', 'ü', 'x'))\n"
        .. "print(string.gsub('  alo alo  ', '^%s*(.-)%s*$', '%1'))\n"
        .. "print(string.gsub('abc=xyz', '(%w*)(%p)(%w+)', '%3%2%1-%0'))\n"
        .. "print(string.gsub('abc', '%w', '%1%0'))\n"
        .. "print(string.gsub('áéí', '$', '\\0óú') == 'áéí\\0óú')\n"
        .. "print(string.gsub('', '^', 'r'), string.gsub('abc', '', '-'))\n"
        .. "print(string.gsub('a b c', ' ', 5), string.gsub('a b', ' ', '<%%>'))\n"
        .. "print(string.gsub('alo alo', '()[al]', '%1'))\n",
    "xlo xlo\t2\nalo alo\t1\nxyz=abc-abc=xyz\t1\naabbcc\t3\ntrue\nr\t-a-b-c-\t4\na5b5c\ta<%>b\t1\n12o 56o\t4\n",
    "gsub string replacements"
)

expectOutput(
    "print(string.gsub('alo alo', '(.)', {a = 'AA', l = ''}))\n"
        .. "print(string.gsub('alo alo', '.', {}))\n"
        .. "print(string.gsub('alo alo', '(.).', {a = 'AA', l = 'K'}))\n"
        .. "print(string.gsub('a b c', ' ', {[' '] = '_'}))\n"
        .. "local t = setmetatable({}, {__index = function(_, s) return s:upper() end})\n"
        .. "print(string.gsub('a alo b hi', '%w%w+', t))\n"
        .. "print(string.gsub('x and x and x', 'x', function() return nil end))\n"
        .. "print(string.gsub('a b c', ' ', function(m) return '[' .. m .. ']' end))\n"
        .. "print(string.gsub('a b c', ' ', function() return false end))\n"
        .. "print(string.gsub('a b c', ' ', function() return 7 end))\n"
        .. "print(pcall(string.gsub, 'a b', ' ', function() return {} end))\n"
        .. "print(pcall(string.gsub, 'alo', '(%1)', 'a'))\n"
        .. "print(pcall(string.gsub, 'alo', '(%0)', 'a'))\n"
        .. "print(pcall(string.gsub, 'a)b', ')', 'x'))\n",
    "AAo AAo\t7\nalo alo\t7\nAAo AAo\t3\na_b_c\t2\na ALO b HI\t2\nx and x and x\t3\n"
        .. "a[ ]b[ ]c\t2\na b c\t2\na7b7c\t2\nfalse\tinvalid replacement value (a table)\n"
        .. "false\tinvalid capture index %1\nfalse\tinvalid capture index %0\nfalse\tinvalid pattern capture\n",
    "gsub table and function replacements"
)

expectOutput(
    "local function err(f, ...)\n"
        .. "  local _, message = pcall(f, ...)\n"
        .. "  return message\n"
        .. "end\n"
        .. "print(err(string.find, 'a', '(.') )\n"
        .. "print(err(string.find, 'a', '.)'))\n"
        .. "print(err(string.find, 'a', '[a'))\n"
        .. "print(err(string.find, 'a', '[]'))\n"
        .. "print(err(string.find, 'a', '[^]'))\n"
        .. "print(err(string.find, 'a', '[a%]'))\n"
        .. "print(err(string.find, 'a', '[a%'))\n"
        .. "print(err(string.find, 'a', '%b'))\n"
        .. "print(err(string.find, 'a', '%ba'))\n"
        .. "print(err(string.find, 'a', '%'))\n"
        .. "print(err(string.find, 'a', '%f'))\n"
        .. "print(err(string.find, 'a', '%2'))\n"
        .. "print(err(string.gsub, 'a b', ' ', '%'))\n"
        .. "print(err(string.gsub, 'a b', ' ', '%2'))\n",
    "unfinished capture\ninvalid pattern capture\nmalformed pattern (missing ']')\n"
        .. "malformed pattern (missing ']')\nmalformed pattern (missing ']')\nmalformed pattern (missing ']')\n"
        .. "malformed pattern (missing ']')\nmalformed pattern (missing arguments to '%b')\n"
        .. "malformed pattern (missing arguments to '%b')\nmalformed pattern (ends with '%')\n"
        .. "missing '[' after '%f' in pattern\ninvalid capture index %2\n"
        .. "invalid use of '%' in replacement string\ninvalid capture index\n",
    "malformed patterns"
)

expectOutput(
    "local a = string.rep('a', 300000)\n"
        .. "print(string.find(a, '^a*.?$') ~= nil, string.find(a, '^a*.?b$') == nil)\n"
        .. "print(string.find(a, '^a-.?$') == 1)\n"
        .. "local start = string.find(a, 'a+', -3)\n"
        .. "print(start)\n",
    "true\ttrue\ntrue\n299998\n",
    "long subjects"
)

expectOutput(
    "print(pcall(string.find, string.rep('a', 400), string.rep('a*', 300) .. 'b'))\n"
        .. "print(pcall(string.find, string.rep('a', 40), string.rep('(', 33) .. 'a' .. string.rep(')', 33)))\n"
        .. "print(string.find(string.rep('a', 100), string.rep('a*', 100) .. 'a'))\n",
    "false\tpattern too complex\nfalse\ttoo many captures\n1\t100\n",
    "pattern limits"
)

expectOutput(
    "print(pcall(string.gsub, 'a', 'a'))\n"
        .. "print(pcall(string.gsub, 'a', 'a', nil))\n"
        .. "print(pcall(string.gsub, 'a', 'a', true))\n"
        .. "print(pcall(string.gsub, 'a', 'a', nil, 'x'))\n",
    "false\tmissing argument #3 to 'gsub' (string/function/table expected)\n"
        .. "false\tinvalid argument #3 to 'gsub' (string/function/table expected, got nil)\n"
        .. "false\tinvalid argument #3 to 'gsub' (string/function/table expected, got boolean)\n"
        .. "false\tinvalid argument #4 to 'gsub' (number expected, got string)\n",
    "gsub argument errors"
)

expectOutput(
    "local co = coroutine.create(function()\n"
        .. "  print(pcall(function()\n"
        .. "    return string.gsub('a', 'a', function(c) coroutine.yield() return c end)\n"
        .. "  end))\n"
        .. "end)\n"
        .. "print(coroutine.resume(co))\n",
    "false\tattempt to yield across metamethod/C-call boundary\ntrue\n",
    "replacement callbacks cannot yield"
)

print("patterns: ok")
