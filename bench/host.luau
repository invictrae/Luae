-- run a module chunk built by luau-compile; we never feed external blobs to the 0.749 binary
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local path = process.args[1]
if path == nil then
    print("FAIL\tno blob path")
    process.exit(0)
end

local function oneLine(text: any): string
    return (tostring(text):gsub("[\r\n\t]+", " "))
end

local environment = setmetatable({}, { __index = getfenv(0) })
environment._G = environment

local ok, chunk = pcall(luau.load, fs.readFile(path), {
    debugName = "=" .. (path:match("([^/\\]+)%.luac$") or path),
    environment = environment,
    injectGlobals = false,
})
if not ok then
    print("FAIL\t" .. oneLine(chunk))
    process.exit(0)
end

local results = table.pack(pcall(chunk))
if not results[1] then
    print("FAIL\t" .. oneLine(results[2]))
    process.exit(0)
end

print("PASS")
process.exit(0)
