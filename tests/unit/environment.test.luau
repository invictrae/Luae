local Luae = require("../../src")
local environments = require("../../src/sandbox/environments")
local lune = require("../../src/hosts/lune")

local function newAdapter(): any
    local adapter = table.clone(lune)
    adapter.output = { write = function() end }
    return adapter
end

local function newState(): any
    return Luae.createState(newAdapter())
end

local function runScript(source: string, options: any?): (any, any, any)
    local state = newState()
    local script, message = state:createScript(source, options or { chunkName = "=case" })
    assert(script ~= nil, message)
    local results = table.pack(script:run())
    assert(results[1] == true, tostring(results[2]))
    return state, script, results
end

-- Freezing covers the libraries, the type metatables and then the root.
do
    local _, script, results = runScript([[
local env = getfenv()
return table.isfrozen(env), table.isfrozen(getmetatable(env).__index),
    table.isfrozen(getmetatable("")), table.isfrozen(getmetatable(vector.create(1, 2, 3))),
    pcall(rawset, getmetatable(env).__index, "marker", 1),
    pcall(rawset, getmetatable(""), "__marker", 1)
]])
    assert(results[2] == false, "the proxy is frozen")
    assert(results[3] == true, "the root was not frozen")
    assert(results[4] == true, "the string metatable was not frozen")
    assert(results[5] == true, "the vector metatable was not frozen")
    assert(results[6] == false, "a write to the root succeeded")
    assert(results[7] == false, "a write to the string metatable succeeded")
    assert(rawget(getmetatable(script.environment).__index, "marker") == nil, "the root changed")

    local root = getmetatable(script.environment).__index
    for _, value in root do
        if type(value) == "table" then
            assert(table.isfrozen(value), "a table-valued root global is writable")
        end
    end
end

-- Global writes land in the proxy, reads fall through, and _G is the proxy.
do
    local _, script, results = runScript([[
x = 1
local proxy = getfenv()
local sameG = _G == proxy
local fallthrough = math == proxy.math
setfenv(1, { z = 3 })
return sameG, fallthrough, z, x
]])
    assert(results[2] == true, "_G is not the proxy")
    assert(results[3] == true, "a global read did not fall through to the root")
    assert(results[4] == 3, "setfenv did not replace the frame environment")
    assert(results[5] == nil, "a global write reached the replaced environment")
    assert(rawget(script.environment, "x") == 1, "the write did not land in the proxy")
    assert(rawget(script.environment, "z") == nil, "setfenv copied writes into the proxy")
end

-- Level forms cover the calling frame, level 0, builtins and the thread form.
do
    local _, _, results = runScript([[
local proxy = getfenv()
local function nested()
    local own = getfenv(1)
    local caller = getfenv(2)
    local thread = getfenv(0)
    local builtin = getfenv(print)
    local t = {}
    local count = select("#", setfenv(0, t))
    local after = getfenv(0) == t and getfenv(print) == t
    return own == proxy, caller == proxy, thread == proxy, builtin == proxy, count, after
end
return nested()
]])
    for index = 2, 5 do
        assert(results[index] == true, "a getfenv level resolved the wrong environment")
    end
    assert(results[6] == 0, "setfenv(0, t) returned a value")
    assert(results[7] == true, "setfenv(0, t) did not replace the thread environment")
end

-- setfenv on a VM closure returns it and replaces only that closure's environment.
do
    local _, _, results = runScript([[
local function read()
    return marker
end
local t = { marker = 42 }
local returned = setfenv(read, t)
local hidden = read()
local env = getfenv(read)
t.marker = 43
return returned == read, hidden, env == t, read()
]])
    assert(results[2] == true, "setfenv did not return the function")
    assert(results[3] == 42, "the closure did not read the new environment")
    assert(results[4] == true, "getfenv did not return the closure environment")
    assert(results[5] == 43, "the closure environment is not the given table")
end

