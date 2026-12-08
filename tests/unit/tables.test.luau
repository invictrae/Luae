local Luae = require("../../src")
local lune = require("../../src/hosts/lune")

local function newAdapter(): (any, { string })
    local lines = {}
    local adapter = table.clone(lune)
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    return adapter, lines
end

local function scriptFor(source: string): any
    local adapter = newAdapter()
    local state = Luae.createState(adapter)
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    return script
end

local function expectOutput(source: string, expected: string, label: string?)
    local adapter, lines = newAdapter()
    local state = Luae.createState(adapter)
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == true, string.format("%s: %s", label or source, tostring(value)))
    local text = table.concat(lines)
    assert(text == expected, string.format("%s: expected %q, got %q", label or source, expected, text))
end

local function expectError(source: string, expected: string, label: string?)
    local script = scriptFor(source)
    local ok, value = script:run()
    assert(ok == false, string.format("%s: expected an error", label or source))
    assert(value == expected, string.format("%s: expected %q, got %q", label or source, expected, tostring(value)))
end

expectOutput(
    "local t = {1, 2, 3, nil, 5}\nlocal s = 0\nfor k, v in t do s += v end\nprint(s)",
    "11\n",
    "builtin iteration skips holes"
)
expectOutput(
    "local t = {1, 2, 3, nil, 5}\nlocal s = 0\nfor k, v in pairs(t) do s += v end\nprint(s)",
    "11\n",
    "pairs traversal"
)
expectOutput(
    "local t = {1, 2, 3, nil, 5}\nlocal s = 0\nfor k, v in ipairs(t) do s += v end\nprint(s)",
    "6\n",
    "ipairs stops at the first hole"
)
expectOutput(
    "local function iter(state, index)\nindex += 1\nif index <= state.n then return index, state[index] end\nend\n"
        .. "local s = 0\nfor i, v in iter, {1, 2, 3, n = 3}, 0 do s += v end\nprint(s)",
    "6\n",
    "iterator triple"
)
expectOutput(
    "local t = {1, 2}\nfor k, v, a, b in t do print(a == nil and b == nil) end",
    "true\ntrue\n",
    "extra loop variables are nil"
)
expectOutput(
    "local f = {}\nfor i, v in ipairs({4, 5}) do f[#f + 1] = function() return v end end\nprint(f[1](), f[2]())",
    "4\t5\n",
    "each iteration closes its own loop variables"
)
expectOutput(
    "local s = 0\nfor i, v in ipairs({1, 2, 3, 4}) do\nif i == 2 then continue end\nif i == 4 then break end\ns += v\nend\nprint(s)",
    "4\n",
    "break and continue inside a generic for"
)
expectOutput("for k in {} do print(k) end print('done')", "done\n", "empty table iteration")
expectOutput(
    "local t = {a = 1, b = 2, c = 3}\nlocal n = 0\nfor k in t do t[k] = nil n += 1 end\nprint(n, next(t) == nil)",
    "3\ttrue\n",
    "deleting the current key during builtin iteration"
)
expectError("for x in 42 do end", "case:1: attempt to iterate over a number value", "non-iterable value")
expectError("for x in nil do end", "case:1: attempt to iterate over a nil value", "nil is not iterable")
expectError("for x in 'text' do end", "case:1: attempt to iterate over a string value", "strings are not iterable")

expectOutput("print(tostring(nil), tostring(true), tostring(12))", "nil\ttrue\t12\n", "tostring primitives")
expectOutput("print(pcall(tostring))", "false\tmissing argument #1\n", "tostring requires an argument")
expectOutput(
    "repeat\nfor k in {1} do continue end\nlocal x = 1\nuntil x == 1\nprint('done')",
    "done\n",
    "a nested generic-for continue does not count as the repeat continue"
)
expectOutput(
    "repeat\nfor i = 1, 1 do continue end\nlocal x = 1\nuntil x == 1\nprint('done')",
    "done\n",
    "a nested numeric-for continue does not count as the repeat continue"
)
expectOutput(
    "local t = {}\nrawset(t, 'a', 1)\nprint(rawget(t, 'a'), rawlen({1, 2, 3}), rawlen('abc'), rawequal(t, t), rawequal({}, {}))",
    "1\t3\t3\ttrue\tfalse\n",
    "raw access"
)
expectOutput("print(pcall(rawset, {}, nil, 1))", "false\ttable index is nil\n", "nil table key")
expectOutput("print(pcall(rawset, {}, 0 / 0, 1))", "false\ttable index is NaN\n", "NaN table key")
expectOutput("print(pcall(rawget, {}))", "false\tmissing argument #2\n", "rawget requires a key")
expectOutput("print(pcall(rawset, {}, 1))", "false\tmissing argument #3\n", "rawset requires a value")
expectOutput("print(pcall(next, {1, 2}, 99))", "false\tinvalid key to 'next'\n", "invalid next key")
expectOutput(
    "print(pcall(function() local t = table.freeze({}) t[1] = 1 end))",
    "false\tcase:1: attempt to modify a readonly table\n",
    "readonly write"
)

