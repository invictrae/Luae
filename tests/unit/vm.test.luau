local Builder = require("../../src/compiler/builder")
local Luae = require("../../src")
local bytecode = require("../../src/bytecode")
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

local function expectError(action: () -> (), expected: string, label: string)
    local ok, message = pcall(action)
    assert(not ok, label .. " did not throw")
    assert(tostring(message) == expected, string.format("%s: expected %q, got %q", label, expected, tostring(message)))
end

do
    local called = false
    expectError(function()
        Luae.createState({}, {
            preFreeze = function()
                called = true
            end,
        })
    end, "luae: host adapter is missing raw", "an empty adapter")
    assert(not called, "the pre-freeze hook ran before adapter validation")
end

do
    local adapter = newAdapter()
    adapter.raw = table.clone(adapter.raw)
    adapter.raw.get = nil
    expectError(function()
        Luae.createState(adapter)
    end, "luae: host adapter is missing raw.get", "an adapter without raw.get")
end

do
    local adapter = newAdapter()
    adapter.output = table.clone(adapter.output)
    adapter.output.write = nil
    expectError(function()
        Luae.createState(adapter)
    end, "luae: host adapter is missing output.write", "an adapter without output.write")
end

do
    local called = false
    expectError(function()
        Luae.createState(newAdapter(), {
            optimizationLevel = 3,
            preFreeze = function()
                called = true
            end,
        })
    end, "luae: optimizationLevel must be an integer from 0 to 2, got 3", "an out-of-range optimizationLevel")
    assert(not called, "the pre-freeze hook ran before option validation")
end

expectError(function()
    Luae.createState(newAdapter(), { preFreeze = true })
end, "luae: preFreeze must be a function, got boolean", "a non-function preFreeze")

do
    local seenRoot = nil
    local seenVectorMetatable = nil
    local state = Luae.createState(newAdapter(), {
        preFreeze = function(context: any)
            seenRoot = context.root
            seenVectorMetatable = context.vectorMetatable
            assert(type(seenRoot) == "table", "the hook did not receive the root")
            assert(type(seenVectorMetatable) == "table", "the hook did not receive the vector metatable")
            assert(not table.isfrozen(seenRoot), "the root was frozen before the hook")
            assert(not table.isfrozen(seenVectorMetatable), "the vector metatable was frozen before the hook")
            context.vectorMetatable.marker = true
        end,
    })
    assert(table.isfrozen(seenRoot), "the root was not frozen after construction")
    assert(table.isfrozen(seenVectorMetatable), "the vector metatable was not frozen after construction")
    assert(seenVectorMetatable.marker == true, "the hook's vector metatable mutation was lost")
    assert(seenRoot._VERSION == "Luau", "the root has no _VERSION")
    assert(seenRoot._G == seenRoot, "the root _G is not the root")
    assert(state ~= nil, "createState returned no state")
end

do
    local adapter, lines = newAdapter()
    local state = Luae.createState(adapter)
    local script = assert(state:createScript('print("hello")'))
    assert(script:run() == true, "run did not return true")
    assert(table.concat(lines) == "hello\n", "print did not write through the adapter: " .. table.concat(lines))
end

do
    local adapter = newAdapter()
    local state = Luae.createState(adapter)
    local blob = assert(Luae.compile('print("loaded")'))
    local script = assert(state:loadScript(blob))
    assert(script:run() == true, "a loaded script did not run")
end

do
    local state = Luae.createState(newAdapter())
    local blob = assert(Luae.compile('print("hello")'))

    local rejected, message = state:loadScript(string.char(13) .. blob:sub(2))
    assert(rejected == nil, "a version 13 chunk loaded")
    assert(message == "luae: unsupported bytecode version 13 (expected 14)", tostring(message))

    rejected, message = state:loadScript(blob:sub(1, 12))
    assert(rejected == nil, "a truncated chunk loaded")
    assert(message:match("^luae: invalid module chunk: ") ~= nil, tostring(message))

    rejected, message = state:loadScript(blob .. "x")
    assert(rejected == nil, "a chunk with trailing bytes loaded")
    assert(message == "luae: invalid module chunk: trailing bytes after module chunk", tostring(message))
end

