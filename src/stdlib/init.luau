local bitlib = require("./stdlib/bitlib")
local bufferlib = require("./stdlib/bufferlib")
local environments = require("./sandbox/environments")
local errors = require("./errors")
local mathlib = require("./stdlib/mathlib")
local oslib = require("./stdlib/oslib")
local packEngine = require("./stdlib/pack")
local patternEngine = require("./stdlib/pattern")
local utf8lib = require("./stdlib/utf8lib")
local vectorlib = require("./stdlib/vectorlib")

local stdlib = {}

local MAX_TABLE_SIZE = 67108864
local MAX_UNPACK_RESULTS = 8000
local INT_MAX = 2147483647
local MAX_STRING_SIZE = 1073741824
local MAX_CSTACK = 8000
local FORMAT_FLAGS = "-+ #0"
local INT_MIN = -2147483648

local function toInteger(value: any): number?
    local number = tonumber(value)
    if number == nil then
        return nil
    end
    if number ~= number then
        return INT_MIN
    end
    if number >= 0 then
        number = math.floor(number)
    else
        number = math.ceil(number)
    end
    -- luaL_checkinteger truncates toward zero first, then an out-of-range C int becomes INT_MIN.
    if number < INT_MIN or number > INT_MAX then
        return INT_MIN
    end
    return number
end

