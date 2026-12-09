local Luae = require("../../src")
local lune = require("../../src/hosts/lune")

local function newState(): any
    local adapter = table.clone(lune)
    adapter.output = {
        write = function() end,
    }
    return Luae.createState(adapter)
end

local function runScript(source: string, chunkName: string?): (boolean, any, string?)
    local state = newState()
    local script, message = state:createScript(source, { chunkName = chunkName or "=case" })
    assert(script ~= nil, tostring(message))
    return script:run()
end

local function expectResults(source: string, expected: { any }, label: string)
    local packed = table.pack(runScript(source))
    local count = expected.n or #expected
    assert(packed.n == count + 1, string.format("%s: expected %d results, got %d", label, count + 1, packed.n))
    assert(packed[1] == true, string.format("%s: the script failed with %s", label, tostring(packed[2])))
    for index = 1, count do
        local actual = packed[index + 1]
        assert(
            actual == expected[index],
            string.format(
                "%s: result %d expected %s, got %s",
                label,
                index,
                tostring(expected[index]),
                tostring(actual)
            )
        )
    end
end

-- a function reports its definition name, source, definition line, arity and vararg
expectResults(
    [[
local function f(a, b, ...) end
return debug.info(f, "n"), debug.info(f, "s"), debug.info(f, "l"), debug.info(f, "a"), select("#", debug.info(f, "a"))
]],
    { "f", "case", 1, 2, 2 },
    "function info"
)

-- names come from the definition site only, table fields included
expectResults(
    [[
local t = { foo = function() return 1 end }
local anon = function() return 2 end
return debug.info(t.foo, "n"), debug.info(anon, "n")
]],
    { "foo", "" },
    "definition names"
)

-- builtins present as C functions with their registered names and the variadic arity convention
expectResults(
    [[
return debug.info(debug.info, "s"), debug.info(debug.info, "l"), debug.info(debug.traceback, "n"), debug.info(math.sqrt, "n"), debug.info(math.cos, "a")
]],
    { "[C]", -1, "traceback", "sqrt", 0, true },
    "builtin presentation"
)

-- levels count from the info frame, and a level past the stack returns no results before options are read
expectResults(
    [[
local function here()
    return debug.info(0, "n"), debug.info(1, "n"), debug.info(1, "l"), debug.info(2, "n"), select("#", debug.info(200, "?"))
end
return here()
]],
    { "info", "here", 2, "", 0 },
    "level info"
)

-- traceback has no header, skips C frames and prints short source, line and definition name
expectResults(
    [[
local function foo()
    return debug.traceback()
end
return foo()
]],
    { "case:2 function foo\ncase:4\n" },
    "current traceback"
)

expectResults(
    [[
local function foo(...)
    return debug.traceback(...)
end
return foo("hello", 2)
]],
    { "hello\ncase:4\n" },
    "traceback message and level"
)

-- a suspended thread renders its own frames, with the yield C frame skipped
expectResults(
    [[
local function inner()
    coroutine.yield()
end
local co = coroutine.create(inner)
coroutine.resume(co)
return debug.traceback(co), debug.info(co, 0, "l"), debug.info(co, 1, "n"), debug.info(co, 1, "f") == inner
]],
    { "case:2 function inner\n", -1, "inner", true },
    "suspended thread"
)

-- an errored thread keeps its last frame and pc
expectResults(
    [[
local function halp(key, value)
    local t = {}
    t[key] = value
    return t
end
local co = coroutine.create(halp)
coroutine.resume(co, 0 / 0, 42)
return debug.traceback(co), debug.info(co, 0, "l"), debug.info(co, 0, "f") == halp
]],
    { "case:3 function halp\n", 3, true },
    "errored thread"
)

-- closing a dead thread resets its frames
expectResults(
    [[
local function halp()
    error("boom")
end
local co = coroutine.create(halp)
local ok = coroutine.resume(co)
local before = debug.traceback(co)
local closed, value = coroutine.close(co)
return ok, #before > 0, closed, value ~= nil, debug.traceback(co), select("#", debug.info(co, 0, "l"))
]],
    { false, true, false, true, "", 0 },
    "close resets a dead thread"
)

-- argument errors match upstream wording and numbering, with the thread shifting indexes
expectResults(
    [[
local co = coroutine.create(function() coroutine.yield() end)
coroutine.resume(co)
return select(2, pcall(debug.info)),
    select(2, pcall(debug.info, 1)),
    select(2, pcall(debug.info, co, 1)),
    select(2, pcall(debug.info, -1, "n")),
    select(2, pcall(debug.info, co, -1, "n")),
    select(2, pcall(debug.info, 1, "?")),
    select(2, pcall(debug.info, 1, "nn")),
    select(2, pcall(debug.info, function() end, "u")),
    select(2, pcall(debug.info, 999)),
    select(2, pcall(debug.info, 999, true)),
    select(2, pcall(debug.traceback, nil, -1)),
    select(2, pcall(debug.traceback, co, nil, -1))
]],
    {
        "invalid argument #1 to 'info' (function or level expected)",
        "missing argument #2 to 'info' (string expected)",
        "missing argument #3 to 'info' (string expected)",
        "invalid argument #1 to 'info' (level can't be negative)",
        "invalid argument #2 to 'info' (level can't be negative)",
        "invalid argument #2 to 'info' (invalid option)",
        "invalid argument #2 to 'info' (duplicate option)",
        "invalid argument #2 to 'info' (invalid option)",
        "missing argument #2 to 'info' (string expected)",
        "invalid argument #2 to 'info' (string expected, got boolean)",
        "invalid argument #2 to 'traceback' (level can't be negative)",
        "invalid argument #3 to 'traceback' (level can't be negative)",
    },
    "argument errors"
)

print("debug: ok")
