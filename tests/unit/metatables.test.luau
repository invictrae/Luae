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

local function scriptFor(source: string, options: any?): any
    local adapter = newAdapter()
    local state = Luae.createState(adapter, options)
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    return script
end

local function expectOutput(source: string, expected: string, label: string?, options: any?)
    local adapter, lines = newAdapter()
    local state = Luae.createState(adapter, options)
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
    "local t = {}\nlocal mt = {}\nprint(setmetatable(t, mt) == t, getmetatable(t) == mt)\n"
        .. "setmetatable(t, nil)\nprint(getmetatable(t))\nprint(getmetatable({}))",
    "true\ttrue\nnil\nnil\n",
    "install, read back and remove"
)

expectOutput(
    "local t = setmetatable({}, { __metatable = 'locked' })\nprint(getmetatable(t))\n"
        .. "local u = newproxy(true)\ngetmetatable(u).__metatable = false\nprint(getmetatable(u))",
    "locked\nfalse\n",
    "protection hides the metatable"
)

expectOutput(
    "local mt = {}\nlocal t = setmetatable({}, mt)\nprint(getmetatable(t) == mt)\nmt.__metatable = 'now'\n"
        .. "print(getmetatable(t))\nmt.__metatable = nil\nprint(getmetatable(t) == mt)",
    "true\nnow\ntrue\n",
    "protection is read on every call"
)

expectError(
    "local t = setmetatable({}, {})\ngetmetatable(t).__metatable = 'x'\nsetmetatable(t, {})\n",
    "case:3: cannot change a protected metatable",
    "setmetatable refuses a protected metatable"
)
expectOutput(
    "local t = setmetatable({}, {})\ngetmetatable(t).__metatable = 'x'\nprint(pcall(setmetatable, t, {}))",
    "false\tcannot change a protected metatable\n",
    "pcall a protected setmetatable"
)

expectError("setmetatable(nil, {})\n", "case:1: invalid argument #1 to 'setmetatable' (table expected, got nil)")
expectError(
    "setmetatable({}, 1)\n",
    "case:1: invalid argument #2 to 'setmetatable' (nil or table expected, got number)"
)
expectError("getmetatable()\n", "case:1: missing argument #1")
expectOutput(
    "print(pcall(newproxy, 1))\nprint(getmetatable(newproxy()))\nprint(getmetatable(newproxy(false)))\n"
        .. "print(getmetatable(newproxy(nil)))\nprint(typeof(newproxy()))",
    "false\tinvalid argument #1 to 'newproxy' (nil or boolean expected, got number)\nnil\nnil\nnil\nuserdata\n",
    "newproxy forms"
)

expectOutput(
    "local u = newproxy(true)\nlocal mt = getmetatable(u)\nmt.__index = function(_, k) return 'value:' .. k end\n"
        .. "print(u.hello)\nprint(typeof(u))",
    "value:hello\nuserdata\n",
    "newproxy metatable dispatch"
)

expectOutput(
    "local mt = { __metatable = 'x' }\nlocal t = setmetatable({}, mt)\nprint(pcall(table.freeze, t))\n"
        .. "print(pcall(table.clone, t))\nprint(table.isfrozen(t))",
    "false\tinvalid argument #1 to 'freeze' (table has a protected metatable)\n"
        .. "false\tinvalid argument #1 to 'clone' (table has a protected metatable)\nfalse\n",
    "freeze and clone refuse protected metatables"
)

expectOutput(
    "local t = setmetatable({ a = 1 }, {})\nlocal c = table.clone(t)\nprint(getmetatable(c) == getmetatable(t))\n"
        .. "table.freeze(t)\nprint(table.isfrozen(c), c.a)",
    "true\nfalse\t1\n",
    "clone copies the metatable and not the frozen flag"
)

expectOutput(
    "print(type(getmetatable('')))\nprint(getmetatable('').__metatable)",
    "table\nnil\n",
    "the string metatable is VM owned"
)

