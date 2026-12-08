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
    "print(string.find('abcabc', 'bc'))\nprint(string.find('abcabc', 'bc', 3))\n"
        .. "print(string.find('abcabc', 'a', -3))\nprint(string.find('abc', 'a', 0))\n"
        .. "print(string.find('abc', 'a', -10))\nprint(string.find('abc', 'z'))\n"
        .. "print(string.find('', ''))\nprint(pcall(string.find, 'x'))",
    "2\t3\n5\t6\n4\t4\n1\t1\n1\t1\nnil\n1\t0\nfalse\tmissing argument #2 to 'find' (string expected)\n",
    "plain find"
)

print("strings: ok")