do
    local function minimalChunk(typeVersion: number): string
        local body = table.concat({
            string.char(1, 0, 0, 0, 0),
            string.char(0),
            string.char(1),
            string.char(22, 0, 1, 0),
            string.char(0),
            string.char(0),
            string.char(0),
            string.char(0),
            string.char(0),
            string.char(0),
            string.char(0),
        })
        local parts = { string.char(14, typeVersion, 0) }
        if typeVersion == 3 then
            parts[#parts + 1] = string.char(0)
        end
        parts[#parts + 1] = string.char(1, #body)
        parts[#parts + 1] = body
        parts[#parts + 1] = string.char(0)
        return table.concat(parts)
    end

    local state = Luae.createState(newAdapter())
    for typeVersion = 1, 3 do
        local script = state:loadScript(minimalChunk(typeVersion))
        assert(script ~= nil, "a type version " .. typeVersion .. " chunk did not load")
        assert(script:run() == true, "a type version " .. typeVersion .. " chunk did not run")
    end

    local rejected, message = state:loadScript(minimalChunk(4))
    assert(rejected == nil, "a type version 4 chunk loaded")
    assert(message == "luae: invalid module chunk: unsupported type version 4", tostring(message))
end

do
    local body = table.concat({
        string.char(2, 2, 0, 1, 0),
        string.char(0),
        string.char(2),
        string.char(65, 2, 0, 0),
        string.char(22, 0, 1, 0),
        string.char(0),
        string.char(0),
        string.char(0),
        string.char(0),
        string.char(0),
        string.char(0),
        string.char(0),
    })
    local blob = table.concat({ string.char(14, 3, 0, 0, 1, #body), body, string.char(0) })
    local state = Luae.createState(newAdapter())
    local script = state:loadScript(blob)
    assert(script ~= nil, "a vararg proto with numparams equal to maxstack did not load")
    assert(script:run("a", "b") == true, "the vararg proto did not run")
end

do
    local builder = Builder.new()
    local functionId = builder:beginFunction(0, false)
    builder:setFunctionLine(1)
    builder:emitABC(87, 0, 0, 0)
    builder:emitABC(bytecode.OP.RETURN, 0, 1, 0)
    builder:endFunction(1)
    local blob = builder:finalize(functionId)

    local state = Luae.createState(newAdapter())
    local rejected, message = state:loadScript(blob)
    assert(rejected == nil, "a chunk with an unimplemented opcode loaded")
    assert(message == "luae: invalid module chunk: unimplemented opcode CALLFB", tostring(message))
end

do
    local builder = Builder.new()
    local functionId = builder:beginFunction(0, false)
    builder:setFunctionLine(1)
    builder:setDebugLine(1)
    local keyId = builder:addConstantString("k")
    local templateId = builder:addConstantTable({ keys = { keyId }, constants = { 99 }, hasConstants = true })
    builder:emitAD(bytecode.OP.DUPTABLE, 0, templateId)
    builder:emitABC(bytecode.OP.RETURN, 0, 1, 0)
    builder:endFunction(1)
    local blob = builder:finalize(functionId)

    local state = Luae.createState(newAdapter())
    local rejected, message = state:loadScript(blob)
    assert(rejected == nil, "a template with an out-of-range value loaded")
    assert(message == "luae: invalid module chunk: constant index out of range", tostring(message))
end

do
    local builder = Builder.new()
    local functionId = builder:beginFunction(0, false)
    builder:setFunctionLine(1)
    builder:setDebugLine(1)
    builder:emitABC(bytecode.OP.NEWTABLE, 0, 0, 0)
    builder:emitAux(4294967295)
    builder:emitABC(bytecode.OP.RETURN, 0, 1, 0)
    builder:endFunction(1)
    local blob = builder:finalize(functionId)

    local state = Luae.createState(newAdapter())
    local script = assert(state:loadScript(blob, { chunkName = "=hint" }))
    local ok, message = script:run()
    assert(ok == false, "an oversized NEWTABLE hint ran")
    assert(message == "hint:1: table overflow", tostring(message))
end

do
    local state = Luae.createState(newAdapter())
    local first = assert(state:createScript('print("first")'))
    local second = assert(state:createScript('print("second")'))

    local firstRoot = getmetatable(first.environment).__index
    local secondRoot = getmetatable(second.environment).__index
    assert(firstRoot == secondRoot, "scripts of one state do not share a root")
    assert(table.isfrozen(firstRoot), "the shared root is not frozen")
    assert(rawget(first.environment, "_G") == first.environment, "_G is not the proxy")
    assert(rawget(second.environment, "_G") == second.environment, "_G is not the proxy")

    first.environment.marker = 42
    assert(second.environment.marker == nil, "a global write crossed scripts")
    assert(rawget(firstRoot, "marker") == nil, "a global write reached the root")
end

do
    local state = Luae.createState(newAdapter())

    expectError(function()
        state:createScript('print("x")', { capabilities = { _G = {} } })
    end, "luae: capability name _G is reserved", "a _G capability")

    expectError(function()
        state:createScript('print("x")', { capabilities = { [1] = "x" } })
    end, "luae: capability names must be strings, got number", "a numeric capability key")

    local received = nil
    local script = assert(state:createScript('capture("payload")', {
        capabilities = {
            capture = function(value: string)
                received = value
            end,
        },
    }))
    assert(script:run() == true, "a script with a capability did not run")
    assert(received == "payload", "the capability did not receive the argument")
    assert(rawget(script.environment, "_G") == script.environment, "the capability proxy's _G is wrong")
    assert(script.environment.capture ~= nil, "the capability is not readable through the proxy")
end

do
    local state = Luae.createState(newAdapter())
    local script, message = state:createScript('print("hello"', { chunkName = "=case" })
    assert(script == nil, "a compile failure returned a script")
    assert(message == "case:1: Expected ')'", tostring(message))

    script = assert(state:createScript('missing("x")'))
    local ok, value, traceback = script:run()
    assert(ok == false, "a runtime failure returned true")
    assert(value == "script:1: attempt to call a nil value", tostring(value))
    assert(traceback == "script:1\n", tostring(traceback))
end

do
    local state = Luae.createState(newAdapter())
    local blob = assert(Luae.compile('missing("x")'))
    local script = assert(state:loadScript(blob, { chunkName = "=loaded" }))
    local ok, value, traceback = script:run()
    assert(ok == false, "a loaded runtime failure returned true")
    assert(value == "loaded:1: attempt to call a nil value", tostring(value))
    assert(traceback == "loaded:1\n", tostring(traceback))
end

do
    local state = Luae.createState(newAdapter())
    local script = assert(state:createScript('print("first")'))
    local reused = assert(state:createScript('print("second")', { environment = script.environment }))
    assert(reused.environment == script.environment, "the environment option was ignored")
end

print("vm: ok")
