local Luae = require("../../src")
local lune = require("../../src/hosts/lune")

local function capture(): (any, { string })
    local lines = {}
    local adapter = table.clone(lune)
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    return Luae.createState(adapter), lines
end

local function expectOutput(source: string, expected: string, label: string?)
    local state, lines = capture()
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == true, string.format("%s: %s", label or source, tostring(value)))
    local text = table.concat(lines)
    assert(text == expected, string.format("%s: expected %q, got %q", label or source, expected, text))
end

local function expectError(source: string, expected: string, label: string?)
    local state = Luae.createState(lune)
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == false, string.format("%s: expected an error", label or source))
    assert(value == expected, string.format("%s: expected %q, got %q", label or source, expected, tostring(value)))
end

local function installHelpers(context: any)
    local metatable = context.vectorMetatable
    local vec = lune.vector
    local function check(value: any, position: number)
        if value == nil then
            error("missing argument #" .. position .. " (vector expected)", 0)
        end
        if typeof(value) ~= "vector" then
            error("invalid argument #" .. position .. " (vector expected, got " .. typeof(value) .. ")", 0)
        end
    end
    local function dot(a: any, b: any): number
        check(a, 1)
        check(b, 2)
        return vec.dot(a, b)
    end
    local function cross(a: any, b: any): any
        check(a, 1)
        check(b, 2)
        return vec.cross(a, b)
    end
    metatable.__index = function(value: any, member: string): any
        if member == "Magnitude" then
            return vec.magnitude(value)
        elseif member == "Unit" then
            return vec.normalize(value)
        elseif member == "Dot" then
            return dot
        elseif member == "Cross" then
            return cross
        end
        error(member .. " is not a valid member of vector", 0)
    end
end

local function expectHelperOutput(source: string, expected: string, label: string)
    local lines = {}
    local adapter = table.clone(lune)
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    local state = Luae.createState(adapter, { preFreeze = installHelpers })
    local script, message = state:createScript(source, { chunkName = "=case" })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == true, string.format("%s: %s", label, tostring(value)))
    local text = table.concat(lines)
    assert(text == expected, string.format("%s: expected %q, got %q", label, expected, text))
end

expectOutput(
    "local v = vector.create(1, 2, 3)\n"
        .. "print(type(v), typeof(v), tostring(v))\n"
        .. "print(v == vector.create(1, 2, 3), v ~= vector.create(1, 2, 4))\n"
        .. "print(rawequal(vector.create(0, 1, 2), vector.create(-0, 1, 2)))\n"
        .. "local nanv = vector.create(0 / 0, 0 / 0, 0 / 0)\n"
        .. "print(nanv == nanv, nanv ~= nanv)\n"
        .. "print(tostring(vector.create(-1, 2, 0.5)))\n"
        .. "print(tostring(vector.create(0.1, 0, 0)))\n",
    "vector\tvector\t1, 2, 3\ntrue\ttrue\ntrue\nfalse\ttrue\n-1, 2, 0.5\n" .. "0.10000000149011612, 0, 0\n",
    "vector identity and printing"
)

expectOutput(
    "local t = {}\n"
        .. "t[vector.create(1, 2, 3)] = 42\n"
        .. "print(t[vector.create(1, 2, 3)], t[vector.create(1, 2, 4)] == nil)\n"
        .. "t[vector.create(0, 0, 0)] = 'hello'\n"
        .. "print(t[vector.create(0, -0, 0)], t[vector.create(-0, 0, 0)])\n"
        .. "print(pcall(function() local q = {} q[vector.create(0 / 0, 2, 3)] = 1 end))\n"
        .. "print(pcall(function() rawset({}, vector.create(1, 0 / 0, 3), 1) end))\n",
    "42\ttrue\nhello\thello\nfalse\ttable index contains NaN\nfalse\ttable index contains NaN\n",
    "vector table keys and NaN rejection"
)

