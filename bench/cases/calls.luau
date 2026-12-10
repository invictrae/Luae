-- Call pressure: direct calls, NAMECALL, varargs, multiple returns and recursion.
local EXPECTED = 64088990
local ROUNDS = 8000

local function second(): number
    return 2
end

local function first(): (number, number)
    return 1, second()
end

local object = {}

function object:method(left: number, right: number): number
    return left + right
end

local function sum(...: number): number
    local total = 0
    for index = 1, select("#", ...) do
        total += select(index, ...) :: number
    end
    return total
end

local function fibonacci(value: number): number
    if value < 2 then
        return value
    end
    return fibonacci(value - 1) + fibonacci(value - 2)
end

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local left, right = first()
        total += left + right + object:method(round, 1) + sum(round, left, right, round % 7)
    end
    return total + fibonacci(16)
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
