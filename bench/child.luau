-- Compiles each requested level once, then runs each level in an isolated child.
local fs = require("@lune/fs")
local process = require("@lune/process")

local Luae = require("../src")

local mode = process.args[1]
local path = process.args[2]
local order = process.args[3] or "O1,O0,O2"

if mode ~= "ours" then
    print("FAIL\tunknown child mode " .. tostring(mode))
    process.exit(1)
end

local function oneLine(text: any): string
    return (tostring(text):gsub("[\r\n\t]+", " "))
end

local function fail(message: string)
    print("FAIL\t" .. oneLine(message))
end

local function levelName(level: number): string
    return "O" .. level
end

local source = fs.readFile(path)
local caseName = path:match("([^/\\]+)%.luau$") or path

local levels = {}
for token in order:gmatch("[^,]+") do
    local level = tonumber(token:match("^O(%d)$"))
    if level == nil or level > 2 then
        fail("bad level order " .. order)
        process.exit(1)
    end
    table.insert(levels, level)
end

local compiled = {}
for _, level in ipairs(levels) do
    if compiled[level] == nil then
        local started = os.clock()
        local blob, message = Luae.compile(source, { optimizationLevel = level, debugLevel = 1 })
        local elapsed = os.clock() - started
        compiled[level] = { blob = blob, message = message, compile = elapsed }
    end
end

fs.writeDir("bench/results/tmp")
for _, level in ipairs(levels) do
    local entry = compiled[level]
    local name = levelName(level)
    if entry.blob == nil then
        fail(name .. "\tcompile: " .. (entry.message or "unknown error"))
    else
        local blobPath = string.format("bench/results/tmp/%s.%s.luac", caseName, name)
        fs.writeFile(blobPath, entry.blob)
        local ok, result = pcall(process.exec, "lune", { "run", "bench/level.luau", blobPath, caseName })
        if not ok then
            fail(name .. "\tspawn: " .. oneLine(result))
        elseif not result.ok then
            fail(name .. "\tlevel: " .. oneLine(result.stderr))
        else
            local median, min, max, checksum, heap = result.stdout:match("RESULT\t(%S+)\t(%S+)\t(%S+)\t(%S+)\t(%S+)")
            if median == nil then
                fail(name .. "\t" .. (result.stdout:match("FAIL\t(.*)") or "no record"))
            else
                print(table.concat({
                    "RESULT",
                    name,
                    median,
                    min,
                    max,
                    checksum,
                    string.format("%.9f", entry.compile),
                    tostring(#entry.blob),
                    heap,
                }, "\t"))
            end
        end
    end
end
process.exit(0)
