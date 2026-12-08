local errors = require("./errors")
local sandbox = require("../sandbox")

local execute = {}

local OP = {
    LOADNIL = 2,
    LOADB = 3,
    LOADN = 4,
    LOADK = 5,
    MOVE = 6,
    GETGLOBAL = 7,
    SETGLOBAL = 8,
    GETTABLE = 13,
    SETTABLE = 14,
    GETTABLEKS = 15,
    SETTABLEKS = 16,
    GETTABLEN = 17,
    SETTABLEN = 18,
    CALL = 21,
    RETURN = 22,
    JUMP = 23,
    JUMPBACK = 24,
    JUMPIF = 25,
    JUMPIFNOT = 26,
    JUMPIFEQ = 27,
    JUMPIFLE = 28,
    JUMPIFLT = 29,
    JUMPIFNOTEQ = 30,
    JUMPIFNOTLE = 31,
    JUMPIFNOTLT = 32,
    ADD = 33,
    SUB = 34,
    MUL = 35,
    DIV = 36,
    MOD = 37,
    POW = 38,
    CONCAT = 49,
    NOT = 50,
    MINUS = 51,
    LENGTH = 52,
    FORNPREP = 56,
    FORNLOOP = 57,
    PREPVARARGS = 65,
    IDIV = 81,
}

local ARITHMETIC = {
    [OP.ADD] = {
        name = "add",
        apply = function(a: number, b: number): number
            return a + b
        end,
    },
    [OP.SUB] = {
        name = "sub",
        apply = function(a: number, b: number): number
            return a - b
        end,
    },
    [OP.MUL] = {
        name = "mul",
        apply = function(a: number, b: number): number
            return a * b
        end,
    },
    [OP.DIV] = {
        name = "div",
        apply = function(a: number, b: number): number
            return a / b
        end,
    },
    [OP.IDIV] = {
        name = "idiv",
        apply = function(a: number, b: number): number
            return math.floor(a / b)
        end,
    },
    [OP.MOD] = {
        name = "mod",
        apply = function(a: number, b: number): number
            return a - math.floor(a / b) * b
        end,
    },
    [OP.POW] = {
        name = "pow",
        apply = function(a: number, b: number): number
            return a ^ b
        end,
    },
}

local function lineAt(proto: any, pc: number): number
    if proto.lines == nil then
        return 0
    end
    return proto.lines[pc] or 0
end

