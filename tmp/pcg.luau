local parts = {}
local MULTIPLIER = { 32557, 19605, 62509, 22609 }

local state = { 0, 0, 0, 0 }

local function multiply(stateLimbs: { number }, multiplier: { number }): { number }
    local product = { 0, 0, 0, 0 }
    for i = 1, 4 do
        local carry = 0
        for j = 1, 5 - i do
            local index = i + j - 1
            local current = product[index] + carry + stateLimbs[i] * multiplier[j]
            product[index] = current % 65536
            carry = (current - product[index]) / 65536
        end
    end
    return product
end

local function addLimbs(target: { number }, addend: { number }): { number }
    local carry = 0
    for i = 1, 4 do
        local current = target[i] + addend[i] + carry
        target[i] = current % 65536
        carry = (current - target[i]) / 65536
    end
    return target
end

local function next(): number
    local lo = state[1] + state[2] * 65536
    local hi = state[3] + state[4] * 65536
    state = multiply(state, MULTIPLIER)
    addLimbs(state, { 105, 0, 0, 0 })
    local shiftLo = bit32.band(bit32.bor(bit32.rshift(lo, 18), bit32.lshift(hi, 14)), 0xFFFFFFFF)
    local shiftHi = bit32.rshift(hi, 18)
    local qlo = bit32.bxor(shiftLo, lo)
    local qhi = bit32.bxor(shiftHi, hi)
    local xorshifted = bit32.band(bit32.bor(bit32.rshift(qlo, 27), bit32.lshift(qhi, 5)), 0xFFFFFFFF)
    local rot = bit32.rshift(hi, 27)
    return bit32.rrotate(xorshifted, rot)
end

local function seed(value: number)
    state = { 0, 0, 0, 0 }
    next()
    local low = if value < 0 then value + 4294967296 else value
    local high = if value < 0 then 4294967295 else 0
    addLimbs(state, { low % 65536, math.floor(low / 65536) % 65536, high % 65536, math.floor(high / 65536) })
    next()
end

local function random(): number
    local rl = next()
    local rh = next()
    return (rh * 4294967296 + rl) / 18446744073709551616
end

local function mulHigh32(u: number, r: number): number
    local product = multiply({ u % 65536, math.floor(u / 65536), 0, 0 }, { r % 65536, math.floor(r / 65536), 0, 0 })
    return product[3] + product[4] * 65536
end

seed(0)
for i = 1, 6 do
    table.insert(parts, tostring(random(), ","))
end
print(table.concat(parts, ",")) parts = {}
seed(0)
for i = 1, 6 do
    table.insert(parts, tostring(1 + mulHigh32(10, next()), ","))
end
print(table.concat(parts, ",")) parts = {}
seed(0)
for i = 1, 6 do
    table.insert(parts, tostring(-5 + mulHigh32(11, next()), ","))
end
print(table.concat(parts, ",")) parts = {}
seed(42)
for i = 1, 3 do
    table.insert(parts, tostring(random(), ","))
end
print(table.concat(parts, ",")) parts = {}
