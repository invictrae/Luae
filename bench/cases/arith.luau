-- Dispatch pressure: numeric for, arithmetic, comparisons and if-expressions.
local EXPECTED = 294178
local OUTER = 2700
local INNER = 32

local function work(): number
    local total = 0
    for outer = 1, OUTER do
        local sum = 0
        for inner = 1, INNER do
            local value = (inner * 7 + outer) % 1000
            if value % 2 == 0 then
                sum += value // 2
            else
                sum += value * 3 + 1
            end
            sum %= 100003
        end
        total = (total + sum) % 1000003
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
