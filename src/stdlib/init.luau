local errors = require("./errors")

local stdlib = {}

local function toInteger(value: any): number?
    local number = tonumber(value)
    if number == nil then
        return nil
    end
    if number >= 0 then
        return math.floor(number)
    end
    return math.ceil(number)
end

function stdlib.create(adapter: any): { [string]: any }
    local function printCallback(_vm: any, args: any): { any }
        local parts = table.create(args.n)
        for index = 1, args.n do
            parts[index] = tostring(args[index])
        end
        adapter.output.write(table.concat(parts, "\t") .. "\n")
        return { n = 0 }
    end

    local function selectCallback(vm: any, args: any): { any }
        local index = args[1]
        if type(index) == "string" and index:sub(1, 1) == "#" then
            return table.pack(args.n - 1)
        end
        if args.n < 1 then
            vm.raiseLibrary(errors.missingArgumentExpected(1, "select", "number"))
        end
        local number = toInteger(index)
        if number == nil then
            vm.raiseLibrary(errors.invalidArgumentType(1, "select", "number", type(index)))
        end
        local position = number
        if position < 0 then
            position = args.n + position
        elseif position > args.n then
            position = args.n
        end
        if position < 1 then
            vm.raiseLibrary(errors.invalidArgument(1, "select", "index out of range"))
        end
        local results = { n = args.n - position }
        for offset = 1, results.n do
            results[offset] = args[position + offset]
        end
        return results
    end

    local function errorCallback(vm: any, args: any): { any }
        local level = 1
        if args[2] ~= nil then
            level = toInteger(args[2])
            if level == nil then
                vm.raiseLibrary(errors.invalidArgumentType(2, "error", "number", type(args[2])))
            end
        end
        vm.raiseError(args[1], level)
    end

    local function assertCallback(vm: any, args: any): { any }
        if args.n < 1 then
            vm.raiseLibrary(errors.missingArgument(1))
        end
        if args[1] == nil or args[1] == false then
            local message = args[2]
            if message == nil then
                vm.raiseLibrary(errors.assertionFailed())
            end
            if type(message) ~= "string" and type(message) ~= "number" then
                vm.raiseLibrary(errors.invalidArgumentType(2, "assert", "string", type(message)))
            end
            vm.raiseLibrary(tostring(message))
        end
        return table.pack(table.unpack(args, 1, args.n))
    end

    local function pcallCallback(vm: any, args: any): { any }
        if args.n < 1 then
            vm.raiseLibrary(errors.missingArgument(1))
        end
        local targetArgs = { n = args.n - 1 }
        for index = 2, args.n do
            targetArgs[index - 1] = args[index]
        end
        return vm.protectedCall("pcall", args[1], targetArgs)
    end

    local function xpcallCallback(vm: any, args: any): { any }
        if args.n < 2 then
            vm.raiseLibrary(errors.missingArgumentExpected(2, "xpcall", "function"))
        end
        if type(args[2]) ~= "function" then
            vm.raiseLibrary(errors.invalidArgumentType(2, "xpcall", "function", type(args[2])))
        end
        local targetArgs = { n = args.n - 2 }
        for index = 3, args.n do
            targetArgs[index - 2] = args[index]
        end
        return vm.protectedCall("xpcall", args[1], targetArgs, args[2])
    end

    return {
        print = printCallback,
        select = selectCallback,
        error = errorCallback,
        assert = assertCallback,
        pcall = pcallCallback,
        xpcall = xpcallCallback,
    }
end

return stdlib
