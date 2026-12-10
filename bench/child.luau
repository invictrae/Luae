-- Compiles each requested level once per timing sample, then runs each level in an isolated child.
local fs = require("@lune/fs")
local process = require("@lune/process")

local Luae = require("../src")
local benchProcess = require("./process")
local protocol = require("./protocol")

local mode = process.args[1]
local path = process.args[2]
local order = process.args[3] or "O1,O0,O2"
local caseTimeout = tonumber(process.args[4]) or 120

if mode ~= "ours" then
    print("FAIL\tunknown child mode " .. tostring(mode))
    process.exit(1)
end

local function fail(message: string)
    print("FAIL\t" .. protocol.oneLine(message))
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

local COMPILE_SAMPLES = 5
local compiled = {}
for _, level in ipairs(levels) do
    local blob, message = nil, nil
    local samples = {}
    for _ = 1, COMPILE_SAMPLES do
        local started = os.clock()
        blob, message = Luae.compile(source, { optimizationLevel = level, debugLevel = 1 })
        samples[#samples + 1] = os.clock() - started
        if blob == nil then
            break
        end
    end
    table.sort(samples)
    compiled[level] = {
        blob = blob,
        message = message,
        compile = if blob ~= nil then samples[math.ceil(#samples / 2)] else 0,
    }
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
        -- The level child must die before the case child's own timeout kills us and leaves it running.
        local levelTimeout = math.max(1, caseTimeout - 5)
        local result = benchProcess.spawn("lune", { "run", "bench/level.luau", blobPath, caseName }, levelTimeout)
        if result.startError ~= nil then
            fail(name .. "\tspawn: " .. protocol.oneLine(result.startError))
        elseif result.timedOut then
            fail(name .. "\ttimed out")
        elseif not result.ok then
            fail(name .. "\tlevel: " .. protocol.oneLine(result.stderr))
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
