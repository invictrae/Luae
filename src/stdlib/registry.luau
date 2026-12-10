-- This table maps builtin names to their v14 fastcall ids.
local registry = {}

local IDS = {
    assert = 1,
    ["math.abs"] = 2,
    ["math.acos"] = 3,
    ["math.asin"] = 4,
    ["math.atan2"] = 5,
    ["math.atan"] = 6,
    ["math.ceil"] = 7,
    ["math.cosh"] = 8,
    ["math.cos"] = 9,
    ["math.deg"] = 10,
    ["math.exp"] = 11,
    ["math.floor"] = 12,
    ["math.fmod"] = 13,
    ["math.frexp"] = 14,
    ["math.ldexp"] = 15,
    ["math.log10"] = 16,
    ["math.log"] = 17,
    ["math.max"] = 18,
    ["math.min"] = 19,
    ["math.modf"] = 20,
    ["math.pow"] = 21,
    ["math.rad"] = 22,
    ["math.sinh"] = 23,
    ["math.sin"] = 24,
    ["math.sqrt"] = 25,
    ["math.tanh"] = 26,
    ["math.tan"] = 27,
    ["bit32.arshift"] = 28,
    ["bit32.band"] = 29,
    ["bit32.bnot"] = 30,
    ["bit32.bor"] = 31,
    ["bit32.bxor"] = 32,
    ["bit32.btest"] = 33,
    ["bit32.extract"] = 34,
    ["bit32.lrotate"] = 35,
    ["bit32.lshift"] = 36,
    ["bit32.replace"] = 37,
    ["bit32.rrotate"] = 38,
    ["bit32.rshift"] = 39,
    type = 40,
    ["string.byte"] = 41,
    ["string.char"] = 42,
    ["string.len"] = 43,
    typeof = 44,
    ["string.sub"] = 45,
    ["math.clamp"] = 46,
    ["math.sign"] = 47,
    ["math.round"] = 48,
    rawset = 49,
    rawget = 50,
    rawequal = 51,
    ["table.insert"] = 52,
    ["table.unpack"] = 53,
    ["vector.create"] = 54,
    ["bit32.countlz"] = 55,
    ["bit32.countrz"] = 56,
    select = 57,
    rawlen = 58,
    getmetatable = 60,
    setmetatable = 61,
    tonumber = 62,
    tostring = 63,
    ["bit32.byteswap"] = 64,
    ["buffer.readi8"] = 65,
    ["buffer.readu8"] = 66,
    ["buffer.writeu8"] = 67,
    ["buffer.writei8"] = 67,
    ["buffer.readi16"] = 68,
    ["buffer.readu16"] = 69,
    ["buffer.writeu16"] = 70,
    ["buffer.writei16"] = 70,
    ["buffer.readi32"] = 71,
    ["buffer.readu32"] = 72,
    ["buffer.writeu32"] = 73,
    ["buffer.writei32"] = 73,
    ["buffer.readf32"] = 74,
    ["buffer.writef32"] = 75,
    ["buffer.readf64"] = 76,
    ["buffer.writef64"] = 77,
    ["vector.magnitude"] = 78,
    ["vector.normalize"] = 79,
    ["vector.cross"] = 80,
    ["vector.dot"] = 81,
    ["vector.floor"] = 82,
    ["vector.ceil"] = 83,
    ["vector.abs"] = 84,
    ["vector.sign"] = 85,
    ["vector.clamp"] = 86,
    ["vector.min"] = 87,
    ["vector.max"] = 88,
    ["math.lerp"] = 89,
    ["vector.lerp"] = 90,
    ["math.isnan"] = 91,
    ["math.isinf"] = 92,
    ["math.isfinite"] = 93,
    unpack = 53,
}

-- These ids either share one id across functions or read the enclosing varargs, so the VM leaves them to the fallback.
local NOT_FAST = {
    [57] = true,
    [67] = true,
    [70] = true,
    [73] = true,
}

function registry.fastcallId(owner: string?, method: string): number?
    local key = if owner == nil then method else owner .. "." .. method
    return IDS[key]
end

-- One means a fixed single result; zero and negative mean the call may return none or many.
local RESULTS = {
    assert = -1,
    ["math.frexp"] = 2,
    ["math.modf"] = 2,
    select = -1,
    ["string.byte"] = -1,
    ["table.insert"] = 0,
    ["table.unpack"] = -1,
    unpack = -1,
    ["buffer.writeu8"] = 0,
    ["buffer.writei8"] = 0,
    ["buffer.writeu16"] = 0,
    ["buffer.writei16"] = 0,
    ["buffer.writeu32"] = 0,
    ["buffer.writei32"] = 0,
    ["buffer.writef32"] = 0,
    ["buffer.writef64"] = 0,
}

function registry.resultCount(owner: string?, method: string): number
    local key = if owner == nil then method else owner .. "." .. method
    return RESULTS[key] or 1
end

local entries = {}
for key, id in pairs(IDS) do
    local owner, method = key:match("^(.*)%.(.+)$")
    entries[#entries + 1] = {
        id = id,
        owner = owner,
        method = method or key,
        fast = NOT_FAST[id] ~= true,
    }
end
table.sort(entries, function(left: any, right: any): boolean
    if left.id ~= right.id then
        return left.id < right.id
    end
    return (left.owner or "") < (right.owner or "")
end)

registry.entries = entries

return registry