-- Argument and target errors match upstream.
do
    local _, _, results = runScript([[
local function message(...)
    local ok, err = pcall(...)
    assert(not ok, "expected an error")
    return tostring(err)
end
local threadTarget = message(setfenv, print, {})
local getBool = message(getfenv, true)
local getNegative = message(getfenv, -1)
local getInvalid = message(getfenv, 10)
local setMissing = message(setfenv, 1)
local setNil = message(setfenv, 1, nil)
local setString = message(setfenv, "x", {})
return threadTarget, getBool, getNegative, getInvalid, setMissing, setNil, setString
]])
    local expected = {
        [2] = "'setfenv' cannot change environment of given object",
        [3] = "invalid argument #1 to 'getfenv' (number expected, got boolean)",
        [4] = "invalid argument #1 to 'getfenv' (level must be non-negative)",
        [5] = "invalid argument #1 to 'getfenv' (invalid level)",
        [6] = "missing argument #2 to 'setfenv' (table expected)",
        [7] = "invalid argument #2 to 'setfenv' (table expected, got nil)",
        [8] = "invalid argument #1 to 'setfenv' (number expected, got string)",
    }
    for index = 2, 8 do
        assert(results[index] == expected[index], string.format("%d: %q", index, tostring(results[index])))
    end
end

-- loadstring compiles with the caller's environment and reports syntax errors.
do
    local _, _, results = runScript([[
local bad, message = loadstring("return (")
local plain = loadstring("return 1 + 1")
setfenv(0, { marker = 9 })
local chunk = loadstring("return marker")
return bad, message, plain(), chunk(), getfenv(chunk) == getfenv(0), getfenv(chunk) == getfenv(1),
    debug.info(chunk, "s")
]])
    assert(results[2] == nil, "a failed loadstring returned a function")
    assert(results[3]:match('^%[string "return %("]:1: ') ~= nil, tostring(results[3]))
    assert(results[4] == 2, "the loaded chunk did not run")
    assert(results[5] == 9, "the loaded chunk did not use the caller's environment")
    assert(results[6] == true, "the loaded chunk environment is not the thread environment")
    assert(results[7] == false, "the loaded chunk took the main closure environment")
    assert(results[8] == '[string "return marker"]', tostring(results[8]))
end

-- Only loadstring exists. The file and module surfaces are absent.
do
    local _, _, results = runScript([[
return load, loadfile, dofile, require, io, package
]])
    for index = 2, 7 do
        assert(results[index] == nil, "an absent load or file name resolved")
    end
end

-- safeenv starts true, survives ordinary writes, and only the fenv functions clear it.
do
    local state = newState()
    local script = assert(state:createScript("wrote = 1", { chunkName = "=case" }))
    assert(script:run() == true, "the write script failed")
    assert(environments.isSafe(script.environment), "an ordinary global write cleared safeenv")
    local root = getmetatable(script.environment).__index
    assert(environments.isSafe(root), "the root does not start safe")
    assert(table.isfrozen(root), "the root is not frozen")

    local read = assert(state:createScript("getfenv()", { chunkName = "=case" }))
    assert(read:run() == true, "the getfenv script failed")
    assert(not environments.isSafe(read.environment), "getfenv left its environment safe")

    local target = {}
    local threaded =
        assert(state:createScript("setfenv(0, target)", { chunkName = "=case", capabilities = { target = target } }))
    assert(threaded:run() == true, "the setfenv script failed")
    assert(not environments.isSafe(target), "setfenv left its target safe")
    assert(environments.isSafe(threaded.environment), "setfenv cleared the thread environment")

    local loaded = assert(state:createScript("loadstring('return 1')", { chunkName = "=case" }))
    assert(loaded:run() == true, "the loadstring script failed")
    assert(not environments.isSafe(loaded.environment), "loadstring left its environment safe")

    local failedLoad = assert(state:createScript("return loadstring('return (')", { chunkName = "=case" }))
    assert(failedLoad:run() == true, "the failed loadstring script failed")
    assert(not environments.isSafe(failedLoad.environment), "a failed loadstring left its environment safe")

    local rejected = {}
    local rejectedSet = assert(state:createScript("return pcall(setfenv, print, target)", {
        chunkName = "=case",
        capabilities = { target = rejected },
    }))
    assert(rejectedSet:run() == true, "the rejected setfenv script failed")
    assert(not environments.isSafe(rejected), "a rejected setfenv left its target safe")
end

-- Missing capabilities read nil and injected values stay host-owned.
do
    local state = newState()
    local absent = assert(state:createScript("return absent == nil", { chunkName = "=case" }))
    local absentResults = table.pack(absent:run())
    assert(absentResults[1] == true, "a script failed")
    assert(absentResults[2] == true, "a missing capability is not nil")

    local shared = { count = 0 }
    local script =
        assert(state:createScript("shared.count += 1", { chunkName = "=case", capabilities = { shared = shared } }))
    assert(script:run() == true, "the capability script failed")
    assert(shared.count == 1, "the capability was cloned")
    assert(not table.isfrozen(shared), "the capability was frozen")
end

print("environment: ok")
