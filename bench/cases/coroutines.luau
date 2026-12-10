-- Coroutine pressure: create, resume, yield, status and completion.
local EXPECTED = 547389
local ROUNDS = 5000

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local thread = coroutine.create(function(value: number): number
            local first = coroutine.yield(value + 1)
            local second = coroutine.yield(first + 1)
            return second
        end)
        local ok1, first = coroutine.resume(thread, round)
        local ok2, second = coroutine.resume(thread, (first :: number) + 1)
        local ok3, last = coroutine.resume(thread, (second :: number) + 1)
        if ok1 and ok2 and ok3 and coroutine.status(thread) == "dead" then
            total += (first :: number) + (second :: number) + (last :: number)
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
