-- run one compiled level per fresh process, so leftover garbage from an earlier level can't skew timings
local fs = require("@lune/fs")
local process = require("@lune/process")

local Luae = require("../src")
local lune = require("../src/hosts/lune")

local path = process.args[1]
local caseName = process.args[2] or "case"

local function oneLine(text: any): string
    return (tostring(text):gsub("[\r\n\t]+", " "))
end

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
    print("FAIL\tload: " .. oneLine(message or "unknown error"))
    process.exit(0)
end

local before = collectgarbage("count")
local ok, value = script:run()
local after = collectgarbage("count")
if not ok then
    print("FAIL\trun: " .. oneLine(value))
    process.exit(0)
end

for _, line in ipairs(output) do
    local median, min, max, checksum = line:match("^BENCH%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)$")
    if median ~= nil then
        print(table.concat({
            "RESULT",
            median,
            min,
            max,
            checksum,
            string.format("%.3f", after - before),
        }, "\t"))
        process.exit(0)
    end
end
print("FAIL\tno BENCH line")
process.exit(0)