expectOutput(
    "local t = setmetatable({}, { __index = function(_, k) return k .. '!' end })\nprint(t.foo, t.bar)\n"
        .. "local base = { a = 1 }\nlocal mid = setmetatable({ b = 2 }, { __index = base })\n"
        .. "local top = setmetatable({}, { __index = mid })\nprint(top.a, top.b, top.c)\n"
        .. "local n = setmetatable({}, { __index = function(_, k) return k end })\nprint(n[nil])",
    "foo!\tbar!\n1\t2\tnil\nnil\n",
    "index chains through functions and tables"
)

expectOutput(
    "print(pcall(function() return setmetatable({}, { __index = 5 }).k end))",
    "false\tcase:1: attempt to index number with 'k'\n",
    "an invalid __index repeats with its value"
)

expectOutput(
    "local a, b = {}, {}\nsetmetatable(a, { __index = b })\nsetmetatable(b, { __index = a })\n"
        .. "print(pcall(function() return a.x end))",
    "false\tcase:4: '__index' chain too long; possible loop\n",
    "an __index loop is cut at 100 steps"
)

expectOutput(
    "local log = {}\nlocal t = setmetatable({}, { __newindex = function(_, k, v) log[k] = v end })\n"
        .. "t.a = 1\nprint(log.a, rawget(t, 'a'))\nlocal target = {}\n"
        .. "local chained = setmetatable({}, { __newindex = target })\nchained.b = 2\n"
        .. "print(target.b, rawget(chained, 'b'))\n"
        .. "local fixed = setmetatable({ x = 1 }, { __newindex = function() error('called') end })\n"
        .. "fixed.x = 2\nprint(fixed.x)",
    "1\tnil\n2\tnil\n2\n",
    "newindex functions, tables and existing keys"
)

expectOutput(
    "local a, b = {}, {}\nsetmetatable(a, { __newindex = b })\nsetmetatable(b, { __newindex = a })\n"
        .. "print(pcall(function() a.x = 1 end))",
    "false\tcase:4: '__newindex' chain too long; possible loop\n",
    "a __newindex loop is cut at 100 steps"
)

expectOutput(
    "local mt = { __add = function(a, b) return a.v + b.v end }\n"
        .. "local a, b = setmetatable({ v = 1 }, mt), setmetatable({ v = 2 }, mt)\nprint(a + b)\n"
        .. "local second = setmetatable({}, { __sub = function() return 'sub' end })\nprint(1 - second)\n"
        .. "local first = setmetatable({}, { __mul = function() return 'first' end })\n"
        .. "local other = setmetatable({}, { __mul = function() return 'second' end })\nprint(first * other)\n"
        .. "print('2' + 3)\nlocal neg = setmetatable({ v = 7 }, { __unm = function(self) return -self.v end })\n"
        .. "print(-neg)\nprint(pcall(function() return setmetatable({}, {}) + 1 end))",
    "3\nsub\nfirst\n5\n-7\nfalse\tcase:12: attempt to perform arithmetic (add) on table and number\n",
    "arithmetic metamethods and coercion"
)

expectOutput(
    "local mt = { __lt = function(a, b) return a.v < b.v end, __le = function(a, b) return a.v <= b.v end }\n"
        .. "local a, b = setmetatable({ v = 1 }, mt), setmetatable({ v = 2 }, mt)\n"
        .. "print(a < b, a <= b, b < a)\n"
        .. "local lt = { __lt = function(a, b) return a.v < b.v end }\n"
        .. "local c, d = setmetatable({ v = 1 }, lt), setmetatable({ v = 1 }, lt)\nprint(c <= d)\n"
        .. "local e = setmetatable({}, { __lt = function() return true end })\n"
        .. "local f = setmetatable({}, { __lt = function() return true end })\n"
        .. "print(pcall(function() return e < f end))\n"
        .. "print(pcall(function() return {} < 1 end))",
    "true\ttrue\tfalse\ntrue\nfalse\tcase:9: attempt to compare table < table\n"
        .. "false\tcase:10: attempt to compare table < number\n",
    "ordering metamethods need the same function on both sides"
)

