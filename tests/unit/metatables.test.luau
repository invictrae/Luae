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
    "run a write"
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
    local script = assert(state:createScript("print(getmetatable(vec).marker == mt, typeof(vec))", {
        chunkName = "=case",
        capabilities = { vec = vec, mt = marker },
    }))
    local ok, value = script:run()
    assert(ok == true, tostring(value))
    assert(table.concat(lines) == "true\tvec\n", table.concat(lines))
end

print("metatables: ok")