expectOutput(
    "local a = {}\ntable.insert(a, 10)\ntable.insert(a, 2, 20)\ntable.insert(a, 1, -1)\ntable.insert(a, 40)\n"
        .. "table.insert(a, table.getn(a) + 1, 50)\ntable.insert(a, 2, -2)\n"
        .. "print(table.remove(a, 1), table.remove(a, 1), table.remove(a, 1), table.remove(a, 1), "
        .. "table.remove(a, 1), table.remove(a, 1), table.remove(a, 1))",
    "-1\t-2\t10\t20\t40\t50\n",
    "insert and remove sequence"
)
expectOutput(
    "print(pcall(table.insert, {}, 1, 2, 3))",
    "false\twrong number of arguments to 'insert'\n",
    "insert arity"
)
expectOutput(
    "print(table.concat({'a', 'b', 'c'}, ','), table.concat({}), table.concat({1, 2, 3}, 9), "
        .. "table.concat({'a', 'b', 'c'}, ',', 2))",
    "a,b,c\t\t19293\tb,c\n",
    "concat forms"
)
expectOutput(
    "print(pcall(table.concat, {1, {}}))",
    "false\tinvalid value (table) at index 2 in table for 'concat'\n",
    "concat rejects table values"
)
expectOutput(
    "print(table.find({'a', 'b'}, 'b'), table.find({[2] = true}, true, 2), table.find({}, 'x'))",
    "2\t2\tnil\n",
    "find over array and hash"
)
expectOutput(
    "print(pcall(table.find, {1}, 1, 0))",
    "false\tinvalid argument #3 to 'find' (index out of range)\n",
    "find start"
)
expectOutput(
    "local p = table.pack(1, nil, 3)\nprint(p.n, p[1], p[3])\nprint(table.unpack({1, 2, 3}))",
    "3\t1\t3\n1\t2\t3\n",
    "pack and unpack"
)
expectOutput("print(select('#', table.unpack({1, 2}, 2, 1)))", "0\n", "empty unpack range")
expectOutput(
    "print(pcall(table.unpack, table.create(8000, 0)))",
    "false\ttoo many results to unpack\n",
    "unpack result limit through pcall"
)
expectError(
    "local b = table.create(8000, 0)\nreturn table.unpack(b)",
    "case:2: too many results to unpack",
    "unpack result limit names the caller"
)
expectOutput(
    "local c = table.create(5)\nlocal d = table.create(3, 'x')\nprint(#c, #d, table.concat(d, ','))",
    "0\t3\tx,x,x\n",
    "create"
)
expectOutput(
    "print(pcall(table.create, -1))",
    "false\tinvalid argument #1 to 'create' (size out of range)\n",
    "create size"
)
expectOutput("print(pcall(table.create, 1e9))", "false\ttable overflow\n", "create overflow")
expectOutput("local c = {1, 2, a = 3}\ntable.clear(c)\nprint(#c, next(c) == nil)", "0\ttrue\n", "clear")
expectOutput(
    "local t = {a = 1}\nprint(table.isfrozen(t))\nlocal f = table.freeze(t)\nprint(f == t, table.isfrozen(t))\n"
        .. "local c = table.clone(t)\nprint(c.a, table.isfrozen(c))\nprint(pcall(table.freeze, t))\nprint(pcall(table.clear, t))",
    "false\ntrue\ttrue\n1\tfalse\nfalse\tinvalid argument #1 to 'freeze' (table is already frozen)\n"
        .. "false\tattempt to modify a readonly table\n",
    "freeze, isfrozen and clone"
)
expectOutput(
    "print(table.getn({1, 2, 3}), table.getn({[-1] = 2}))\n"
        .. "print(table.maxn({[1000] = true}), table.maxn({[-100] = 1}), table.maxn({[24.5] = 3}))\n"
        .. "print(table.foreach({x = 90}, function(k, v) if k == 'x' then return v end end))\n"
        .. "print(table.foreachi({'a', 'b', 'c'}, function(i, v) if i == 2 then return v end end))",
    "3\t0\n1000\t0\t24.5\n90\nb\n",
    "getn, maxn, foreach and foreachi"
)

