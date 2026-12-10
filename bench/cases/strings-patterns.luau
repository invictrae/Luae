-- String pressure: concat, interpolation, find, match, gmatch and gsub.
local EXPECTED = 460683
local ROUNDS = 600
local PIECE = "alpha-123 beta-456 gamma-789 delta-012 "

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local text = string.rep(PIECE, 4) .. `round {round}`
        local count = 0
        for word, digits in string.gmatch(text, "(%a+)%-(%d+)") do
            count += #word + tonumber(digits) :: number
        end
        local start = string.find(text, "gamma-", 1, true)
        if start ~= nil then
            count += start
        end
        local matched = string.match(text, "(%a+)-(%d+)")
        if matched ~= nil then
            count += #matched
        end
        count += #string.gsub(text, "%d+", "0")
        count += #string.format("%d:%s", round, string.sub(text, 1, 12))
        total = (total + count) % 1000003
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
