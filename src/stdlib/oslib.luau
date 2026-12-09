-- The os library over the host clock and C time floor.
local errors = require("../errors")

local oslib = {}

local FORMAT_SPECIFIERS = "aAbBcdHIjmMpSUwWxXyYzZ%"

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

-- Upstream validates the format specifiers only after the broken-down time exists, so a negative local time wins.
local function checkFormat(vm: any, format: string)
    local index = 1
    while index <= #format do
        if format:sub(index, index) == "%" and index < #format then
            if not FORMAT_SPECIFIERS:find(format:sub(index + 1, index + 1), 1, true) then
                vm.raiseLibrary(errors.invalidArgument(1, "date", "invalid conversion specifier"))
            end
            index += 2
        else
            index += 1
        end
    end
end

function oslib.create(adapter: any): any
    local host = adapter.os

    local function clockCallback(_vm: any, _args: any): { any }
        return { n = 1, [1] = host.clock() }
    end

    local function dateCallback(vm: any, args: any): { any }
        local format = "%c"
        if args[1] ~= nil then
            local value = args[1]
            if type(value) == "string" then
                format = value
            elseif type(value) == "number" then
                format = adapter.number.tostring(value)
            else
                vm.raiseLibrary(errors.invalidArgumentType(1, "date", "string", vm.typeName(value)))
            end
        end
        local time = nil
        if args[2] ~= nil then
            time = checkNumber(vm, args, 2, "date")
        end
        local utc = format:sub(1, 1) == "!"
        if not utc and time ~= nil and time < 0 then
            return { n = 1, [1] = nil }
        end
        if format ~= "*t" and format ~= "!*t" then
            checkFormat(vm, if utc then format:sub(2) else format)
        end
        local result
        if time == nil then
            result = host.date(format)
        else
            result = host.date(format, time)
        end
        return { n = 1, [1] = result }
    end

    local function timeCallback(vm: any, args: any): { any }
        local value = args[1]
        if value == nil then
            return { n = 1, [1] = host.time() }
        end
        if type(value) ~= "table" then
            vm.raiseLibrary(errors.invalidArgumentType(1, "time", "table", vm.typeName(value)))
        end
        local function field(name: string, default: number): any
            local raw = adapter.raw.get(value, name)
            if tonumber(raw) ~= nil then
                return raw
            end
            if default < 0 then
                vm.raiseLibrary(string.format("field '%s' missing in date table", name))
            end
            return default
        end
        local dateTable = {
            sec = field("sec", 0),
            min = field("min", 0),
            hour = field("hour", 12),
            day = field("day", -1),
            month = field("month", -1),
            year = field("year", -1),
        }
        local isdst = adapter.raw.get(value, "isdst")
        if isdst ~= nil then
            dateTable.isdst = isdst
        end
        return { n = 1, [1] = host.time(dateTable) }
    end

    local function difftimeCallback(vm: any, args: any): { any }
        local first = checkNumber(vm, args, 1, "difftime")
        if args[2] == nil then
            return { n = 1, [1] = host.difftime(first) }
        end
        return { n = 1, [1] = host.difftime(first, checkNumber(vm, args, 2, "difftime")) }
    end

    return {
        clock = clockCallback,
        date = dateCallback,
        difftime = difftimeCallback,
        time = timeCallback,
    }
end

return oslib
