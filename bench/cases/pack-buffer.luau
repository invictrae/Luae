-- Stdlib pressure: string.pack/unpack/packsize and buffer reads and writes.
local EXPECTED = 720322
local ROUNDS = 3600

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local packed = string.pack("<i4i4i4", round, -round, round * 3)
        local left, right, triple = string.unpack("<i4i4i4", packed)
        total += left + right + triple
        total += #packed + string.packsize("<i4i4i4")
        local bytes = buffer.create(16)
        buffer.writeu32(bytes, 0, round)
        buffer.writeu16(bytes, 4, round % 65536)
        buffer.writei8(bytes, 6, round % 127)
        total += buffer.readu32(bytes, 0) + buffer.readu16(bytes, 4) + buffer.readi8(bytes, 6)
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
