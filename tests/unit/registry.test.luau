local lune = require("../../src/hosts/lune")
local registry = require("../../src/stdlib/registry")
local stdlib = require("../../src/stdlib")

local function newRoot(): any
    return stdlib.create({
        adapter = lune,
        builtinNames = {},
        threads = {},
    })
end

local root = newRoot()
local fastcalls = registry.bind(root)
assert(fastcalls[53] == root.unpack, "unpack alias did not bind to its fastcall id")
assert(fastcalls[53] == root.table.unpack, "table.unpack alias did not share the unpack fastcall")
assert(fastcalls[18] == root.math.max, "math.max did not bind to its fastcall id")
assert(fastcalls[57] == nil, "select bound a fastcall despite reading varargs")
assert(fastcalls[67] == nil, "buffer.writeu8 bound a fastcall despite its shared id")
assert(fastcalls[70] == nil, "buffer.writeu16 bound a fastcall despite its shared id")
assert(fastcalls[73] == nil, "buffer.writeu32 bound a fastcall despite its shared id")

local selectEntry = assert(registry.entry(nil, "select"))
assert(selectEntry.id == 57 and not selectEntry.fast, "select entry lost its identity or fastcall exclusion")
local absEntry = assert(registry.entry("math", "abs"))
assert(absEntry.id == 2 and absEntry.fold and absEntry.results == 1, "math.abs facts are wrong")
local frexpEntry = assert(registry.entry("math", "frexp"))
assert(frexpEntry.results == 2 and not frexpEntry.fold, "math.frexp facts are wrong")
assert(registry.entry("nope", "missing") == nil, "unknown builtin resolved")

local missing = newRoot()
missing.assert = nil
local ok, message = pcall(registry.bind, missing)
assert(not ok, "a missing builtin bound silently")
assert(
    tostring(message):find("builtin assert is missing", 1, true) ~= nil,
    "missing builtin error is wrong: " .. tostring(message)
)

local conflicting = newRoot()
conflicting.table.unpack = function() end
ok, message = pcall(registry.bind, conflicting)
assert(not ok, "conflicting shared fastcall id bound silently")
assert(tostring(message):find("builtin id 53", 1, true) ~= nil, "shared id error is wrong: " .. tostring(message))

print("registry: ok")
