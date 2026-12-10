-- O2 compiler stress: inlining heuristics and unrolling constant numeric for loops
local EXPECTED = 777877
local ROUNDS = 9000

local function addThree(a: number, b: number, c: number): number
    return a + b + c
end

local function square(value: number): number
    return value * value
end

local function constantLoop(base: number): number
    local total = 0
    for index = 1, 10 do
        total += base * index
    end
    return total
end

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        total += addThree(round, 1, 2) + square(round % 10) + constantLoop(round % 5)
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
