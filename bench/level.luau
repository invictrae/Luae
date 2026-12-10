-- Runs one compiled level in a fresh process so a prior level's garbage cannot slow it.
local fs = require("@lune/fs")
local process = require("@lune/process")

local Luae = require("../src")
local lune = require("../src/hosts/lune")
local protocol = require("./protocol")

local path = process.args[1]
local caseName = process.args[2] or "case"

if path == nil then
    print("FAIL\tno blob path")
    process.exit(0)
end

local blob = fs.readFile(path)
local output = {}
local state = Luae.createState(lune)
local script, message = state:loadScript(blob, {
    chunkName = "=" .. caseName,
    capabilities = {
        print = function(...: any)
            local parts = table.create(select("#", ...))
            for index = 1, select("#", ...) do
                parts[index] = tostring((select(index, ...)))
            end
            table.insert(output, table.concat(parts, " "))
        end,
    },
})
if script == nil then
    print("FAIL\tload: " .. protocol.oneLine(message or "unknown error"))
    process.exit(0)
end

-- Lune exposes only collectgarbage("count"), so the delta includes garbage that could not be collected first.
local before = collectgarbage("count")
local ok, value = script:run()
local after = collectgarbage("count")
if not ok then
    print("FAIL\trun: " .. protocol.oneLine(value))
    process.exit(0)
end

local bench = protocol.parseBench(table.concat(output, "\n"))
if bench == nil then
    print("FAIL\tno BENCH line")
    process.exit(0)
end
print(table.concat({
    "RESULT",
    bench.median,
    bench.min,
    bench.max,
    bench.checksum,
    string.format("%.3f", after - before),
}, "\t"))
process.exit(0)
