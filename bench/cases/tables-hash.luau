-- Table pressure: string keys, GETTABLEKS/SETTABLEKS, iteration and raw access.
local EXPECTED = 136697
local ROUNDS = 1800
local WIDTH = 32

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local entries = {}
        for index = 1, WIDTH do
            local key = "k" .. ((index * 7 + round) % WIDTH)
            entries[key] = (entries[key] or 0) + index
        end
        total += rawget(entries, "k0") or 0
        rawset(entries, "k1", (rawget(entries, "k1") or 0) + 1)
        for key, value in pairs(entries) do
            total += #key + value
        end
        total %= 1000003
    end
    return total
end

local function measure(): number
    local start = os.clock()
    local checksum = work()
    local elapsed = os.clock() - start
    assert(checksum == EXPECTED, "checksum " .. tostring(checksum))
    return elapsed
end

for _ = 1, 2 do
    measure()
end
local samples = table.create(7)
for index = 1, 7 do
    samples[index] = measure()
end
table.sort(samples)
print(string.format("BENCH %.6f %.6f %.6f %.0f", samples[4], samples[1], samples[7], EXPECTED))