expectOutput(
    "local v = vector.create(1, 2, 4)\n"
        .. "print(v + vector.create(8, 16, 24) == vector.create(9, 18, 28))\n"
        .. "print(v - vector.create(8, 16, 24) == vector.create(-7, -14, -20))\n"
        .. "print(v * 8 == vector.create(8, 16, 32), 8 * v == vector.create(8, 16, 32))\n"
        .. "print(v * '8' == vector.create(8, 16, 32), '8' * v == vector.create(8, 16, 32))\n"
        .. "print(v * -0.125 == vector.create(-0.125, -0.25, -0.5))\n"
        .. "print(v / 8 == vector.create(0.125, 0.25, 0.5))\n"
        .. "print(8 / vector.create(8, 16, 24) == vector.create(1, 0.5, 1 / 3))\n"
        .. "print(v / vector.create(8, 16, 24) == vector.create(1 / 8, 2 / 16, 4 / 24))\n"
        .. "print(vector.create(1, 3, 5) // 2 == vector.create(0, 1, 2))\n"
        .. "print(10 // vector.create(1, 2, 3) == vector.create(10, 5, 3))\n"
        .. "print(vector.create(10, 9, 8) // vector.create(1, 2, 3) == vector.create(10, 4, 2))\n"
        .. "print(-v == vector.create(-1, -2, -4))\n",
    "true\ntrue\ntrue\ttrue\ntrue\ttrue\n" .. string.rep("true\n", 8),
    "vector arithmetic and floor division"
)

expectOutput(
    "local v = vector.create(1, 2, 3)\n"
        .. "print(v.x, v.X, v.y, v.Y, v.z, v.Z)\n"
        .. "print(v.x == 1 and v['y'] == 2 and v['Z'] == 3)\n"
        .. "local function getcomp(value, field) return value[field] end\n"
        .. "print(getcomp(v, 'x'), getcomp(v, 'y'), getcomp(v, 'z'))\n",
    "1\t1\t2\t2\t3\t3\ntrue\n1\t2\t3\n",
    "vector component access"
)

expectOutput(
    "local vec = vector\n"
        .. "print(vec.magnitude(vec.create(1, 2, 2)))\n"
        .. "print(vec.normalize(vec.create(2, 0, 0)) == vec.create(1, 0, 0))\n"
        .. "local zero = vec.normalize(vec.create(0, 0, 0))\n"
        .. "print(zero.x ~= zero.x, zero.y ~= zero.y)\n"
        .. "print(vec.cross(vec.create(1, 0, 0), vec.create(0, 1, 0)) == vec.create(0, 0, 1))\n"
        .. "print(vec.dot(vec.create(1, 2, 4), vec.create(5, 6, 7)))\n"
        .. "print(math.abs(vec.angle(vec.create(1, 2, 3), vec.create(4, 5, 6)) - 0.2257259) < 0.00001)\n"
        .. "print(vec.angle(vec.create(1, 0, 0), vec.create(0, 1, 0), vec.create(0, 0, 1)) == math.pi / 2)\n"
        .. "print(vec.floor(vec.create(1.5, -1.5, 3)) == vec.create(1, -2, 3))\n"
        .. "print(vec.ceil(vec.create(1.5, -1.5, 3)) == vec.create(2, -1, 3))\n"
        .. "print(vec.abs(vec.create(-1, -0, math.huge)).z == math.huge)\n"
        .. "print(vec.sign(vec.create(-10, 0, 10)) == vec.create(-1, 0, 1))\n"
        .. "print(vec.clamp(vec.create(1, 1, 1), vec.create(0, 1, 2), vec.create(3, 3, 3)) == vec.create(1, 1, 2))\n"
        .. "print(vec.max(vec.create(1, 2, 3), vec.create(2, 3, 4), vec.create(3, 4, 5)) == vec.create(3, 4, 5))\n"
        .. "print(vec.min(vec.create(1, 2, 3), vec.create(2, 3, 4)) == vec.create(1, 2, 3))\n"
        .. "print(vec.min(vec.create(1, 0, 0), vec.create(0 / 0, 0, 0)).x)\n"
        .. "print(vec.lerp(vec.create(0, 0, 0), vec.create(10, 10, 10), 0.25) == vec.create(2.5, 2.5, 2.5))\n"
        .. "print(vec.lerp(vec.zero, vec.one, 1) == vec.one)\n"
        .. "print(vec.zero == vec.create(0, 0, 0), vec.one == vec.create(1, 1, 1))\n"
        .. "print(vec.create(1, 2) == vec.create(1, 2, 0), select('#', vec.dot(vec.one, vec.one)))\n",
    "3\ntrue\ntrue\ttrue\ntrue\n45\ntrue\ntrue\ntrue\ntrue\ntrue\ntrue\ntrue\ntrue\ntrue\n1\n"
        .. "true\ntrue\ntrue\ttrue\ntrue\t1\n",
    "vector library members"
)

