-- The vector library over the host primitive floor, its members builtins beside two constant vectors.
local errors = require("../errors")

local vectorlib = {}

function vectorlib.create(adapter: any): any
    local host = adapter.vector

    local function checkVector(vm: any, args: any, index: number, name: string): any
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "vector"))
        end
        local value = args[index]
        if type(value) ~= "vector" then
            vm.raiseLibrary(errors.invalidArgumentType(index, name, "vector", vm.typeName(value)))
        end
        return value
    end

    local function checkNumber(vm: any, args: any, index: number, name: string): number
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "number"))
        end
        local value = tonumber(args[index])
        if value == nil then
            vm.raiseLibrary(errors.invalidArgumentType(index, name, "number", vm.typeName(args[index])))
        end
        return value
    end

    local function createCallback(vm: any, args: any): { any }
        local x = checkNumber(vm, args, 1, "create")
        local y = checkNumber(vm, args, 2, "create")
        if args.n >= 3 then
            return { n = 1, [1] = host.create(x, y, checkNumber(vm, args, 3, "create")) }
        end
        return { n = 1, [1] = host.create(x, y) }
    end

    local function unary(name: string): any
        local target = host[name]
        return function(vm: any, args: any): { any }
            return { n = 1, [1] = target(checkVector(vm, args, 1, name)) }
        end
    end

    local function binary(name: string): any
        local target = host[name]
        return function(vm: any, args: any): { any }
            local first = checkVector(vm, args, 1, name)
            local second = checkVector(vm, args, 2, name)
            return { n = 1, [1] = target(first, second) }
        end
    end

    local function angleCallback(vm: any, args: any): { any }
        local first = checkVector(vm, args, 1, "angle")
        local second = checkVector(vm, args, 2, "angle")
        if args[3] == nil then
            return { n = 1, [1] = host.angle(first, second) }
        end
        return { n = 1, [1] = host.angle(first, second, checkVector(vm, args, 3, "angle")) }
    end

    local function clampCallback(vm: any, args: any): { any }
        local value = checkVector(vm, args, 1, "clamp")
        local minimum = checkVector(vm, args, 2, "clamp")
        local maximum = checkVector(vm, args, 3, "clamp")
        local function checkAxis(axis: string)
            if not (host.component(minimum, axis) <= host.component(maximum, axis)) then
                local detail = string.format("max.%s must be greater than or equal to min.%s", axis, axis)
                vm.raiseLibrary(errors.invalidArgument(3, "clamp", detail))
            end
        end
        checkAxis("x")
        checkAxis("y")
        checkAxis("z")
        return { n = 1, [1] = host.clamp(value, minimum, maximum) }
    end

    local function variadic(name: string): any
        local target = host[name]
        return function(vm: any, args: any): { any }
            local values = table.create(args.n)
            values[1] = checkVector(vm, args, 1, name)
            for index = 2, args.n do
                values[index] = checkVector(vm, args, index, name)
            end
            return { n = 1, [1] = target(table.unpack(values, 1, args.n)) }
        end
    end

    local function lerpCallback(vm: any, args: any): { any }
        local first = checkVector(vm, args, 1, "lerp")
        local second = checkVector(vm, args, 2, "lerp")
        return { n = 1, [1] = host.lerp(first, second, checkNumber(vm, args, 3, "lerp")) }
    end

    return {
        create = createCallback,
        magnitude = unary("magnitude"),
        normalize = unary("normalize"),
        cross = binary("cross"),
        dot = binary("dot"),
        angle = angleCallback,
        floor = unary("floor"),
        ceil = unary("ceil"),
        abs = unary("abs"),
        sign = unary("sign"),
        clamp = clampCallback,
        max = variadic("max"),
        min = variadic("min"),
        lerp = lerpCallback,
        zero = host.zero,
        one = host.one,
    }
end

return vectorlib
