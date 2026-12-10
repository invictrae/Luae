-- Upvalue pressure: CAPTURE, CLOSEUPVALS and closure creation.
local EXPECTED = 79668
local ROUNDS = 12000
local SHARED = 200

local function makeCounter(seed: number): (number) -> number
    local count = seed
    return function(step: number): number
        count += step
        return count
    end
end

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local counter = makeCounter(round)
        total += counter(1) + counter(2)
        total %= 1000003
    end
    local callbacks = table.create(SHARED)
    for index = 1, SHARED do
        callbacks[index] = function(): number
            return index
        end
    end
    for index = 1, SHARED do
        total += callbacks[index]()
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