local function renderTraceback(frames: { any }): string
    local parts = table.create(#frames)
    for index = #frames, 1, -1 do
        local frame = frames[index]
        local text = frame.source
        if frame.line > 0 then
            text ..= ":" .. frame.line
        end
        if frame.name ~= nil and frame.name ~= "" then
            text ..= " function " .. frame.name
        end
        parts[#parts + 1] = text .. "\n"
    end
    return table.concat(parts)
end

local function currentLine(context: any): number
    local frame = context.frames[#context.frames]
    return frame.line
end

local function fail(context: any, message: string): never
    local frame = context.frames[#context.frames]
    error(string.format("%s:%d: %s", frame.source, frame.line or 0, message), 0)
end

local function truthy(value: any): boolean
    return value ~= nil and value ~= false
end

local function typeName(value: any): string
    return type(value)
end

local function toNumber(value: any): number?
    if type(value) == "number" then
        return value
    end
    if type(value) == "string" then
        return tonumber(value)
    end
    return nil
end

local function arithmetic(context: any, left: any, right: any, operation: any)
    local first = toNumber(left)
    local second = toNumber(right)
    if first ~= nil and second ~= nil then
        return operation.apply(first, second)
    end
    local firstType = typeName(left)
    local secondType = typeName(right)
    if firstType == secondType then
        fail(context, string.format("attempt to perform arithmetic (%s) on %s", operation.name, firstType))
    end
    fail(
        context,
        string.format("attempt to perform arithmetic (%s) on %s and %s", operation.name, firstType, secondType)
    )
end

local function negate(context: any, value: any): number
    local number = toNumber(value)
    if number ~= nil then
        return -number
    end
    fail(context, "attempt to perform arithmetic (unm) on " .. typeName(value))
end

local function lessThan(context: any, left: any, right: any, inclusive: boolean): boolean
    local leftType = typeName(left)
    local rightType = typeName(right)
    if leftType == "number" and rightType == "number" then
        return if inclusive then left <= right else left < right
    end
    if leftType == "string" and rightType == "string" then
        return if inclusive then left <= right else left < right
    end
    fail(context, string.format("attempt to compare %s %s %s", leftType, if inclusive then "<=" else "<", rightType))
end

local function equal(left: any, right: any): boolean
    if type(left) ~= type(right) then
        return false
    end
    return rawequal(left, right)
end

local function indexError(context: any, base: any, key: any): never
    local baseType = typeName(base)
    if type(key) == "string" and #key <= 64 then
        fail(context, string.format("attempt to index %s with '%s'", baseType, key))
    end
    fail(context, string.format("attempt to index %s with %s", baseType, typeName(key)))
end

local function getTable(context: any, base: any, key: any): any
    local baseType = typeName(base)
    if baseType == "table" then
        if key == nil or (type(key) == "number" and key ~= key) then
            return nil
        end
        return context.adapter.raw.get(base, key)
    end
    if baseType == "string" then
        -- shortcut: string method dispatch lands with ticket 34; unknown keys read as nil.
        return nil
    end
    indexError(context, base, key)
end

local function setTable(context: any, base: any, key: any, value: any)
    if typeName(base) ~= "table" then
        indexError(context, base, key)
    end
    if key == nil then
        fail(context, "table index is nil")
    end
    if type(key) == "number" and key ~= key then
        fail(context, "table index is NaN")
    end
    if context.adapter.raw.isfrozen(base) then
        fail(context, "attempt to modify a readonly table")
    end
    context.adapter.raw.set(base, key, value)
end

local function lengthOf(context: any, value: any): number
    local valueType = typeName(value)
    if valueType == "table" then
        return context.adapter.raw.len(value)
    end
    if valueType == "string" then
        return #value
    end
    fail(context, "attempt to get length of a " .. valueType .. " value")
end

local function concatenate(context: any, left: any, right: any): string
    local leftText
    if type(left) == "string" then
        leftText = left
    elseif type(left) == "number" then
        leftText = tostring(left)
    end
    local rightText
    if type(right) == "string" then
        rightText = right
    elseif type(right) == "number" then
        rightText = tostring(right)
    end
    if leftText ~= nil and rightText ~= nil then
        return leftText .. rightText
    end
    fail(context, string.format("attempt to concatenate %s with %s", typeName(left), typeName(right)))
end

local function signedD(word: number): number
    local d = math.floor(word / 65536) % 65536
    if d >= 32768 then
        return d - 65536
    end
    return d
end

local function prepareForNumbers(context: any, registers: { any }, base: number)
    local limit = registers[base]
    local step = registers[base + 1]
    local initial = registers[base + 2]
    local converted = toNumber(initial)
    if converted == nil then
        fail(context, "invalid 'for' initial value (number expected, got " .. typeName(initial) .. ")")
    end
    registers[base + 2] = converted
    converted = toNumber(limit)
    if converted == nil then
        fail(context, "invalid 'for' limit (number expected, got " .. typeName(limit) .. ")")
    end
    registers[base] = converted
    converted = toNumber(step)
    if converted == nil then
        fail(context, "invalid 'for' step (number expected, got " .. typeName(step) .. ")")
    end
    registers[base + 1] = converted
end

local function run(context: any): any
    local frame = context.frames[#context.frames]
    local proto = frame.proto
    local registers = frame.registers
    local code = proto.code
    local constants = proto.constants
    local pc = 1

    while true do
        frame.pc = pc
        frame.line = lineAt(proto, pc)
        local word = code[pc]
        local op = word % 256
        local a = math.floor(word / 256) % 256
        local b = math.floor(word / 65536) % 256
        local c = math.floor(word / 16777216) % 256

        if op == OP.LOADNIL then
            registers[a] = nil
            pc += 1
        elseif op == OP.LOADB then
            registers[a] = b ~= 0
            pc += 1 + c
        elseif op == OP.LOADN then
            registers[a] = signedD(word)
            pc += 1
        elseif op == OP.LOADK then
            registers[a] = constants[signedD(word) + 1]
            pc += 1
        elseif op == OP.MOVE then
            registers[a] = registers[b]
            pc += 1
        elseif op == OP.GETGLOBAL then
            local name = constants[code[pc + 1] + 1]
            registers[a] = sandbox.getGlobal(context.adapter, context.mirror, context.environment, name)
            pc += 2
        elseif op == OP.SETGLOBAL then
            local name = constants[code[pc + 1] + 1]
            context.adapter.raw.set(context.environment, name, registers[a])
            pc += 2
        elseif op == OP.GETTABLE then
            registers[a] = getTable(context, registers[b], registers[c])
            pc += 1
        elseif op == OP.SETTABLE then
            setTable(context, registers[b], registers[c], registers[a])
            pc += 1
        elseif op == OP.GETTABLEKS then
            local name = constants[code[pc + 1] + 1]
            registers[a] = getTable(context, registers[b], name)
            pc += 2
        elseif op == OP.SETTABLEKS then
            local name = constants[code[pc + 1] + 1]
            setTable(context, registers[b], name, registers[a])
            pc += 2
        elseif op == OP.GETTABLEN then
            registers[a] = getTable(context, registers[b], c + 1)
            pc += 1
        elseif op == OP.SETTABLEN then
            setTable(context, registers[b], c + 1, registers[a])
            pc += 1
        elseif
            op == OP.ADD
            or op == OP.SUB
            or op == OP.MUL
            or op == OP.DIV
            or op == OP.IDIV
            or op == OP.MOD
            or op == OP.POW
        then
            registers[a] = arithmetic(context, registers[b], registers[c], ARITHMETIC[op])
            pc += 1
        elseif op == OP.NOT then
            registers[a] = not truthy(registers[b])
            pc += 1
        elseif op == OP.MINUS then
            registers[a] = negate(context, registers[b])
            pc += 1
        elseif op == OP.LENGTH then
            registers[a] = lengthOf(context, registers[b])
            pc += 1
        elseif op == OP.CONCAT then
            local result = concatenate(context, registers[b], registers[b + 1])
            for index = b + 2, c do
                result = concatenate(context, result, registers[index])
            end
            registers[a] = result
            pc += 1
        elseif op == OP.JUMP or op == OP.JUMPBACK then
            pc += 1 + signedD(word)
        elseif op == OP.JUMPIF then
            pc += 1
            if truthy(registers[a]) then
                pc += signedD(word)
            end
        elseif op == OP.JUMPIFNOT then
            pc += 1
            if not truthy(registers[a]) then
                pc += signedD(word)
            end
        elseif op == OP.JUMPIFEQ or op == OP.JUMPIFNOTEQ then
            local aux = code[pc + 1]
            local matches = equal(registers[a], registers[aux])
            if op == OP.JUMPIFNOTEQ then
                matches = not matches
            end
            pc += matches and (1 + signedD(word)) or 2
        elseif op == OP.JUMPIFLT or op == OP.JUMPIFLE or op == OP.JUMPIFNOTLT or op == OP.JUMPIFNOTLE then
            local aux = code[pc + 1]
            local inclusive = op == OP.JUMPIFLE or op == OP.JUMPIFNOTLE
            local negated = op == OP.JUMPIFNOTLT or op == OP.JUMPIFNOTLE
            local result = lessThan(context, registers[a], registers[aux], inclusive)
            if negated then
                result = not result
            end
            pc += result and (1 + signedD(word)) or 2
        elseif op == OP.CALL then
            local callee = registers[a]
            if type(callee) ~= "function" then
                fail(context, "attempt to call a " .. typeName(callee) .. " value")
            end
            local arguments = if b > 0 then b - 1 else context.top - (a + 1)
            local results = table.pack(callee(table.unpack(registers, a + 1, a + arguments)))
            if c == 0 then
                for index = 1, results.n do
                    registers[a + index - 1] = results[index]
                end
                context.top = a + results.n
            else
                local wanted = c - 1
                for index = 1, wanted do
                    registers[a + index - 1] = results[index]
                end
                context.top = a + wanted
            end
            pc += 1
        elseif op == OP.RETURN then
            local count = if b > 0 then b - 1 else context.top - a
            local results = { n = count }
            for index = 1, count do
                results[index] = registers[a + index - 1]
            end
            return results
        elseif op == OP.FORNPREP then
            if
                type(registers[a]) ~= "number"
                or type(registers[a + 1]) ~= "number"
                or type(registers[a + 2]) ~= "number"
            then
                prepareForNumbers(context, registers, a)
            end
            local limit = registers[a]
            local step = registers[a + 1]
            local index = registers[a + 2]
            local enter = if step > 0 then index <= limit else limit <= index
            pc += enter and 1 or (1 + signedD(word))
        elseif op == OP.FORNLOOP then
            local limit = registers[a]
            local step = registers[a + 1]
            local index = registers[a + 2] + step
            registers[a + 2] = index
            if if step > 0 then index <= limit else limit <= index then
                pc += 1 + signedD(word)
            else
                pc += 1
            end
        elseif op == OP.PREPVARARGS then
            pc += 1
        else
            error(string.format("%s:%d: unknown opcode %d", frame.source, currentLine(context), op), 0)
        end
    end
end

function execute.run(vm: any, module: any, environment: any, chunkName: string, args: any): (any?, any?, string?)
    local proto = module.protos[module.main + 1]
    local registers = table.create(proto.maxStack)
    for index = 1, proto.numParams do
        registers[index - 1] = args[index]
    end
    local frame = {
        proto = proto,
        pc = 1,
        line = 0,
        source = errors.shortSource(chunkName),
        name = proto.debugName,
        registers = registers,
    }
    local context = {
        adapter = vm.adapter,
        mirror = vm.mirror,
        environment = environment,
        frames = { frame },
        top = 0,
    }
    local ok, result = xpcall(function()
        return run(context)
    end, function(value)
        return value
    end)
    if ok then
        return result
    end
    return nil, result, renderTraceback(context.frames)
end

return execute