expectOutput(
    "local mt = { __eq = function() return true end }\n"
        .. "local a, b = setmetatable({}, mt), setmetatable({}, mt)\nprint(a == b, a ~= b)\n"
        .. "local always = { __eq = function() return false end }\nlocal c = setmetatable({}, always)\n"
        .. "print(c == c, c ~= c)\nlocal d = setmetatable({}, { __eq = mt.__eq })\nprint(a == d)\n"
        .. "local e = setmetatable({}, { __eq = function() return true end })\nprint(a == e)\nprint(a == 1)",
    "true\tfalse\nfalse\ttrue\ntrue\nfalse\nfalse\n",
    "equality metamethod rules"
)

expectOutput(
    "local mt = { __concat = function(a, b)\n"
        .. "if type(a) == 'table' then a = a.v end\nif type(b) == 'table' then b = b.v end\nreturn a .. b\nend }\n"
        .. "local a, b = setmetatable({ v = 'a' }, mt), setmetatable({ v = 'b' }, mt)\n"
        .. "print(a .. b .. 'c')\nlocal log = {}\n"
        .. "local m1 = { __concat = function() log[#log + 1] = 'm1' return 'x' end }\n"
        .. "local m2 = { __concat = function() log[#log + 1] = 'm2' return 'y' end }\n"
        .. "local p, q = setmetatable({}, m1), setmetatable({}, m2)\n"
        .. "print(p .. q .. 'z', table.concat(log, ','))\nprint(1 .. p)\n"
        .. "print(pcall(function() return {} .. 1 end))",
    "abc\nx\tm2,m1\nx\nfalse\tcase:14: attempt to concatenate table with number\n",
    "concatenation is right associative and dispatches to either operand"
)

expectOutput(
    "local t = setmetatable({ 1, 2, 3 }, { __len = function() return 42 end })\nprint(#t)\n"
        .. "local u = newproxy(true)\ngetmetatable(u).__len = function() return 5 end\nprint(#u)\n"
        .. "print(pcall(function() return #setmetatable({}, { __len = function() return 'x' end }) end))\n"
        .. "print(pcall(function() return #setmetatable({}, { __len = 42 }) end))",
    "42\n5\nfalse\tcase:6: '__len' must return a number\nfalse\tcase:7: attempt to call a number value\n",
    "length metamethods"
)

expectOutput(
    "local t = setmetatable({}, { __call = function(_, x) return x * 2 end })\nprint(t(21))\n"
        .. "local u = newproxy(true)\ngetmetatable(u).__call = function(_, a, b) return a + b end\nprint(u(1, 2))\n"
        .. "local handler = { __call = function(_, self2, x) return x + 1 end }\n"
        .. "local bad = setmetatable({}, { __call = handler })\nprint(pcall(function() return bad(41) end))\n"
        .. "print(pcall(function() return ({})() end))",
    "42\n3\nfalse\tcase:8: attempt to call a table value\nfalse\tcase:9: attempt to call a table value\n",
    "call metamethods and their errors"
)

expectOutput(
    "local f = {}\nsetmetatable(f, { __iter = function(self)\nassert(self == f)\nreturn next, { 1, 2, 3 }\nend })\n"
        .. "local total = 0\nfor v in f do total += v end\nprint(total)\n"
        .. "local u = newproxy(true)\ngetmetatable(u).__iter = function() return next, { 4, 5 } end\n"
        .. "total = 0\nfor v in u do total += v end\nprint(total)\n"
        .. "local g = setmetatable({}, { __call = function(_, _, n) if n > 0 then return n - 1 end end })\n"
        .. "total = 0\nfor n in g, nil, 5 do total += n end\nprint(total)\n"
        .. "local none = setmetatable({}, { __iter = function() end })\n"
        .. "print(pcall(function() for x in none do end end))\n"
        .. "print(pcall(function() for x in 42 do end end))",
    "6\n3\n10\nfalse\tcase:19: attempt to call a nil value\nfalse\tcase:20: attempt to iterate over a number value\n",
    "iter metamethod order and errors"
)

