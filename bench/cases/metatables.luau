-- stress the object model: __index, __newindex, __call and arithmetic metamethods
local EXPECTED = 124775
local ROUNDS = 5000

local Point = {}
Point.__index = Point

function Point.new(x: number, y: number): any
    return setmetatable({ x = x, y = y }, Point)
end

function Point:plus(other: any): any
    return Point.new(self.x + other.x, self.y + other.y)
end

function Point:sum(): number
    return self.x + self.y
end

Point.__add = function(left: any, right: any): any
    return Point.new(left.x + right.x, left.y + right.y)
end

local Defaults = {}
Defaults.__index = function(_self: any, key: string): string
    return key .. "!"
end
Defaults.__newindex = function(self: any, key: string, value: number): ()
    rawset(self, key, value * 2)
end

local Callable: any = setmetatable({}, {
    __call = function(_self: any, value: number): number
        return value + 1
    end,
})

local function work(): number
    local total = 0
    for round = 1, ROUNDS do
        local point = Point.new(round, 1)
        local combined = point + Point.new(2, 3)
        total += combined:sum() + point:plus(combined):sum()
        local record = setmetatable({}, Defaults)
        record.value = round
        total += record.value + #record.missing
        total += Callable(round)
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
