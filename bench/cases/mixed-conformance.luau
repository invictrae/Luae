-- End-to-end pressure: a tokenizer and table walk shaped like conformance work.
local EXPECTED = 24780
local ROUNDS = 15
local SOURCE = string.rep("local total = 42 + foo(bar, baz) -- note\nif total > 0 then print(total) end\n", 12)

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local counts: { [string]: number } = {}
        for word in string.gmatch(SOURCE, "%a[%w_]*") do
            counts[word] = (counts[word] or 0) + 1
        end
        for number in string.gmatch(SOURCE, "%d+") do
            total += tonumber(number) :: number
        end
        for operator in string.gmatch(SOURCE, "[%+%-%*/%(%)]") do
            total += #operator
        end
        for _, count in pairs(counts) do
            total += count
        end
        total += #string.gsub(SOURCE, "(%a+)%s*%(%s*", "%1(")
        total += round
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
