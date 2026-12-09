-- Track safe environments by table identity, where a table is safe only while it is in the map.
local environments = {}

local safe = setmetatable({}, { __mode = "k" })

function environments.markSafe(environment: any)
    safe[environment] = true
end

function environments.markUnsafe(environment: any)
    safe[environment] = nil
end

function environments.isSafe(environment: any): boolean
    return safe[environment] == true
end

return environments
