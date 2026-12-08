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

-- resume/yield pass values both ways, and status tracks the resume chain
expectResults(
    [[
local co = coroutine.create(function(a, b)
  local x, y = coroutine.yield(a + b, "y")
  return x, y, a
end)
local s1, v1, v2 = coroutine.resume(co, 1, 2)
local status1 = coroutine.status(co)
local s2, r1, r2, r3 = coroutine.resume(co, "x", "z")
return s1, v1, v2, status1, s2, r1, r2, r3, coroutine.status(co)
]],
    { true, 3, "y", "suspended", true, "x", "z", 1, "dead" },
    "resume and yield values"
)

expectResults(
    [[
local outer
local inner = coroutine.create(function()
  return coroutine.status(outer), coroutine.status(coroutine.running())
end)
outer = coroutine.create(function()
  local ok, a, b = coroutine.resume(inner)
  return ok, a, b, coroutine.status(inner)
end)
return coroutine.resume(outer)
]],
    { true, true, "normal", "running", "dead" },
    "running and normal statuses"
)

expectResults(
    [[
local self
self = coroutine.create(function()
  local ok1, err1 = coroutine.resume(self)
  local ok2, err2 = pcall(coroutine.close, self)
  return coroutine.status(self), ok1, err1, ok2, err2
end)
return coroutine.resume(self)
]],
    { true, "running", false, "cannot resume running coroutine", false, "cannot close running coroutine" },
    "a VM thread sees itself running"
)

expectResults(
    "return coroutine.running() == nil, coroutine.isyieldable()",
    { true, true },
    "the main thread is unnamed and yieldable"
)

-- yielding across pcall/xpcall resumes with results and error values intact
expectResults(
    [[
local co = coroutine.create(function()
  local ok, a, b = pcall(function()
    local x, y = coroutine.yield("y1")
    return x + y, "done"
  end)
  local ok2, value = xpcall(function()
    local box = {}
    coroutine.yield("y2")
    error(box)
  end, function(e) return e end)
  return ok, a, b, ok2, value
end)
local r1 = table.pack(coroutine.resume(co))
local r2 = table.pack(coroutine.resume(co, 10, 5))
local r3 = table.pack(coroutine.resume(co))
local box = r3[6]
return r1[1], r1[2], r2[1], r2[2], r3[1], r3[2], r3[3], r3[4], r3[5], type(box), coroutine.status(co)
]],
    { true, "y1", true, "y2", true, true, 15, "done", false, "table", "dead" },
    "yield across pcall and xpcall"
)

expectResults(
    [[
local co = coroutine.create(function()
  local ok, err = pcall(function()
    coroutine.yield()
    error("after")
  end)
  return ok, err
end)
coroutine.resume(co)
return coroutine.resume(co)
]],
    { true, false, "case:4: after" },
    "an error after a yield keeps its location"
)

-- wrap prefixes string errors with the caller location and leaves other values alone
expectResults(
    [[
local w = coroutine.wrap(function() error("boom") end)
local ok, err = pcall(w)
return ok, err
]],
    { false, "case:1: boom" },
    "wrap error from a C caller has no caller location"
)

expectResults(
    [[
local w = coroutine.wrap(function() error("boom") end)
local ok, err = pcall(function()
  w()
end)
return ok, err
]],
    { false, "case:3: case:1: boom" },
    "wrap error from a Lua caller gets its location"
)

expectResults(
    [[
local box = {}
local w = coroutine.wrap(function() error(box) end)
local ok, err = pcall(w)
return ok, err == box
]],
    { false, true },
    "wrap keeps a non-string error object"
)

expectResults(
    [[
local w = coroutine.wrap(function() error(42) end)
local ok, err = pcall(function() w() end)
return ok, err
]],
    { false, "case:2: case:1: 42" },
    "wrap stringifies a number error"
)

expectResults(
    [[
local co = coroutine.create(function() return 1 end)
coroutine.resume(co)
return coroutine.resume(co)
]],
    { false, "cannot resume dead coroutine" },
    "resume rejects a dead coroutine"
)