expectOutput(
    "print(table.isfrozen(getmetatable(vector.create(1, 2, 3))))\n"
        .. "print(getmetatable(vector.one) == getmetatable(vector.create(1, 2, 3)))\n",
    "true\ntrue\n",
    "vector metatable is frozen and shared"
)

expectHelperOutput(
    "local v = vector.create(1, 2, 2)\n"
        .. "print(v.Magnitude)\n"
        .. "print(vector.create(2, 0, 0).Unit == vector.create(1, 0, 0))\n"
        .. "print(v:Dot(vector.create(5, 6, 7)))\n"
        .. "print(vector.create(0, 1, 0):Cross(vector.create(1, 0, 0)) == vector.create(0, 0, -1))\n"
        .. "print(pcall(function() return v:Dot() end))\n"
        .. "print(pcall(function() return v:Dot('a') end))\n",
    "3\ntrue\n31\ntrue\nfalse\tmissing argument #2 (vector expected)\n"
        .. "false\tinvalid argument #2 (vector expected, got string)\n",
    "pre-freeze vector helpers"
)

expectError("vector.create(1)", "case:1: missing argument #2 to 'create' (number expected)", "create arity")
expectError("vector.create(1, nil)", "case:1: invalid argument #2 to 'create' (number expected, got nil)", "create nil")
expectError(
    "vector.magnitude(1)",
    "case:1: invalid argument #1 to 'magnitude' (vector expected, got number)",
    "unary type"
)
expectError("vector.dot(vector.one)", "case:1: missing argument #2 to 'dot' (vector expected)", "dot arity")
expectError("vector.min()", "case:1: missing argument #1 to 'min' (vector expected)", "min arity")
expectError(
    "vector.clamp(vector.one, vector.create(1, 2, 3), vector.create(0, 2, 3))",
    "case:1: invalid argument #3 to 'clamp' (max.x must be greater than or equal to min.x)",
    "clamp order"
)
expectError(
    "vector.lerp(vector.zero, vector.one, vector.one)",
    "case:1: invalid argument #3 to 'lerp' (number expected, got vector)",
    "lerp factor"
)
expectError(
    "return vector.create(1, 2, 3) + 1",
    "case:1: attempt to perform arithmetic (add) on vector and number",
    "add number"
)
expectError(
    "return vector.create(1, 2, 3) % vector.create(1, 2, 3)",
    "case:1: attempt to perform arithmetic (mod) on vector",
    "mod vectors"
)
expectError(
    "return vector.create(1, 2, 3) * 'x'",
    "case:1: attempt to perform arithmetic (mul) on vector and string",
    "mul string"
)
expectError("return vector.create(1, 2, 3).zz", "case:1: attempt to index vector with 'zz'", "unknown member")
expectError(
    "return vector.create(1, 2, 3) < vector.create(1, 2, 3)",
    "case:1: attempt to compare vector < vector",
    "compare"
)
