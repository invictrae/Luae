local adapterModule = require("../hosts/adapter")
local compiler = require("../compiler")
local environments = require("../sandbox/environments")
local errors = require("../errors")
local execute = require("./execute")
local loader = require("./loader")
local meta = require("./meta")
local registry = require("../stdlib/registry")
local sandbox = require("../sandbox")
local scriptModule = require("./script")
local thread = require("./thread")

local state = {}

local function validateStateOptions(options: any): any
    local settings = compiler.validateOptions(options)
    local preFreeze = nil
    if options ~= nil then
        preFreeze = options.preFreeze
        if preFreeze ~= nil and type(preFreeze) ~= "function" then
            error("luae: preFreeze must be a function, got " .. type(preFreeze), 0)
        end
    end
    return {
        compileOptions = {
            optimizationLevel = settings.optimizationLevel,
            debugLevel = settings.debugLevel,
        },
        preFreeze = preFreeze,
    }
end

local function validateScriptOptions(options: any): any
    if options == nil then
        return {}
    end
    if type(options) ~= "table" then
        error("luae: options must be a table, got " .. type(options), 0)
    end
    if options.chunkName ~= nil and type(options.chunkName) ~= "string" then
        error("luae: chunkName must be a string, got " .. type(options.chunkName), 0)
    end
    if options.capabilities ~= nil and options.environment ~= nil then
        error("luae: capabilities and environment are mutually exclusive", 0)
    end
    if options.capabilities ~= nil and type(options.capabilities) ~= "table" then
        error("luae: capabilities must be a table, got " .. type(options.capabilities), 0)
    end
    if options.environment ~= nil and type(options.environment) ~= "table" then
        error("luae: environment must be a table, got " .. type(options.environment), 0)
    end
    return options
end

local function collectBuiltinNames(source: any, names: any, seen: any)
    for name, value in source do
        if type(value) == "function" then
            names[value] = name
        elseif type(value) == "table" and not seen[value] then
            seen[value] = true
            collectBuiltinNames(value, names, seen)
        end
    end
end

function state.createState(adapterRecord: any, options: any): any
    local adapter = adapterModule.validate(adapterRecord)
    local settings = validateStateOptions(options)

    local vm = {
        adapter = adapter,
        builtinNames = setmetatable({}, { __mode = "k" }),
        tableIterator = {},
        -- closure metadata stays reachable through each trampoline's upvalue, so weak values are safe
        closures = setmetatable({}, { __mode = "kv" }),
        threads = setmetatable({}, { __mode = "kv" }),
        current = nil,
    }
    vm.coroutine = thread.install()
    local root, auxiliary = sandbox.createRoot(vm)
    collectBuiltinNames(root, vm.builtinNames, { [root] = true })
    for _, entry in auxiliary do
        vm.builtinNames[entry.value] = entry.name
    end
    vm.fastcalls = {}
    for _, entry in ipairs(registry.entries) do
        if entry.fast then
            local owner = root
            if entry.owner ~= nil then
                owner = root[entry.owner]
            end
            if type(owner) == "table" and type(owner[entry.method]) == "function" then
                vm.fastcalls[entry.id] = owner[entry.method]
            end
        end
    end
    vm.fastpcalls = { [0] = root.pcall, [1] = root.xpcall }
    local function loadSource(source: any, shortSource: string, environment: any): (any?, string?)
        local blob, message = compiler.compile(source, settings.compileOptions, shortSource)
        if blob == nil then
            return nil, message
        end
        return loader.load(blob, root, environment)
    end
    -- loadstring compiles with the state defaults and runs the chunk on the calling thread
    vm.loadString = function(context: any, source: string, chunkName: string?): (any?, string?)
        environments.markUnsafe(context.environment)
        local shortSource = errors.shortSource(chunkName or source)
        local module, message = loadSource(source, shortSource, context.environment)
        if module == nil then
            return nil, message
        end
        local proto = module.protos[module.main + 1]
        return execute.makeClosure(context, proto, {}, shortSource, context.environment)
    end
    local stringMetatable = { __index = root.string }
    local vectorMetatable = {}
    vm.mirror = meta.create(adapter, stringMetatable, vectorMetatable)

    if settings.preFreeze ~= nil then
        settings.preFreeze({
            root = root,
            vectorMetatable = vectorMetatable,
        })
    end

    sandbox.freeze(adapter, root, stringMetatable, vectorMetatable)

    local proxyMetatable = sandbox.createProxyMetatable(root)
    adapter.raw.freeze(proxyMetatable)

    local function prepareEnvironment(scriptOptions: any): any
        if scriptOptions.environment ~= nil then
            return scriptOptions.environment
        end
        return sandbox.createEnvironment(adapter, vm.mirror, proxyMetatable, scriptOptions.capabilities)
    end

    local function createScript(_self: any, source: any, scriptOptions: any): (any?, string?)
        local scriptSettings = validateScriptOptions(scriptOptions)
        local environment = prepareEnvironment(scriptSettings)
        local chunkName = scriptSettings.chunkName or "=script"
        local module, message = loadSource(source, errors.shortSource(chunkName), environment)
        if module == nil then
            return nil, message
        end
        return scriptModule.new(vm, module, environment, chunkName)
    end

    local function loadScript(_self: any, blob: any, scriptOptions: any): (any?, string?)
        local scriptSettings = validateScriptOptions(scriptOptions)
        local environment = prepareEnvironment(scriptSettings)
        local chunkName = scriptSettings.chunkName or "=script"
        local module, message = loader.load(blob, root, environment)
        if module == nil then
            return nil, message
        end
        return scriptModule.new(vm, module, environment, chunkName)
    end

    return {
        createScript = createScript,
        loadScript = loadScript,
    }
end

return state
