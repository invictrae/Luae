-- Stdlib pressure: table.sort with a comparator over deterministic arrays.
local EXPECTED = 804252
local ROUNDS = 24
local SIZE = 400

local function fill(size: number, seed: number): { number }
    local items = table.create(size)
    local value = seed
    for index = 1, size do
        value = (value * 16807) % 2147483647
        items[index] = value % 100000
    end
    return items
end

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local items = fill(SIZE, round)
        table.sort(items)
        total += items[1] + items[SIZE]
        table.sort(items, function(left: number, right: number): boolean
            return left > right
        end)
        total += items[1] + items[SIZE]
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
