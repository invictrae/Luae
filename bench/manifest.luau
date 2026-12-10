local fs = require("@lune/fs")

local manifest = {
    defaultTimeout = 120,
    quick = {
        "arith",
        "calls",
        "tables-array",
        "strings-patterns",
        "mixed-conformance",
    },
    cases = {
        { case = "arith", tier = "dispatch", checksum = 294178 },
        { case = "calls", tier = "calls", checksum = 64088990 },
        { case = "tables-array", tier = "tables", checksum = 315750 },
        { case = "tables-hash", tier = "tables", checksum = 136697 },
        { case = "strings-patterns", tier = "strings", checksum = 460683 },
        { case = "sort", tier = "stdlib", checksum = 804252 },
        { case = "pack-buffer", tier = "stdlib", checksum = 720322 },
        { case = "closures", tier = "upvalues", checksum = 79668 },
        { case = "coroutines", tier = "coroutines", checksum = 547389 },
        { case = "metatables", tier = "object model", checksum = 124775 },
        { case = "globals-builtins", tier = "compiler O1", checksum = 76922 },
        { case = "inlining-unrolling", tier = "compiler O2", checksum = 777877 },
        { case = "mixed-conformance", tier = "end-to-end", checksum = 24780 },
    },
    timeouts = {},
}

function manifest.validate(): ()
    if #manifest.cases ~= 13 then
        error(string.format("bench manifest must list 13 cases, got %d", #manifest.cases), 0)
    end
    local seen = {}
    for _, case in ipairs(manifest.cases) do
        if seen[case.case] then
            error(case.case .. " appears twice in the bench manifest", 0)
        end
        seen[case.case] = true
        if type(case.tier) ~= "string" or case.tier == "" then
            error(case.case .. " has no tier", 0)
        end
        if type(case.checksum) ~= "number" then
            error(case.case .. " has no numeric checksum", 0)
        end
        local path = "bench/cases/" .. case.case .. ".luau"
        if not fs.isFile(path) then
            error(path .. " is listed but missing", 0)
        end
    end
    if #manifest.quick ~= 5 then
        error(string.format("bench manifest must list 5 quick cases, got %d", #manifest.quick), 0)
    end
    for _, name in ipairs(manifest.quick) do
        if not seen[name] then
            error(name .. " is in the quick subset but not a case", 0)
        end
    end
    for name in pairs(manifest.timeouts) do
        if not seen[name] then
            error(name .. " has a timeout override but is not a case", 0)
        end
        if type(manifest.timeouts[name]) ~= "number" or manifest.timeouts[name] <= 0 then
            error(name .. " has an invalid timeout override", 0)
        end
    end
end

return manifest
