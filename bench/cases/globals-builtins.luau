-- Compiler O1 pressure: builtin fast paths through local aliases and direct global reads.
local EXPECTED = 76922
local ROUNDS = 10000

local floor = math.floor
local abs = math.abs
local byte = string.byte

local function work(): number
    local total = 0
    local counter = 0
    for round = 1, ROUNDS do
        counter = (counter + floor(round / 3) + abs(-round) + math.max(round, 2)) % 1000003
        total += counter + string.len("abc") + (string.byte("A") or 0) + (byte("B") or 0)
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
