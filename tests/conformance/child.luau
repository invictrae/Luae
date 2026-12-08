local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local stdio = require("@lune/stdio")

local Luae = require("../../src")
local lib = require("./lib")
local lune = require("../../src/hosts/lune")
local manifest = require("./manifest")

local hostCollectgarbage = collectgarbage

local mode = process.args[1]
local upstream = process.args[2]
local file = process.args[3]
local levelName = process.args[4]
local blobPath = nil
local verbose = false
for index = 5, #process.args do
    if process.args[index] == "--verbose" then
        verbose = true
    else
        blobPath = process.args[index]
    end
end

local level = tonumber((levelName or "O1"):sub(2))
if level == nil or level < 0 or level > 2 then
    print("FAIL\t-\tbad level")
    process.exit(0)
end

local captured = {}
local function write(text: string)
    if verbose then
        captured[#captured + 1] = text
    end
end

local function join(...: any): string
    local count = select("#", ...)
    local parts = table.create(count)
    for index = 1, count do
        parts[index] = tostring(select(index, ...))
    end
    return table.concat(parts, "\t") .. "\n"
end

local adapter = table.clone(lune)
adapter.output = { write = write }

local function selectText(value: any): string
    if type(value) ~= "string" then
        return typeof(value)
    end
    return value
end

local function extract(value: any, chunkName: string?): (string, string)
    local text = selectText(value)
    if chunkName == nil or chunkName:sub(1, 1) ~= "=" then
        return "-", text
    end
    local short = chunkName:sub(2)
    local prefix = short .. ":"
    if text:sub(1, #prefix) == prefix then
        local line, rest = text:sub(#prefix + 1):match("^(%d+): (.*)$")
        if line ~= nil then
            return line, rest
        end
    end
    return "-", text
end

local function flushCapture()
    if #captured > 0 then
        stdio.ewrite(table.concat(captured))
    end
end

local function fail(kind: string, value: any, chunkName: string?, traceback: string?)
    local line, message = extract(value, chunkName)
    flushCapture()
    local trace = if traceback == nil or traceback == "" then "-" else (tostring(traceback):gsub("[\r\n\t]+", " "))
    print(kind .. "\t" .. line .. "\t" .. (message:gsub("[\r\n\t]+", " ")) .. "\t" .. trace)
    process.exit(0)
end

local function hasSetup(name: string): boolean
    local setups = manifest.setups[file]
    return setups ~= nil and table.find(setups, name) ~= nil
end

local GC_OPTIONS = {
    stop = true,
    restart = true,
    collect = true,
    count = true,
    isrunning = true,
    step = true,
    setgoal = true,
    setstepmul = true,
    setstepsize = true,
}

local function collectgarbageStub(count: () -> number): any
    return function(option: any)
        option = option or "collect"
        if type(option) ~= "string" or not GC_OPTIONS[option] then
            error("invalid option '" .. tostring(option) .. "'", 0)
        end
        if option == "count" then
            return count()
        end
        if option == "isrunning" or option == "step" then
            return true
        end
        return 0
    end
end

local function installVectorHelpers(metatable: any)
    local vec = lune.vector
    local function check(value: any, position: number)
        if value == nil then
            error("missing argument #" .. position .. " (vector expected)", 0)
        end
        if typeof(value) ~= "vector" then
            error("invalid argument #" .. position .. " (vector expected, got " .. typeof(value) .. ")", 0)
        end
    end
    local function dot(a: any, b: any): number
        check(a, 1)
        check(b, 2)
        return vec.dot(a, b)
    end
    metatable.__index = function(value: any, member: string): any
        if member == "Magnitude" then
            return vec.magnitude(value)
        elseif member == "Unit" then
            return vec.normalize(value)
        elseif member == "Dot" then
            return dot
        end
        error(member .. " is not a valid member of vector", 0)
    end
    -- The VM passes the namecall method name first, and the vector dispatch ticket owns the final convention.
    metatable.__namecall = function(name: string, value: any, ...: any): any
        if name == "Dot" then
            return dot(value, ...)
        elseif name == "Cross" then
            check(value, 1)
            local other = ...
            check(other, 2)
            return vec.cross(value, other)
        end
        error(name .. " is not a valid method of vector", 0)
    end
end

local function createState(): any
    local preFreeze = nil
    if hasSetup("vectorHelpers") then
        preFreeze = function(context: any)
            installVectorHelpers(context.vectorMetatable)
        end
    end
    return Luae.createState(adapter, {
        optimizationLevel = level,
        debugLevel = 1,
        preFreeze = preFreeze,
    })
end

local environment = nil

local function intoFunction(script: any): any
    return function(...: any): any
        local results = table.pack(script:run(...))
        if results[1] ~= true then
            error(results[2], 0)
        end
        return table.unpack(results, 2, results.n)
    end
end

local function capabilities(state: any): any
    return {
        print = function(...: any)
            write(join(...))
        end,
        collectgarbage = collectgarbageStub(function()
            return adapter.gc.count()
        end),
        limitedstack = true,
        is_native_if_supported = function(): boolean
            return true
        end,
        loadstring = function(source: string, chunkName: string?): any
            local name = chunkName or source
            local blob = Luae.compile(source, { optimizationLevel = 1, debugLevel = 1 })
            if blob == nil then
                local nested, named = state:createScript(source, {
                    chunkName = name,
                    environment = environment,
                })
                if nested == nil then
                    return nil, named
                end
                return intoFunction(nested)
            end
            local nested, loadMessage = state:loadScript(blob, {
                chunkName = name,
                environment = environment,
            })
            if nested == nil then
                return nil, loadMessage
            end
            return intoFunction(nested)
        end,
        cYieldingIterator = if hasSetup("cYieldingIterator")
            then function(max: number, at: number): any
                if at >= max then
                    return nil
                end
                coroutine.yield(at + 1)
                return at + 1
            end
            else nil,
        cxxthrow = if hasSetup("cxxthrow")
            then function(): any
                error("oops", 0)
            end
            else nil,
    }
end

local function finish(results: any, chunkName: string)
    if results[1] ~= true then
        fail("FAIL", results[2], chunkName, results[3])
    end
    if results.n ~= 2 or results[2] ~= "OK" then
        fail("FAIL", string.format('chunk returned %d value(s), expected "OK"', results.n - 1), nil)
    end
    flushCapture()
    print("PASS")
    process.exit(0)
end

if mode == "vm" then
    local source = lib.source(upstream, file, manifest)
    local state = createState()
    local script, message = state:createScript(source, {
        chunkName = "=" .. file,
        capabilities = capabilities(state),
    })
    if script == nil then
        fail("LOADFAIL", message, "=" .. file)
    end
    environment = script.environment
    finish(table.pack(script:run()), "=" .. file)
elseif mode == "compile" then
    local source = lib.source(upstream, file, manifest)
    local blob = Luae.compile(source, { optimizationLevel = level, debugLevel = 1 })
    if blob == nil then
        local state = createState()
        local _, message = state:createScript(source, { chunkName = "=" .. file })
        fail("LOADFAIL", message or "compilation failed", "=" .. file)
    end
    if blobPath == nil then
        fail("LOADFAIL", "compile child has no blob path", nil)
    end
    fs.writeFile(blobPath, blob)
    print("PASS")
    process.exit(0)
elseif mode == "blob" then
    local state = createState()
    local script, message = state:loadScript(fs.readFile(blobPath), {
        chunkName = "=" .. file,
        capabilities = capabilities(state),
    })
    if script == nil then
        fail("LOADFAIL", message, "=" .. file)
    end
    environment = script.environment
    finish(table.pack(script:run()), "=" .. file)
elseif mode == "host" then
    local env = setmetatable({}, { __index = getfenv(0) })
    env._G = env
    env.print = function(...: any)
        write(join(...))
    end
    env.collectgarbage = collectgarbageStub(function()
        return hostCollectgarbage("count")
    end)
    env.limitedstack = true
    env.is_native_if_supported = function(): boolean
        return true
    end
    env.loadstring = function(source: string, chunkName: string?): any
        local ok, chunk = pcall(luau.load, source, {
            debugName = chunkName or source,
            environment = env,
            injectGlobals = false,
        })
        if not ok then
            return nil, tostring(chunk)
        end
        return chunk
    end
    local ok, chunk = pcall(luau.load, fs.readFile(blobPath), {
        debugName = "=" .. file,
        environment = env,
        injectGlobals = false,
    })
    if not ok then
        fail("LOADFAIL", chunk, nil)
    end
    if type(chunk) ~= "function" then
        fail("LOADFAIL", "loader returned " .. typeof(chunk), nil)
    end
    local results = table.pack(chunk())
    if results.n ~= 1 or results[1] ~= "OK" then
        fail("FAIL", string.format('chunk returned %d value(s), expected "OK"', results.n), nil)
    end
    flushCapture()
    print("PASS")
    process.exit(0)
else
    print("FAIL\t-\tunknown child mode " .. tostring(mode))
    process.exit(0)
end
