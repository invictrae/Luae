-- v14 builtin identities shared by the compiler and the VM
local registry = {}

export type Entry = {
    owner: string?,
    method: string,
    id: number,
    fast: boolean,
    results: number,
    fold: boolean,
}

local ROOT = {
    assert = { id = 1, results = -1 },
    type = { id = 40, fold = true },
    typeof = { id = 44, fold = true },
    rawset = { id = 49 },
    rawget = { id = 50 },
    rawequal = { id = 51 },
    unpack = { id = 53, results = -1 },
    select = { id = 57, fast = false, results = -1 },
    rawlen = { id = 58 },
    getmetatable = { id = 60 },
    setmetatable = { id = 61 },
    tonumber = { id = 62 },
    tostring = { id = 63 },
}

local LIBRARIES = {
    math = {
        abs = { id = 2, fold = true },
        acos = { id = 3, fold = true },
        asin = { id = 4, fold = true },
        atan2 = { id = 5, fold = true },
        atan = { id = 6, fold = true },
        ceil = { id = 7, fold = true },
        cosh = { id = 8, fold = true },
        cos = { id = 9, fold = true },
        deg = { id = 10, fold = true },
        exp = { id = 11, fold = true },
        floor = { id = 12, fold = true },
        fmod = { id = 13, fold = true },
        frexp = { id = 14, results = 2 },
        ldexp = { id = 15, fold = true },
        log10 = { id = 16, fold = true },
        log = { id = 17, fold = true },
        max = { id = 18, fold = true },
        min = { id = 19, fold = true },
        modf = { id = 20, results = 2 },
        pow = { id = 21, fold = true },
        rad = { id = 22, fold = true },
        sinh = { id = 23, fold = true },
        sin = { id = 24, fold = true },
        sqrt = { id = 25, fold = true },
        tanh = { id = 26, fold = true },
        tan = { id = 27, fold = true },
        clamp = { id = 46, fold = true },
        sign = { id = 47, fold = true },
        round = { id = 48, fold = true },
        lerp = { id = 89, fold = true },
        isnan = { id = 91, fold = true },
        isinf = { id = 92, fold = true },
        isfinite = { id = 93, fold = true },
    },
    bit32 = {
        arshift = { id = 28, fold = true },
        band = { id = 29, fold = true },
        bnot = { id = 30, fold = true },
        bor = { id = 31, fold = true },
        bxor = { id = 32, fold = true },
        btest = { id = 33, fold = true },
        extract = { id = 34, fold = true },
        lrotate = { id = 35, fold = true },
        lshift = { id = 36, fold = true },
        replace = { id = 37, fold = true },
        rrotate = { id = 38, fold = true },
        rshift = { id = 39, fold = true },
        countlz = { id = 55 },
        countrz = { id = 56 },
        byteswap = { id = 64 },
    },
    string = {
        byte = { id = 41, fold = true, results = -1 },
        char = { id = 42, fold = true },
        len = { id = 43, fold = true },
        sub = { id = 45, fold = true },
    },
    table = {
        insert = { id = 52, results = 0 },
        unpack = { id = 53, results = -1 },
    },
    vector = {
        create = { id = 54 },
        magnitude = { id = 78 },
        normalize = { id = 79 },
        cross = { id = 80 },
        dot = { id = 81 },
        floor = { id = 82 },
        ceil = { id = 83 },
        abs = { id = 84 },
        sign = { id = 85 },
        clamp = { id = 86 },
        min = { id = 87 },
        max = { id = 88 },
        lerp = { id = 90 },
    },
    buffer = {
        readi8 = { id = 65 },
        readu8 = { id = 66 },
        writeu8 = { id = 67, fast = false, results = 0 },
        writei8 = { id = 67, fast = false, results = 0 },
        readi16 = { id = 68 },
        readu16 = { id = 69 },
        writeu16 = { id = 70, fast = false, results = 0 },
        writei16 = { id = 70, fast = false, results = 0 },
        readi32 = { id = 71 },
        readu32 = { id = 72 },
        writeu32 = { id = 73, fast = false, results = 0 },
        writei32 = { id = 73, fast = false, results = 0 },
        readf32 = { id = 74 },
        writef32 = { id = 75, results = 0 },
        readf64 = { id = 76 },
        writef64 = { id = 77, results = 0 },
    },
}

local entries = {}

local function addGroup(source: any, owner: string?)
    for method, spec in pairs(source) do
        entries[#entries + 1] = {
            owner = owner,
            method = method,
            id = spec.id,
            fast = spec.fast ~= false,
            results = spec.results or 1,
            fold = spec.fold == true,
        }
    end
end

addGroup(ROOT, nil)
for owner, group in pairs(LIBRARIES) do
    addGroup(group, owner)
end

table.sort(entries, function(left: Entry, right: Entry): boolean
    if left.id ~= right.id then
        return left.id < right.id
    end
    if left.owner ~= right.owner then
        return (left.owner or "") < (right.owner or "")
    end
    return left.method < right.method
end)

local function displayName(entry: Entry): string
    if entry.owner == nil then
        return entry.method
    end
    return entry.owner .. "." .. entry.method
end

local byOwner: { [string]: { [string]: Entry } } = {}
for _, entry in ipairs(entries) do
    local key = entry.owner or ""
    local group = byOwner[key]
    if group == nil then
        group = {}
        byOwner[key] = group
    end
    group[entry.method] = entry
end

function registry.entry(owner: string?, method: string): Entry?
    local group = byOwner[owner or ""]
    if group == nil then
        return nil
    end
    return group[method]
end

function registry.bind(root: any): { [number]: any }
    local fastcalls = {}
    local fastNames = {}
    for _, entry in ipairs(entries) do
        local owner = root
        if entry.owner ~= nil then
            owner = root[entry.owner]
            if type(owner) ~= "table" then
                error("luae: builtin library " .. entry.owner .. " is missing", 0)
            end
        end
        local fn = owner[entry.method]
        if type(fn) ~= "function" then
            error("luae: builtin " .. displayName(entry) .. " is missing", 0)
        end
        if entry.fast then
            local existing = fastcalls[entry.id]
            if existing ~= nil and not rawequal(existing, fn) then
                error(
                    string.format(
                        "luae: builtin id %d is shared by %s and %s",
                        entry.id,
                        fastNames[entry.id],
                        displayName(entry)
                    ),
                    0
                )
            end
            if existing == nil then
                fastNames[entry.id] = displayName(entry)
                fastcalls[entry.id] = fn
            end
        end
    end
    return fastcalls
end

return registry