expectOutput(
    [[
local function eqT(a, b)
    for k, v in pairs(a) do assert(b[k] == v) end
    for k, v in pairs(b) do assert(a[k] == v) end
end
local a = table.move({10, 20, 30}, 1, 3, 2)
eqT(a, {10, 10, 20, 30})
a = table.move({10, 20, 30}, 2, 3, 1)
eqT(a, {20, 30, 30})
a = {}
assert(table.move({10, 20, 30}, 1, 3, 1, a) == a)
eqT(a, {10, 20, 30})
a = {}
assert(table.move({10, 20, 30}, 1, 0, 3, a) == a)
eqT(a, {})
a = {1, 2, 3, 4, 5}
table.move({10}, 1, 3, 2, a)
eqT(a, {1, 10, nil, nil, 5})
a = {["0"] = "keep", [0] = "clear"}
table.move({}, -100, 100, -100, a)
eqT(a, {["0"] = "keep"})
a = {[-100] = "left", [20] = "hole", [100] = "right", [500] = "outside"}
table.move(a, -100, 100, -99, a)
eqT(a, {[-100] = "left", [-99] = "left", [21] = "hole", [101] = "right", [500] = "outside"})
a = {1, 2, 3}
table.move({[1] = "first", [10000000] = "last"}, 1, 10000000, 2, a)
eqT(a, {1, "first", [10000001] = "last"})
a = {}
table.move({[1] = "first", [10000000] = "last"}, 1, 10000000, 1, a)
eqT(a, {[1] = "first", [10000000] = "last"})
local maxI = 2147483647
local minI = -2147483648
a = table.move({[maxI] = 100}, maxI, maxI, minI)
eqT(a, {[minI] = 100, [maxI] = 100})
a = table.move({[minI] = 1, [minI + 50] = 2, [minI + 100] = 3}, minI, minI + 100, -100, {})
eqT(a, {[-100] = 1, [-50] = 2, [0] = 3})
print("move ok")
]],
    "move ok\n",
    "move ranges, overlap and fringes"
)
expectOutput(
    "print(pcall(table.move, {}, 0, 2147483647, 1))",
    "false\tinvalid argument #3 to 'move' (too many elements to move)\n",
    "move too many"
)
expectOutput(
    "print(pcall(table.move, {}, 1, 2147483647, 2))",
    "false\tinvalid argument #4 to 'move' (destination wrap around)\n",
    "move wrap"
)
expectOutput("print(pcall(table.move, {}, 1, 2147483647, 1))", "false\ttable overflow\n", "move overflow")
expectOutput(
    "print(pcall(table.move, table.freeze({}), 1, 1, 1))",
    "false\tattempt to modify a readonly table\n",
    "move readonly"
)
expectOutput(
    "print(pcall(table.move, {}, 2, 3, 4, 'foo'))",
    "false\tinvalid argument #5 to 'move' (table expected, got string)\n",
    "move destination type"
)

expectOutput(
    "local k = 'x'\nlocal t = {[k] = 1, y = 2, 3, 4, a = 1, a = 2}\nprint(t.x, t.y, t[1], t[2], t.a)",
    "1\t2\t3\t4\t2\n",
    "constructor order and duplicates"
)
expectOutput(
    "local function f() return 7, 8, 9 end\nlocal t = {1, f()}\nprint(#t, t[1], t[2], t[3], t[4])",
    "4\t1\t7\t8\t9\n",
    "constructor multret tail"
)
expectError("return {[nil] = 'x'}", "case:1: table index is nil", "constructor nil key")
expectError("local t = {} t[0 / 0] = 1", "case:1: table index is NaN", "constructor NaN key")
expectOutput("local t = {} print(t[nil])", "nil\n", "nil key reads are allowed")

print("tables: ok")
