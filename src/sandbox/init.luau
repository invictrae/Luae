local stdlib = require("./stdlib")

local sandbox = {}

function sandbox.createRoot(vm: any): ({ [string]: any }, { { name: string, value: any } })
    local root, auxiliary = stdlib.create(vm)
    local adapter = vm.adapter
    root._VERSION = "Luau"
    root._G = root
    for _, value in root do
        if type(value) == "table" and value ~= root then
            adapter.raw.freeze(value)
        end
    end
    return root, auxiliary
end

function sandbox.createProxyMetatable(root: any): any
    return { __index = root }
end

local function validateCapabilities(capabilities: any)
    for key, value in pairs(capabilities) do
        if type(key) ~= "string" then
            error("luae: capability names must be strings, got " .. type(key), 0)
        end
        if key == "_G" then
            error("luae: capability name _G is reserved", 0)
        end
        if value == nil then
            error("luae: capability " .. key .. " must not be nil", 0)
        end
    end
end

function sandbox.createEnvironment(adapter: any, mirror: any, proxyMetatable: any, capabilities: any): any
    local environment = {}
    mirror:setMetatable(environment, proxyMetatable)
    adapter.raw.set(environment, "_G", environment)
    if capabilities ~= nil then
        validateCapabilities(capabilities)
        for key, value in pairs(capabilities) do
            adapter.raw.set(environment, key, value)
        end
    end
    return environment
end

return sandbox
