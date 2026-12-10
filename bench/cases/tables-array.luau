-- Table pressure: array construction, length, insert, remove and ipairs.
local EXPECTED = 315750
local ROUNDS = 2000
local SIZE = 32

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local items = table.create(SIZE)
        for index = 1, SIZE do
            items[index] = (index * 17 + round) % 251
        end
        total += #items
        table.insert(items, 1, round % 251)
        total += table.remove(items)
        for _, value in ipairs(items) do
            total += value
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
