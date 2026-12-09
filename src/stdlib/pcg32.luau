-- PCG32 with the 64-bit state held as four 16-bit limbs.
local pcg32 = {}

local MULTIPLIER = { 32557, 19605, 62509, 22609 }
local INCREMENT = 105
local TWO32 = 4294967296

function pcg32.create(adapter: any): any
    local bits = adapter.bit
    local state = { 0, 0, 0, 0 }
    local product = { 0, 0, 0, 0 }

    local function step(): number
        local low = state[1] + state[2] * 65536
        local high = state[3] + state[4] * 65536
        for index = 1, 4 do
            product[index] = 0
        end
        for i = 1, 4 do
            local carry = 0
            for j = 1, 5 - i do
                local index = i + j - 1
                local current = product[index] + carry + state[i] * MULTIPLIER[j]
                product[index] = current % 65536
                carry = (current - product[index]) / 65536
            end
        end
        local carry = INCREMENT
        for index = 1, 4 do
            local current = product[index] + carry
            product[index] = current % 65536
            carry = (current - product[index]) / 65536
        end
        state[1], state[2], state[3], state[4] = product[1], product[2], product[3], product[4]

        local shiftedLow = bits.bor(bits.rshift(low, 18), bits.lshift(high, 14))
        local shiftedHigh = bits.rshift(high, 18)
        local xorshifted =
            bits.bor(bits.rshift(bits.bxor(shiftedLow, low), 27), bits.lshift(bits.bxor(shiftedHigh, high), 5))
        return bits.rrotate(xorshifted, bits.rshift(high, 27))
    end

    local function seed(value: number)
        state[1], state[2], state[3], state[4] = 0, 0, 0, 0
        step()
        local low = value
        local high = 0
        if value < 0 then
            low += TWO32
            high = 4294967295
        end
        local addend = { low % 65536, math.floor(low / 65536) % 65536, high % 65536, math.floor(high / 65536) }
        local carry = 0
        for index = 1, 4 do
            local current = state[index] + addend[index] + carry
            state[index] = current % 65536
            carry = (current - state[index]) / 65536
        end
        step()
    end

    -- The high 32 bits of left * right for two 32-bit factors.
    local function mulHigh(left: number, right: number): number
        local leftLow = left % 65536
        local leftHigh = math.floor(left / 65536)
        local rightLow = right % 65536
        local rightHigh = math.floor(right / 65536)
        local low = leftLow * rightLow
        local middle = leftLow * rightHigh + leftHigh * rightLow + math.floor(low / 65536)
        return leftHigh * rightHigh + math.floor(middle / 65536)
    end

    return { next = step, seed = seed, mulHigh = mulHigh }
end

return pcg32