expectOutput(
    "local u = newproxy(true)\ngetmetatable(u).__namecall = function(self, arg) return 42 + arg end\n"
        .. "print(u:Foo(10))\n"
        .. "local t = setmetatable({ Foo = function() return 'method' end }, { __namecall = function() return 'namecall' end })\n"
        .. "print(t:Foo())\n"
        .. "local handler = setmetatable({}, { __call = function(_, self2, arg) return 42 + arg end })\n"
        .. "local v = newproxy(true)\ngetmetatable(v).__namecall = handler\nprint(v:Bar(8))",
    "52\nmethod\n50\n",
    "namecall dispatch"
)

expectOutput(
    "local u = newproxy(true)\ngetmetatable(u).__index = {}\nprint(pcall(function() u:Nope() end))\n"
        .. "local v = newproxy(true)\ngetmetatable(v).__index = function() end\nprint(pcall(function() v:Nope() end))",
    "false\tcase:3: attempt to call missing method 'Nope' of userdata\n"
        .. "false\tcase:6: attempt to call missing method 'Nope' of userdata\n",
    "namecall missing method errors"
)

expectOutput(
    "local u = newproxy(true)\ngetmetatable(u).__index = function()\nerror('inside')\nend\n"
        .. "print(pcall(function() u:X() end))",
    "false\tcase:3: inside\n",
    "an __index error keeps its own line"
)

expectOutput(
    "local t = setmetatable({}, { __tostring = function() return 'T' end })\nprint(tostring(t))\nprint(t)\n"
        .. "local n = setmetatable({}, { __tostring = function() return 42 end })\nprint(tostring(n))\n"
        .. "print(pcall(tostring, setmetatable({}, { __tostring = function() return {} end })))\n"
        .. "print(pcall(print, setmetatable({}, { __tostring = function() return {} end })))",
    "T\nT\n42\nfalse\t'__tostring' must return a string\nfalse\t'__tostring' must return a string\n",
    "tostring metamethod"
)

expectOutput(
    "local t = setmetatable({}, { __newindex = function(self, k, v) rawset(self, k, v) end })\n"
        .. "table.freeze(t)\nprint(pcall(function() t.a = 1 end))\n"
        .. "local f = setmetatable({ x = 1 }, { __newindex = function() error('called') end })\n"
        .. "table.freeze(f)\nprint(pcall(function() f.x = 2 end))",
    "false\tattempt to modify a readonly table\nfalse\tcase:6: attempt to modify a readonly table\n",
    "readonly checks on the raw write path"
)

do
    local marker = {}
    local adapter, lines = newAdapter()
    local state = Luae.createState(adapter, {
        preFreeze = function(context: any)
            context.vectorMetatable.__type = "vec"
            context.vectorMetatable.marker = marker
        end,
    })
    local vec = lune.vector.create(1, 2, 3)
    local script = assert(
        state:createScript(
            "print(getmetatable(vec).marker == mt, typeof(vec))\nprint(vec.x, pcall(function() return vec.zz end))",
            {
                chunkName = "=case",
                capabilities = { vec = vec, mt = marker },
            }
        )
    )
    local ok, value = script:run()
    assert(ok == true, tostring(value))
    assert(table.concat(lines) == "true\tvec\n1\tfalse\tcase:2: attempt to index vec with 'zz'\n", table.concat(lines))
end

do
    local foreign = setmetatable({}, {
        __index = function()
            return 42
        end,
    })
    local adapter, lines = newAdapter()
    local state = Luae.createState(adapter)
    local script = assert(
        state:createScript(
            "local c = table.clone(foreign)\nprint(c.x)\nprint(getmetatable(c) == getmetatable(foreign))",
            {
                chunkName = "=case",
                capabilities = { foreign = foreign },
            }
        )
    )
    local ok, value = script:run()
    assert(ok == true, tostring(value))
    assert(table.concat(lines) == "42\ntrue\n", table.concat(lines))
end

print("metatables: ok")