function stdlib.create(state: any): ({ [string]: any }, { { name: string, value: any } })
    local adapter = state.adapter
    local raw = adapter.raw

    local function checkAny(vm: any, args: any, index: number)
        if args.n < index then
            vm.raiseLibrary(errors.missingArgument(index))
        end
    end

    local function checkTable(vm: any, args: any, index: number, name: string): any
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "table"))
        end
        local value = args[index]
        if type(value) ~= "table" then
            vm.raiseLibrary(errors.invalidArgumentType(index, name, "table", vm.typeName(value)))
        end
        return value
    end

    local function checkFunction(vm: any, args: any, index: number, name: string): any
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "function"))
        end
        local value = args[index]
        if type(value) ~= "function" then
            vm.raiseLibrary(errors.invalidArgumentType(index, name, "function", vm.typeName(value)))
        end
        return value
    end

    local function checkThread(vm: any, args: any, index: number, name: string): any
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "thread"))
        end
        local value = args[index]
        if type(value) ~= "thread" then
            vm.raiseLibrary(errors.invalidArgumentType(index, name, "thread", vm.typeName(value)))
        end
        local record = state.threads[value]
        if record == nil then
            vm.raiseLibrary(errors.invalidArgument(index, name, "thread is not from this state"))
        end
        return record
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

    local function checkInteger(vm: any, args: any, index: number, name: string): number
        return toInteger(checkNumber(vm, args, index, name))
    end

    local function optInteger(vm: any, args: any, index: number, name: string, default: number): number
        if args.n < index or args[index] == nil then
            return default
        end
        return checkInteger(vm, args, index, name)
    end

    local function checkString(vm: any, args: any, index: number, name: string): string
        if args.n < index then
            vm.raiseLibrary(errors.missingArgumentExpected(index, name, "string"))
        end
        local value = args[index]
        if type(value) == "string" then
            return value
        end
        if type(value) == "number" then
            return adapter.number.tostring(value)
        end
        vm.raiseLibrary(errors.invalidArgumentType(index, name, "string", vm.typeName(value)))
    end

    local function rawSet(vm: any, target: any, key: any, value: any)
        if raw.isfrozen(target) then
            vm.raiseUnlocated(errors.readonlyTable())
        end
        if key == nil then
            vm.raiseUnlocated(errors.tableIndexNil())
        end
        if type(key) == "number" and key ~= key then
            vm.raiseUnlocated(errors.tableIndexNaN())
        end
        raw.set(target, key, value)
    end

    local function toText(vm: any, value: any): string
        local tm = vm.getMetamethod(value, "__tostring")
        if tm ~= nil then
            local results = vm.call(tm, { n = 1, [1] = value })
            local text = results[1]
            if type(text) == "string" then
                return text
            end
            if type(text) == "number" then
                return adapter.number.tostring(text)
            end
            vm.raiseLibrary(errors.tostringReturn())
        end
        local kind = type(value)
        if kind == "nil" then
            return "nil"
        elseif kind == "string" then
            return value
        elseif kind == "boolean" then
            return if value then "true" else "false"
        end
        return adapter.number.tostring(value)
    end

    local function printCallback(vm: any, args: any): { any }
        local parts = table.create(args.n)
        for index = 1, args.n do
            parts[index] = toText(vm, args[index])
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
            vm.raiseLibrary(errors.invalidArgumentType(1, "select", "number", vm.typeName(index)))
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
                vm.raiseLibrary(errors.invalidArgumentType(2, "error", "number", vm.typeName(args[2])))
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
                vm.raiseLibrary(errors.invalidArgumentType(2, "assert", "string", vm.typeName(message)))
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
            vm.raiseLibrary(errors.invalidArgumentType(2, "xpcall", "function", vm.typeName(args[2])))
        end
        local targetArgs = { n = args.n - 2 }
        for index = 3, args.n do
            targetArgs[index - 2] = args[index]
        end
        return vm.protectedCall("xpcall", args[1], targetArgs, args[2])
    end

    local function nextCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "next")
        local ok, key, value = pcall(raw.next, target, args[2])
        if not ok then
            vm.raiseUnlocated(errors.invalidKeyToNext())
        end
        if key == nil then
            return { n = 1 }
        end
        return { n = 2, [1] = key, [2] = value }
    end

    local function inextCallback(vm: any, args: any): { any }
        local index
        if args.n < 2 then
            vm.raiseLibrary(errors.missingArgumentExpectedUnnamed(2, "number"))
        else
            index = toInteger(args[2])
            if index == nil then
                vm.raiseLibrary(errors.invalidArgumentTypeUnnamed(2, "number", vm.typeName(args[2])))
            end
        end
        if args.n < 1 then
            vm.raiseLibrary(errors.missingArgumentExpectedUnnamed(1, "table"))
        end
        local target = args[1]
        if type(target) ~= "table" then
            vm.raiseLibrary(errors.invalidArgumentTypeUnnamed(1, "table", vm.typeName(target)))
        end
        index += 1
        local value = raw.get(target, index)
        if value == nil then
            return { n = 0 }
        end
        return { n = 2, [1] = index, [2] = value }
    end

    local function pairsCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "pairs")
        return { n = 3, [1] = nextCallback, [2] = target, [3] = nil }
    end

    local function ipairsCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "ipairs")
        return { n = 3, [1] = inextCallback, [2] = target, [3] = 0 }
    end

    local function rawgetCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "rawget")
        checkAny(vm, args, 2)
        return { n = 1, [1] = raw.get(target, args[2]) }
    end

    local function rawsetCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "rawset")
        checkAny(vm, args, 2)
        checkAny(vm, args, 3)
        rawSet(vm, target, args[2], args[3])
        return { n = 1, [1] = target }
    end

    local function rawlenCallback(vm: any, args: any): { any }
        local value = args[1]
        local kind = type(value)
        if kind == "table" then
            return { n = 1, [1] = raw.len(value) }
        end
        if kind == "string" then
            return { n = 1, [1] = #value }
        end
        vm.raiseLibrary(errors.invalidArgument(1, "rawlen", "table or string expected"))
    end

    local function rawequalCallback(vm: any, args: any): { any }
        checkAny(vm, args, 1)
        checkAny(vm, args, 2)
        return { n = 1, [1] = rawequal(args[1], args[2]) }
    end

    local function tostringCallback(vm: any, args: any): { any }
        checkAny(vm, args, 1)
        return { n = 1, [1] = toText(vm, args[1]) }
    end

    local function getmetatableCallback(vm: any, args: any): { any }
        checkAny(vm, args, 1)
        return { n = 1, [1] = vm.mirror:getMetatable(args[1]) }
    end

    local function setmetatableCallback(vm: any, args: any): { any }
        if args.n < 1 then
            vm.raiseLibrary(errors.missingArgumentExpected(1, "setmetatable", "table"))
        end
        local target = args[1]
        if type(target) ~= "table" then
            vm.raiseLibrary(errors.invalidArgumentType(1, "setmetatable", "table", vm.typeName(target)))
        end
        if args.n < 2 then
            vm.raiseLibrary(errors.missingArgumentExpected(2, "setmetatable", "nil or table"))
        end
        local metatable = args[2]
        if metatable ~= nil and type(metatable) ~= "table" then
            vm.raiseLibrary(errors.invalidArgumentType(2, "setmetatable", "nil or table", vm.typeName(metatable)))
        end
        local current = vm.mirror:rawMetatable(target)
        if current ~= nil and raw.get(current, "__metatable") ~= nil then
            vm.raiseLibrary(errors.metatableProtected())
        end
        vm.mirror:setMetatable(target, metatable)
        return { n = 1, [1] = target }
    end

    local function newproxyCallback(vm: any, args: any): { any }
        local flag = args[1]
        if flag ~= nil and type(flag) ~= "boolean" then
            vm.raiseLibrary(errors.invalidArgumentType(1, "newproxy", "nil or boolean", vm.typeName(flag)))
        end
        return { n = 1, [1] = vm.mirror:newProxy(flag == true) }
    end

    local function frameEnvironment(context: any, frame: any): any
        if frame.kind == "lua" then
            local metadata = context.closures[frame.closure]
            if metadata ~= nil and metadata.environment ~= nil then
                return metadata.environment
            end
        end
        return context.environment
    end

    local function frameAtLevel(context: any, level: number, name: string): any
        local frame = context.frames[#context.frames - level]
        if frame == nil then
            context.raiseLibrary(errors.invalidArgument(1, name, "invalid level"))
        end
        return frame
    end

    local function getfenvCallback(context: any, args: any): { any }
        local target = args[1]
        local environment
        if type(target) == "function" then
            local metadata = context.closures[target]
            environment = context.environment
            if metadata ~= nil and metadata.environment ~= nil then
                environment = metadata.environment
            end
        else
            local level = 1
            if target ~= nil then
                level = checkInteger(context, args, 1, "getfenv")
                if level < 0 then
                    context.raiseLibrary(errors.invalidArgument(1, "getfenv", "level must be non-negative"))
                end
            end
            environment = frameEnvironment(context, frameAtLevel(context, level, "getfenv"))
        end
        environments.markUnsafe(environment)
        return { n = 1, [1] = environment }
    end

    local function setfenvCallback(context: any, args: any): { any }
        local target = checkTable(context, args, 2, "setfenv")
        local first = args[1]
        local fn
        local threadForm = false
        if type(first) == "function" then
            fn = first
        else
            local level = checkInteger(context, args, 1, "setfenv")
            if level < 0 then
                context.raiseLibrary(errors.invalidArgument(1, "setfenv", "level must be non-negative"))
            end
            fn = frameAtLevel(context, level, "setfenv").closure
            threadForm = tonumber(first) == 0
        end
        if threadForm then
            context.environment = target
            environments.markUnsafe(target)
            return { n = 0 }
        end
        local metadata = context.closures[fn]
        if metadata == nil then
            context.raiseLibrary(errors.cannotChangeEnvironment())
        end
        metadata.environment = target
        environments.markUnsafe(target)
        return { n = 1, [1] = fn }
    end

    local function loadstringCallback(context: any, args: any): { any }
        local source = checkString(context, args, 1, "loadstring")
        local chunkName = nil
        if args[2] ~= nil then
            chunkName = checkString(context, args, 2, "loadstring")
        end
        local fn, message = context.vm.loadString(context, source, chunkName)
        if fn == nil then
            return { n = 2, [1] = nil, [2] = message }
        end
        return { n = 1, [1] = fn }
    end

    local function typeCallback(vm: any, args: any): { any }
        checkAny(vm, args, 1)
        return { n = 1, [1] = type(args[1]) }
    end

    local function typeofCallback(vm: any, args: any): { any }
        checkAny(vm, args, 1)
        return { n = 1, [1] = vm.typeName(args[1]) }
    end

    local function stringFindCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "find")
        local patternText = checkString(vm, args, 2, "find")
        local init = optInteger(vm, args, 3, "find", 1)
        return patternEngine.find(vm, subject, patternText, init, args[4] ~= nil and args[4] ~= false)
    end

    local function stringMatchCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "match")
        local patternText = checkString(vm, args, 2, "match")
        local init = optInteger(vm, args, 3, "match", 1)
        return patternEngine.match(vm, subject, patternText, init)
    end

    local function stringGmatchCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "gmatch")
        local patternText = checkString(vm, args, 2, "gmatch")
        local iterator = patternEngine.gmatch(subject, patternText)
        state.builtinNames[iterator] = ""
        return { n = 1, [1] = iterator }
    end

    local function stringGsubCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "gsub")
        local patternText = checkString(vm, args, 2, "gsub")
        local replacement = args[3]
        local max = optInteger(vm, args, 4, "gsub", #subject + 1)
        if args.n < 3 then
            vm.raiseLibrary(errors.missingArgumentExpected(3, "gsub", "string/function/table"))
        end
        local kind = type(replacement)
        if kind ~= "number" and kind ~= "string" and kind ~= "function" and kind ~= "table" then
            vm.raiseLibrary(errors.invalidArgumentType(3, "gsub", "string/function/table", vm.typeName(replacement)))
        end
        return patternEngine.gsub(vm, subject, patternText, replacement, max)
    end

    local function stringLenCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "len")
        return { n = 1, [1] = adapter.string.len(subject) }
    end

    local function stringSubCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "sub")
        local first = checkInteger(vm, args, 2, "sub")
        local last = optInteger(vm, args, 3, "sub", -1)
        return { n = 1, [1] = adapter.string.sub(subject, first, last) }
    end

    local function stringReverseCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "reverse")
        return { n = 1, [1] = adapter.string.reverse(subject) }
    end

    local function stringLowerCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "lower")
        return { n = 1, [1] = adapter.string.lower(subject) }
    end

    local function stringUpperCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "upper")
        return { n = 1, [1] = adapter.string.upper(subject) }
    end

    local function stringRepCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "rep")
        local count = checkInteger(vm, args, 2, "rep")
        if count <= 0 then
            return { n = 1, [1] = "" }
        end
        if #subject > math.floor(MAX_STRING_SIZE / count) then
            vm.raiseLibrary("resulting string too large")
        end
        return { n = 1, [1] = adapter.string.rep(subject, count) }
    end

    local function stringByteCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "byte")
        local length = #subject
        local first = optInteger(vm, args, 2, "byte", 1)
        if first < 0 then
            first += length + 1
        end
        local last = first
        if args[3] ~= nil then
            last = checkInteger(vm, args, 3, "byte")
            if last < 0 then
                last += length + 1
            end
        end
        if first <= 0 then
            first = 1
        end
        if last > length then
            last = length
        end
        if first > last then
            return { n = 0 }
        end
        local count = last - first + 1
        if count > MAX_CSTACK or count + args.n > MAX_CSTACK then
            vm.raiseLibrary("stack overflow (string slice too long)")
        end
        return table.pack(adapter.string.byte(subject, first, last))
    end

    local function stringCharCallback(vm: any, args: any): { any }
        for index = 1, args.n do
            local value = checkInteger(vm, args, index, "char")
            if value < 0 or value > 255 then
                vm.raiseLibrary(errors.invalidArgument(index, "char", "invalid value"))
            end
        end
        local pieces = {}
        for index = 1, args.n, 4096 do
            pieces[#pieces + 1] = adapter.string.char(table.unpack(args, index, math.min(index + 4095, args.n)))
        end
        return { n = 1, [1] = table.concat(pieces) }
    end

    local function checkFormatNumber(vm: any, args: any, index: number)
        if tonumber(args[index]) == nil then
            vm.raiseLibrary(errors.invalidArgumentType(index, "format", "number", vm.typeName(args[index])))
        end
    end

    local function checkFormatString(vm: any, args: any, index: number)
        local value = args[index]
        if type(value) ~= "string" and tonumber(value) == nil then
            vm.raiseLibrary(errors.invalidArgumentType(index, "format", "string", vm.typeName(value)))
        end
    end

    -- Format values cross the host through table.unpack, so about 8000 arguments hit the host stack check. Upgrade when a case needs more.
    local function formatCallback(vm: any, args: any): { any }
        if args.n < 1 then
            vm.raiseLibrary(errors.missingArgumentExpected(1, "format", "string"))
        end
        local formatText = checkString(vm, args, 1, "format")
        local values = { n = args.n, [1] = formatText }
        for index = 2, args.n do
            values[index] = args[index]
        end
        local output = {}
        local length = #formatText
        local position = 1
        local argument = 2
        while position <= length do
            local percent = formatText:find("%", position, true)
            if percent == nil then
                output[#output + 1] = formatText:sub(position)
                break
            end
            if percent > position then
                output[#output + 1] = formatText:sub(position, percent - 1)
            end
            position = percent + 1
            if position > length then
                if argument > args.n then
                    vm.raiseLibrary(errors.missingArgument(argument))
                end
                vm.raiseLibrary("invalid option '%")
            end
            local indicator = formatText:sub(position, position)
            if indicator == "%" then
                output[#output + 1] = "%%"
                position += 1
            else
                if argument > args.n then
                    vm.raiseLibrary(errors.missingArgument(argument))
                end
                if indicator == "*" then
                    values[argument] = toText(vm, args[argument])
                    output[#output + 1] = "%s"
                    argument += 1
                    position += 1
                else
                    local flags = 0
                    while position <= length and FORMAT_FLAGS:find(formatText:sub(position, position), 1, true) do
                        flags += 1
                        position += 1
                    end
                    if flags >= 6 then
                        vm.raiseLibrary("invalid format (repeated flags)")
                    end
                    local digits = 0
                    while digits < 2 and position <= length and formatText:sub(position, position):match("%d") do
                        digits += 1
                        position += 1
                    end
                    if position <= length and formatText:sub(position, position):match("%d") then
                        vm.raiseLibrary("invalid format (width or precision too long)")
                    end
                    if position <= length and formatText:sub(position, position) == "." then
                        position += 1
                        digits = 0
                        while digits < 2 and position <= length and formatText:sub(position, position):match("%d") do
                            digits += 1
                            position += 1
                        end
                        if position <= length and formatText:sub(position, position):match("%d") then
                            vm.raiseLibrary("invalid format (width or precision too long)")
                        end
                    end
                    if position > length then
                        vm.raiseLibrary("invalid option '%")
                    end
                    indicator = formatText:sub(position, position)
                    if indicator == "*" then
                        vm.raiseLibrary("'%*' does not take a form")
                    elseif
                        indicator == "c"
                        or indicator == "d"
                        or indicator == "i"
                        or indicator == "o"
                        or indicator == "u"
                        or indicator == "x"
                        or indicator == "X"
                        or indicator == "e"
                        or indicator == "E"
                        or indicator == "f"
                        or indicator == "g"
                        or indicator == "G"
                    then
                        checkFormatNumber(vm, args, argument)
                    elseif indicator == "q" or indicator == "s" then
                        checkFormatString(vm, args, argument)
                    else
                        if indicator == "\0" then
                            vm.raiseLibrary("invalid option '%")
                        end
                        vm.raiseLibrary(string.format("invalid option '%%%s' to 'format'", indicator))
                    end
                    output[#output + 1] = formatText:sub(percent, position)
                    argument += 1
                    position += 1
                end
            end
        end
        -- Numeric output comes from the host snprintf, so ties and out-of-range casts follow the host C runtime. Upgrade if the host drifts from the oracle.
        return { n = 1, [1] = adapter.format.format(table.unpack(values, 1, values.n)) }
    end

    local function stringSplitCallback(vm: any, args: any): { any }
        local subject = checkString(vm, args, 1, "split")
        local separator = ","
        if args[2] ~= nil then
            separator = checkString(vm, args, 2, "split")
        end
        local parts = {}
        local length = #subject
        local separatorLength = #separator
        local spanStart = 1
        local index = if separatorLength == 0 then 2 else 1
        while index <= length - separatorLength + 1 do
            if adapter.string.sub(subject, index, index + separatorLength - 1) == separator then
                parts[#parts + 1] = adapter.string.sub(subject, spanStart, index - 1)
                spanStart = index + separatorLength
                index += math.max(separatorLength, 1)
            else
                index += 1
            end
        end
        if separatorLength > 0 then
            parts[#parts + 1] = adapter.string.sub(subject, spanStart, length)
        end
        return { n = 1, [1] = parts }
    end

    local stringLibrary = {
        byte = stringByteCallback,
        char = stringCharCallback,
        find = stringFindCallback,
        format = formatCallback,
        gmatch = stringGmatchCallback,
        gsub = stringGsubCallback,
        len = stringLenCallback,
        lower = stringLowerCallback,
        match = stringMatchCallback,
        pack = packEngine.pack,
        packsize = packEngine.packsize,
        rep = stringRepCallback,
        reverse = stringReverseCallback,
        split = stringSplitCallback,
        sub = stringSubCallback,
        unpack = packEngine.unpack,
        upper = stringUpperCallback,
    }

    local function tonumberCallback(vm: any, args: any): { any }
        local base = 10
        if args[2] ~= nil then
            base = toInteger(args[2])
            if base == nil then
                vm.raiseLibrary(errors.invalidArgumentType(2, "tonumber", "number", vm.typeName(args[2])))
            end
        end
        if base == 10 then
            local converted = adapter.number.tonumber(args[1])
            if converted ~= nil then
                return { n = 1, [1] = converted }
            end
            if args.n < 1 then
                vm.raiseLibrary(errors.missingArgument(1))
            end
            return { n = 1, [1] = nil }
        end
        local text = checkString(vm, args, 1, "tonumber")
        if base < 2 or base > 36 then
            vm.raiseLibrary(errors.invalidArgument(2, "tonumber", "base out of range"))
        end
        return { n = 1, [1] = adapter.number.tonumber(text, base) }
    end

    local function concatCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "concat")
        local separator = ""
        if args[2] ~= nil then
            separator = checkString(vm, args, 2, "concat")
        end
        local first = optInteger(vm, args, 3, "concat", 1)
        local last = optInteger(vm, args, 4, "concat", raw.len(target))
        local parts = {}
        local position = 0
        for index = first, last do
            local value = raw.get(target, index)
            local text
            if type(value) == "string" then
                text = value
            elseif type(value) == "number" then
                text = adapter.number.tostring(value)
            else
                vm.raiseLibrary(errors.concatValue(vm.typeName(value), index))
            end
            if index > first then
                position += 1
                parts[position] = separator
            end
            position += 1
            parts[position] = text
        end
        return { n = 1, [1] = table.concat(parts) }
    end

    local function insertCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "insert")
        local count = raw.len(target)
        local position
        if args.n == 2 then
            position = count + 1
        elseif args.n == 3 then
            position = checkInteger(vm, args, 2, "insert")
            if 1 <= position and position <= count then
                for index = count, position, -1 do
                    rawSet(vm, target, index + 1, raw.get(target, index))
                end
            end
        else
            vm.raiseLibrary(errors.wrongArgumentCount("insert"))
        end
        rawSet(vm, target, position, args[args.n])
        return { n = 0 }
    end

    local function removeCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "remove")
        local count = raw.len(target)
        local position = optInteger(vm, args, 2, "remove", count)
        if not (1 <= position and position <= count) then
            return { n = 0 }
        end
        local value = raw.get(target, position)
        for index = position, count - 1 do
            rawSet(vm, target, index, raw.get(target, index + 1))
        end
        rawSet(vm, target, count, nil)
        return { n = 1, [1] = value }
    end

    local function moveCallback(vm: any, args: any): { any }
        local source = checkTable(vm, args, 1, "move")
        local first = checkInteger(vm, args, 2, "move")
        local last = checkInteger(vm, args, 3, "move")
        local targetStart = checkInteger(vm, args, 4, "move")
        local destination
        if args[5] ~= nil then
            destination = checkTable(vm, args, 5, "move")
        else
            destination = source
        end
        if last >= first then
            if first <= 0 and last >= INT_MAX + first then
                vm.raiseLibrary(errors.invalidArgument(3, "move", "too many elements to move"))
            end
            local count = last - first + 1
            if targetStart > INT_MAX - count + 1 then
                vm.raiseLibrary(errors.invalidArgument(4, "move", "destination wrap around"))
            end
            if raw.isfrozen(destination) then
                vm.raiseUnlocated(errors.readonlyTable())
            end
            local targetLast = targetStart + count - 1
            -- The destination array grows only when the target start is inside its array part; rawlen is our visible lower bound.
            if targetStart > 0 and targetStart - 1 <= raw.len(destination) and targetLast > MAX_TABLE_SIZE then
                vm.raiseUnlocated(errors.tableOverflow())
            end

            local keys = {}
            local values = {}
            local moved = 0
            local key = nil
            while true do
                key = raw.next(source, key)
                if key == nil then
                    break
                end
                if type(key) == "number" and key >= first and key <= last and key % 1 == 0 then
                    moved += 1
                    keys[moved] = key
                    values[moved] = raw.get(source, key)
                end
            end

            local cleared = {}
            local clearCount = 0
            key = nil
            while true do
                key = raw.next(destination, key)
                if key == nil then
                    break
                end
                if type(key) == "number" and key >= targetStart and key <= targetLast and key % 1 == 0 then
                    clearCount += 1
                    cleared[clearCount] = key
                end
            end
            for index = 1, clearCount do
                raw.set(destination, cleared[index], nil)
            end
            for index = 1, moved do
                raw.set(destination, targetStart + keys[index] - first, values[index])
            end
        end
        return { n = 1, [1] = destination }
    end

    local function sortCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "sort")
        local count = raw.len(target)
        if raw.isfrozen(target) then
            vm.raiseUnlocated(errors.readonlyTable())
        end
        local comparator = nil
        if args[2] ~= nil then
            comparator = checkFunction(vm, args, 2, "sort")
        end
        if count > 1 then
            local compareArgs = { n = 2 }
            local function less(i: number, j: number): boolean
                local left = raw.get(target, i)
                local right = raw.get(target, j)
                local result
                if comparator == nil then
                    result = vm.lessThan(left, right)
                else
                    compareArgs[1] = left
                    compareArgs[2] = right
                    local value = vm.call(comparator, compareArgs)[1]
                    result = value ~= nil and value ~= false
                end
                -- shortcut: host tables expose no array capacity, so length growth stands in for upstream's sizearray growth; in-range writes stay allowed.
                if raw.len(target) > count then
                    vm.raiseLibrary(errors.tableModifiedDuringSort())
                end
                return result
            end
            local function swap(i: number, j: number)
                -- shortcut: array writes bypass the readonly guard like upstream, but the host still rejects a table frozen mid-sort.
                local temp = raw.get(target, i)
                raw.set(target, i, raw.get(target, j))
                raw.set(target, j, temp)
            end
            local function siftHeap(l: number, u: number, root: number)
                local heapCount = u - l + 1
                while root * 2 + 2 < heapCount do
                    local left = root * 2 + 1
                    local right = root * 2 + 2
                    local nextRoot = root
                    if less(l + nextRoot, l + left) then
                        nextRoot = left
                    end
                    if less(l + nextRoot, l + right) then
                        nextRoot = right
                    end
                    if nextRoot == root then
                        break
                    end
                    swap(l + root, l + nextRoot)
                    root = nextRoot
                end
                local lastLeft = root * 2 + 1
                if lastLeft == heapCount - 1 and less(l + root, l + lastLeft) then
                    swap(l + root, l + lastLeft)
                end
            end
            local function heapSort(l: number, u: number)
                local heapCount = u - l + 1
                for root = math.floor(heapCount / 2) - 1, 0, -1 do
                    siftHeap(l, u, root)
                end
                for index = heapCount - 1, 1, -1 do
                    swap(l, l + index)
                    siftHeap(l, l + index - 1, 0)
                end
            end
            local sortRec
            sortRec = function(l: number, u: number, limit: number)
                while l < u do
                    if limit == 0 then
                        heapSort(l, u)
                        return
                    end
                    if less(u, l) then
                        swap(u, l)
                    end
                    if u - l == 1 then
                        break
                    end
                    local middle = l + math.floor((u - l) / 2)
                    if less(middle, l) then
                        swap(middle, l)
                    elseif less(u, middle) then
                        swap(middle, u)
                    end
                    if u - l == 2 then
                        break
                    end
                    local pivot = u - 1
                    swap(middle, pivot)
                    local i = l
                    local j = pivot
                    while true do
                        while true do
                            i += 1
                            if not less(i, pivot) then
                                break
                            end
                            if i >= u then
                                vm.raiseLibrary(errors.invalidOrderFunction())
                            end
                        end
                        while true do
                            j -= 1
                            if not less(pivot, j) then
                                break
                            end
                            if j <= l then
                                vm.raiseLibrary(errors.invalidOrderFunction())
                            end
                        end
                        if j < i then
                            break
                        end
                        swap(i, j)
                    end
                    swap(pivot, i)
                    limit = math.floor(limit / 2) + math.floor(limit / 4)
                    if i - l < u - i then
                        sortRec(l, i - 1, limit)
                        l = i + 1
                    else
                        sortRec(i + 1, u, limit)
                        u = i - 1
                    end
                end
            end
            sortRec(1, count, count)
        end
        return { n = 0 }
    end

    local function findCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "find")
        checkAny(vm, args, 2)
        local start = optInteger(vm, args, 3, "find", 1)
        if start < 1 then
            vm.raiseLibrary(errors.invalidArgument(3, "find", "index out of range"))
        end
        local value = args[2]
        local index = start
        while true do
            local candidate = raw.get(target, index)
            if candidate == nil then
                break
            end
            if candidate == value then
                return { n = 1, [1] = index }
            end
            index += 1
        end
        return { n = 1 }
    end

    local function packCallback(_vm: any, args: any): { any }
        local result = raw.create(args.n)
        for index = 1, args.n do
            result[index] = args[index]
        end
        result.n = args.n
        return { n = 1, [1] = result }
    end

    local function unpackCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "unpack")
        local first = optInteger(vm, args, 2, "unpack", 1)
        local last = optInteger(vm, args, 3, "unpack", raw.len(target))
        if first > last then
            return { n = 0 }
        end
        local count = last - first + 1
        if count >= INT_MAX or args.n + count > MAX_UNPACK_RESULTS then
            vm.raiseLibrary(errors.tooManyUnpackResults())
        end
        local results = { n = count }
        for index = 1, count do
            results[index] = raw.get(target, first + index - 1)
        end
        return results
    end

    local function createCallback(vm: any, args: any): { any }
        local size = checkInteger(vm, args, 1, "create")
        if size < 0 then
            vm.raiseLibrary(errors.invalidArgument(1, "create", "size out of range"))
        end
        if size > MAX_TABLE_SIZE then
            vm.raiseUnlocated(errors.tableOverflow())
        end
        if args[2] == nil then
            return { n = 1, [1] = raw.create(size) }
        end
        return { n = 1, [1] = raw.create(size, args[2]) }
    end

    local function clearCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "clear")
        if raw.isfrozen(target) then
            vm.raiseUnlocated(errors.readonlyTable())
        end
        raw.clear(target)
        return { n = 0 }
    end

    local function freezeCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "freeze")
        if raw.isfrozen(target) then
            vm.raiseLibrary(errors.invalidArgument(1, "freeze", "table is already frozen"))
        end
        local metatable = vm.mirror:rawMetatable(target)
        if metatable ~= nil and raw.get(metatable, "__metatable") ~= nil then
            vm.raiseLibrary(errors.invalidArgument(1, "freeze", "table has a protected metatable"))
        end
        raw.freeze(target)
        return { n = 1, [1] = target }
    end

    local function isFrozenCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "isfrozen")
        return { n = 1, [1] = raw.isfrozen(target) }
    end

    local function cloneCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "clone")
        local metatable = vm.mirror:rawMetatable(target)
        if metatable ~= nil and raw.get(metatable, "__metatable") ~= nil then
            vm.raiseLibrary(errors.invalidArgument(1, "clone", "table has a protected metatable"))
        end
        local clone = vm.mirror:cloneTable(target)
        return { n = 1, [1] = clone }
    end

    local function getnCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "getn")
        return { n = 1, [1] = raw.len(target) }
    end

    local function maxnCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "maxn")
        local maximum = 0
        local key = nil
        while true do
            key = raw.next(target, key)
            if key == nil then
                break
            end
            if type(key) == "number" and key > maximum then
                maximum = key
            end
        end
        return { n = 1, [1] = maximum }
    end

    local function foreachCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "foreach")
        local callback = checkFunction(vm, args, 2, "foreach")
        local key = nil
        while true do
            local value
            key, value = raw.next(target, key)
            if key == nil then
                break
            end
            local results = vm.call(callback, { n = 2, [1] = key, [2] = value })
            if results[1] ~= nil then
                return { n = 1, [1] = results[1] }
            end
        end
        return { n = 0 }
    end

    local function foreachiCallback(vm: any, args: any): { any }
        local target = checkTable(vm, args, 1, "foreachi")
        local callback = checkFunction(vm, args, 2, "foreachi")
        local count = raw.len(target)
        for index = 1, count do
            local results = vm.call(callback, { n = 2, [1] = index, [2] = raw.get(target, index) })
            if results[1] ~= nil then
                return { n = 1, [1] = results[1] }
            end
        end
        return { n = 0 }
    end

    local tableLibrary = {
        concat = concatCallback,
        foreach = foreachCallback,
        foreachi = foreachiCallback,
        getn = getnCallback,
        maxn = maxnCallback,
        insert = insertCallback,
        remove = removeCallback,
        move = moveCallback,
        sort = sortCallback,
        find = findCallback,
        pack = packCallback,
        unpack = unpackCallback,
        create = createCallback,
        clear = clearCallback,
        freeze = freezeCallback,
        isfrozen = isFrozenCallback,
        clone = cloneCallback,
    }

    local coroutineLibrary = {}

    function coroutineLibrary.create(vm: any, args: any): { any }
        local fn = checkFunction(vm, args, 1, "create")
        return { n = 1, [1] = state.coroutine.create(vm, fn).value }
    end

    function coroutineLibrary.resume(vm: any, args: any): { any }
        local record = checkThread(vm, args, 1, "resume")
        local targetArgs = { n = args.n - 1 }
        for index = 2, args.n do
            targetArgs[index - 1] = args[index]
        end
        return state.coroutine.resume(vm, record, targetArgs, false)
    end

    function coroutineLibrary.wrap(vm: any, args: any): { any }
        local fn = checkFunction(vm, args, 1, "wrap")
        local record = state.coroutine.create(vm, fn)
        local wrapper = function(context: any, wrapperArgs: any): any
            return state.coroutine.resume(context, record, wrapperArgs, true)
        end
        -- The wrapper is a C-like function: it takes the calling context plus a packed argument table.
        state.builtinNames[wrapper] = ""
        return { n = 1, [1] = wrapper }
    end

    function coroutineLibrary.yield(vm: any, args: any): { any }
        return state.coroutine.yield(vm, args)
    end

    function coroutineLibrary.status(vm: any, args: any): { any }
        local record = checkThread(vm, args, 1, "status")
        return { n = 1, [1] = state.coroutine.status(vm, record) }
    end

    function coroutineLibrary.running(vm: any): { any }
        return { n = 1, [1] = state.coroutine.running(vm) }
    end

    function coroutineLibrary.isyieldable(vm: any): { any }
        return { n = 1, [1] = state.coroutine.isyieldable(vm) }
    end

    function coroutineLibrary.close(vm: any, args: any): { any }
        local record = checkThread(vm, args, 1, "close")
        return state.coroutine.close(vm, record)
    end

    function coroutineLibrary.finally(vm: any, args: any): { any }
        local record = checkThread(vm, args, 1, "finally")
        if args.n < 2 or args[2] == nil then
            vm.raiseLibrary(errors.missingArgument(2))
        end
        state.coroutine.addFinalizer(vm, record, args[2])
        return { n = 0 }
    end

    local debugLibrary = {}

    local function frameAt(frames: { any }, level: number): any
        local index = #frames - level
        if index < 1 then
            return nil
        end
        return frames[index]
    end

    local function describe(
        source: string,
        line: number,
        name: string?,
        nparams: number,
        vararg: boolean,
        func: any
    ): any
        return {
            source = source,
            line = line,
            name = name or "",
            nparams = nparams,
            vararg = vararg,
            func = func,
        }
    end

    local function describeFrame(frame: any): any
        if frame.kind == "c" then
            return describe("[C]", -1, frame.name, 0, true, frame.closure)
        end
        local proto = frame.proto
        return describe(frame.source, frame.line, frame.name, proto.numParams, proto.isVararg, frame.closure)
    end

    local function describeFunction(vm: any, value: any): any
        local metadata = vm.closures[value]
        if metadata ~= nil then
            local proto = metadata.proto
            return describe(metadata.source, proto.linedefined, proto.debugName, proto.numParams, proto.isVararg, value)
        end
        return describe("[C]", -1, vm.builtinNames[value], 0, true, value)
    end

    function debugLibrary.info(vm: any, args: any): { any }
        local offset = 0
        local level = nil
        local value = nil
        if type(args[1]) == "thread" then
            offset = 1
            level = toInteger(args[2])
            if level == nil then
                vm.raiseLibrary(errors.invalidArgument(2, "info", "function or level expected"))
            end
            if level < 0 then
                vm.raiseLibrary(errors.invalidArgument(2, "info", "level can't be negative"))
            end
        else
            level = toInteger(args[1])
            if level ~= nil then
                if level < 0 then
                    vm.raiseLibrary(errors.invalidArgument(1, "info", "level can't be negative"))
                end
            elseif type(args[1]) == "function" then
                value = args[1]
            else
                vm.raiseLibrary(errors.invalidArgument(1, "info", "function or level expected"))
            end
        end

        local options = checkString(vm, args, offset + 2, "info")
        local info
        if value ~= nil then
            info = describeFunction(vm, value)
        else
            local frames = vm.frames
            if offset == 1 then
                local record = state.threads[args[1]]
                frames = if record ~= nil then record.context.frames else {}
            end
            local frame = frameAt(frames, level)
            if frame == nil then
                return { n = 0 }
            end
            info = describeFrame(frame)
        end

        local results = { n = 0 }
        local seen = {}
        for index = 1, #options do
            local option = options:sub(index, index)
            if option >= "a" and option <= "z" then
                if seen[option] then
                    vm.raiseLibrary(errors.invalidArgument(offset + 2, "info", "duplicate option"))
                end
                seen[option] = true
            end
            if option == "s" then
                results.n += 1
                results[results.n] = info.source
            elseif option == "l" then
                results.n += 1
                results[results.n] = info.line
            elseif option == "n" then
                results.n += 1
                results[results.n] = info.name
            elseif option == "f" then
                results.n += 1
                results[results.n] = info.func
            elseif option == "a" then
                results.n += 1
                results[results.n] = info.nparams
                results.n += 1
                results[results.n] = info.vararg
            else
                vm.raiseLibrary(errors.invalidArgument(offset + 2, "info", "invalid option"))
            end
        end
        return results
    end

    function debugLibrary.traceback(vm: any, args: any): { any }
        local offset = 0
        local frames = vm.frames
        local defaultLevel = 1
        if type(args[1]) == "thread" then
            offset = 1
            defaultLevel = 0
            local record = state.threads[args[1]]
            if record ~= nil then
                frames = record.context.frames
                if record == vm.vm.current then
                    defaultLevel = 1
                end
            else
                frames = {}
            end
        end
        local message = nil
        if args[offset + 1] ~= nil then
            message = checkString(vm, args, offset + 1, "traceback")
        end
        local level = defaultLevel
        if args[offset + 2] ~= nil then
            level = checkInteger(vm, args, offset + 2, "traceback")
        end
        if level < 0 then
            vm.raiseLibrary(errors.invalidArgument(offset + 2, "traceback", "level can't be negative"))
        end
        return { n = 1, [1] = errors.debugTraceback(frames, level, message) }
    end

    local mathLibrary = mathlib.create(adapter)
    local osLibrary = oslib.create(adapter)
    local bufferLibrary = bufferlib.create(adapter)
    local vectorLibrary = vectorlib.create(adapter)
    local bitLibrary = bitlib.create(adapter)
    local utf8Library = utf8lib.create(adapter, state)

    local root = {
        print = printCallback,
        select = selectCallback,
        error = errorCallback,
        assert = assertCallback,
        pcall = pcallCallback,
        xpcall = xpcallCallback,
        next = nextCallback,
        pairs = pairsCallback,
        ipairs = ipairsCallback,
        rawget = rawgetCallback,
        rawset = rawsetCallback,
        rawlen = rawlenCallback,
        rawequal = rawequalCallback,
        tostring = tostringCallback,
        tonumber = tonumberCallback,
        getmetatable = getmetatableCallback,
        setmetatable = setmetatableCallback,
        getfenv = getfenvCallback,
        setfenv = setfenvCallback,
        loadstring = loadstringCallback,
        newproxy = newproxyCallback,
        type = typeCallback,
        typeof = typeofCallback,
        bit32 = bitLibrary,
        os = osLibrary,
        buffer = bufferLibrary,
        vector = vectorLibrary,
        math = mathLibrary,
        string = stringLibrary,
        table = tableLibrary,
        unpack = tableLibrary.unpack,
        coroutine = coroutineLibrary,
        debug = debugLibrary,
        utf8 = utf8Library,
    }

    return root, { { name = "", value = inextCallback } }
end

return stdlib