-- close runs finalizers LIFO with cancelled, resets the thread, and reports a dead error only once
expectResults(
    [[
local order = {}
local co = coroutine.create(function() coroutine.yield() end)
coroutine.finally(co, function(status) order[#order + 1] = "a" .. status end)
coroutine.finally(co, function(status) order[#order + 1] = "b" .. status end)
local ok = coroutine.close(co)
return ok, order[1], order[2], coroutine.status(co), coroutine.resume(co)
]],
    { true, "bcancelled", "acancelled", "dead", false, "cannot resume dead coroutine" },
    "close runs finalizers LIFO"
)

expectResults(
    [[
local f
local co = coroutine.create(function()
  local a = 42
  f = function() return a end
  coroutine.yield()
end)
coroutine.resume(co)
local ok = coroutine.close(co)
return ok, f()
]],
    { true, 42 },
    "close closes outstanding upvalues"
)

expectResults(
    [[
local co = coroutine.create(function() error("x") end)
local ok1, err1 = coroutine.resume(co)
local ok2, err2 = coroutine.close(co)
local ok3, err3 = coroutine.close(co)
return ok1, err1, ok2, err2, ok3, err3 == nil
]],
    { false, "case:1: x", false, "case:1: x", true, true },
    "close returns a dead error once"
)

expectResults(
    [[
local co = coroutine.create(function() error() end)
local ok1, err1 = coroutine.resume(co)
local ok2, err2 = coroutine.close(co)
return ok1, err1 == nil, ok2, err2 == nil
]],
    { false, true, false, true },
    "close keeps a nil error object"
)

expectResults(
    [[
local self = coroutine.create(function()
  local ok, err = pcall(coroutine.close, coroutine.running())
  return ok, err
end)
return coroutine.resume(self)
]],
    { true, false, "cannot close running coroutine" },
    "close rejects the running coroutine"
)

-- finally callbacks can yield and run on the resumer
expectResults(
    [[
local co = coroutine.create(function() return 7 end)
coroutine.finally(co, function(status, value)
  coroutine.yield("fin", status, value)
end)
local outer = coroutine.create(function()
  return coroutine.resume(co)
end)
local r1 = table.pack(coroutine.resume(outer))
local r2 = table.pack(coroutine.resume(outer, "resumed"))
return r1[1], r1[2], r1[3], r1[4], r2[1], r2[2], r2[3], coroutine.status(outer)
]],
    { true, "fin", "finished", 7, true, true, 7, "dead" },
    "a finalizer yields the resumer"
)

expectResults(
    [[
local me
local w = coroutine.wrap(function()
  me = coroutine.running()
  coroutine.yield()
  return 42
end)
w()
coroutine.finally(me, function() end)
local ok, err = pcall(w)
local closeOk = coroutine.close(me)
return ok, err, closeOk
]],
    { false, "cannot run finalizers from a wrapped coroutine", true },
    "a wrapped coroutine cannot run finalizers"
)

expectResults(
    [[
local me
local w = coroutine.wrap(function()
  me = coroutine.running()
  coroutine.yield()
  error("wrap error")
end)
w()
coroutine.finally(me, function() end)
local ok, err = pcall(w)
local closeOk, closeErr = coroutine.close(me)
return ok, err, closeOk, string.find(closeErr, "wrap error") ~= nil
]],
    { false, "cannot run finalizers from a wrapped coroutine", false, true },
    "a wrapped and errored coroutine keeps its error for close"
)

-- metamethods, library callbacks and the xpcall handler can't yield
expectResults(
    [[
local co = coroutine.wrap(function()
  local mt = { __index = function() coroutine.yield() end }
  local ok, err = pcall(function() return setmetatable({}, mt).x end)
  return ok, err
end)
return co()
]],
    { false, "attempt to yield across metamethod/C-call boundary" },
    "a metamethod cannot yield"
)

expectResults(
    [[
local co = coroutine.create(function()
  local ok, err = pcall(table.sort, { 3, 2, 1 }, coroutine.yield)
  return ok, err
end)
return coroutine.resume(co)
]],
    { true, false, "attempt to yield across metamethod/C-call boundary" },
    "a sort comparator cannot yield"
)

expectResults(
    [[
local co = coroutine.create(function()
  local mt = { __lt = function() coroutine.yield() end }
  local a, b = setmetatable({}, mt), setmetatable({}, mt)
  local ok, err = pcall(table.sort, { a, b })
  return ok, err
end)
return coroutine.resume(co)
]],
    { true, false, "attempt to yield across metamethod/C-call boundary" },
    "the default sort comparison cannot yield"
)

expectResults(
    [[
local co = coroutine.create(function()
  local ok, err = xpcall(function() error("x") end, function() coroutine.yield() end)
  return ok, err
end)
return coroutine.resume(co)
]],
    { true, false, "error in error handling" },
    "the xpcall handler cannot yield"
)

expectResults(
    [[
local co = coroutine.create(function()
  local out = {}
  out[1] = tostring(coroutine.isyieldable())
  pcall(function() out[2] = tostring(coroutine.isyieldable()) end)
  local mt = { __index = function() out[3] = tostring(coroutine.isyieldable()); return 1 end }
  local _ = setmetatable({}, mt).x
  table.sort({ 2, 1 }, function() out[4] = tostring(coroutine.isyieldable()); return true end)
  for _ in function() out[5] = tostring(coroutine.isyieldable()); return nil end do end
  return table.concat(out, ",")
end)
return coroutine.resume(co)
]],
    { true, "true,true,false,false,true" },
    "yieldability follows the call boundary"
)

expectResults(
    [[
local co = coroutine.create(function()
  local function iter(state, i)
    if i >= 2 then return nil end
    coroutine.yield("it" .. (i + 1))
    return i + 1
  end
  local out = {}
  for i in iter, nil, 0 do out[#out + 1] = i end
  return table.concat(out, ",")
end)
local r1 = table.pack(coroutine.resume(co))
local r2 = table.pack(coroutine.resume(co))
local r3 = table.pack(coroutine.resume(co))
return r1[1], r1[2], r2[1], r2[2], r3[1], r3[2]
]],
    { true, "it1", true, "it2", true, "1,2" },
    "generator calls inherit yieldability"
)

-- when host code yields the VM thread directly, the thread still suspends
do
    local adapter = table.clone(lune)
    adapter.output = {
        write = function() end,
    }
    local state = Luae.createState(adapter)
    local source = [[
local co = coroutine.create(function()
  hostYield()
  return "done"
end)
local ok, value = coroutine.resume(co)
local status = coroutine.status(co)
local ok2, value2 = coroutine.resume(co, "resumed")
return ok, value, status, ok2, value2
]]
    local script, message = state:createScript(source, {
        chunkName = "=case",
        capabilities = {
            hostYield = function()
                coroutine.yield("host")
            end,
        },
    })
    assert(script ~= nil, tostring(message))
    local packed = table.pack(script:run())
    local expected = { true, "host", "suspended", true, "done" }
    assert(packed.n == #expected + 1, string.format("host yield: expected %d results, got %d", #expected, packed.n - 1))
    assert(packed[1] == true, "host yield: the script failed with " .. tostring(packed[2]))
    for index = 1, #expected do
        assert(
            packed[index + 1] == expected[index],
            string.format(
                "host yield: result %d expected %s, got %s",
                index,
                tostring(expected[index]),
                tostring(packed[index + 1])
            )
        )
    end
end

-- the runner reports a top-level yield
do
    local ok, value = runScript("coroutine.yield(1)\nreturn 2")
    assert(ok == false, "a top-level yield succeeded")
    assert(value == "thread yielded unexpectedly", "unexpected top-level yield result " .. tostring(value))
end

print("coroutines: ok")
