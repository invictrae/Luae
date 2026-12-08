local bytecode = require("../bytecode")
local errors = require("../errors")
local sandbox = require("../sandbox")

local execute = {}

local OP = bytecode.OP
local CAPTURE = bytecode.CAPTURE
local decodeD = bytecode.decodeD

local MAX_FRAMES = 20000
local HARD_FRAMES = MAX_FRAMES + math.floor(MAX_FRAMES / 8)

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

local function truthy(value: any): boolean
    return value ~= nil and value ~= false
end

local function typeName(value: any): string
    return type(value)
end

local function raiseVm(context: any, body: string): never
    local text = errors.truncate(body)
    local frame = context.frames[#context.frames]
    if frame ~= nil and frame.kind == "lua" then
        text = errors.located(frame.source, frame.line or 0, text)
    end
    error(text, 0)
end

local function raiseLibrary(context: any, body: string): never
    local frames = context.frames
    local index = #frames
    if index > 0 and frames[index].kind == "c" then
        index -= 1
    end
    local frame = frames[index]
    local text = errors.truncate(body)
    if frame ~= nil and frame.kind == "lua" and (frame.line or 0) > 0 then
        text = errors.located(frame.source, frame.line, text)
    end
    error(text, 0)
end

local function raiseErrorValue(context: any, value: any, level: number): never
    if level > 0 and (type(value) == "string" or type(value) == "number") then
        local text = tostring(value)
        local target = context.frames[#context.frames - level]
        if target ~= nil and target.kind == "lua" and (target.line or 0) > 0 then
            text = errors.located(target.source, target.line, text)
        end
        value = text
    end
    error(value, 0)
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
    raiseVm(context, errors.arithmetic(operation.name, typeName(left), typeName(right)))
end

local function negate(context: any, value: any): number
    local number = toNumber(value)
    if number ~= nil then
        return -number
    end
    raiseVm(context, errors.negate(typeName(value)))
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
    raiseVm(context, errors.compare(leftType, if inclusive then "<=" else "<", rightType))
end

local function equal(left: any, right: any): boolean
    if type(left) ~= type(right) then
        return false
    end
    return rawequal(left, right)
end

local function indexError(context: any, base: any, key: any): never
    raiseVm(context, errors.index(typeName(base), key))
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
    if context.adapter.raw.isfrozen(base) then
        raiseVm(context, errors.readonlyTable())
    end
    if key == nil then
        raiseVm(context, errors.tableIndexNil())
    end
    if type(key) == "number" and key ~= key then
        raiseVm(context, errors.tableIndexNaN())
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
    raiseVm(context, errors.length(valueType))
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
    raiseVm(context, errors.concatenate(typeName(left), typeName(right)))
end

local function prepareForNumbers(context: any, registers: { any }, base: number)
    local limit = registers[base]
    local step = registers[base + 1]
    local initial = registers[base + 2]
    local converted = toNumber(initial)
    if converted == nil then
        raiseVm(context, errors.forValue("initial value", typeName(initial)))
    end
    registers[base + 2] = converted
    converted = toNumber(limit)
    if converted == nil then
        raiseVm(context, errors.forValue("limit", typeName(limit)))
    end
    registers[base] = converted
    converted = toNumber(step)
    if converted == nil then
        raiseVm(context, errors.forValue("step", typeName(step)))
    end
    registers[base + 1] = converted
end

local function markTableIteration(context: any, registers: { any }, base: number, target: any)
    local keys = {}
    local key = nil
    while true do
        local nextKey = context.adapter.raw.next(target, key)
        if nextKey == nil then
            break
        end
        keys[#keys + 1] = nextKey
        key = nextKey
    end
    registers[base] = context.tableIterator
    registers[base + 1] = { target = target, keys = keys, index = 0 }
    registers[base + 2] = nil
end

-- shortcut: __iter and __call dispatch land with ticket 30's metamethods, so only functions and tables iterate.
local function prepareGenericLoop(context: any, registers: { any }, base: number, mode: string)
    if mode == "ipairs" and type(registers[base + 1]) == "table" and registers[base + 2] == 0 then
        registers[base] = context.tableIterator
        registers[base + 2] = 0
        return
    end
    if mode == "next" and type(registers[base + 1]) == "table" and registers[base + 2] == nil then
        markTableIteration(context, registers, base, registers[base + 1])
        return
    end
    if mode == "general" and type(registers[base]) == "table" then
        markTableIteration(context, registers, base, registers[base])
        return
    end
    if type(registers[base]) ~= "function" then
        raiseVm(context, errors.iterate(typeName(registers[base])))
    end
end

local function setGenericVariables(registers: { any }, base: number, count: number, key: any, value: any)
    registers[base + 2] = key
    registers[base + 3] = key
    registers[base + 4] = value
    for index = base + 5, base + 2 + count do
        registers[index] = nil
    end
end

local function getCell(frame: any, reg: number): any
    local cell = frame.cells[reg]
    if cell == nil then
        cell = { open = true, frame = frame, reg = reg }
        frame.cells[reg] = cell
    end
    return cell
end

local function readCell(cell: any): any
    if cell.open then
        return cell.frame.registers[cell.reg]
    end
    return cell.value
end

local function writeCell(cell: any, value: any)
    if cell.open then
        cell.frame.registers[cell.reg] = value
    else
        cell.value = value
    end
end

local function closeCell(cell: any)
    if cell.open then
        cell.value = cell.frame.registers[cell.reg]
        cell.open = false
        cell.frame = nil
        cell.reg = nil
    end
end

local function closeCells(frame: any, offset: number)
    for reg, cell in pairs(frame.cells) do
        if reg >= offset then
            closeCell(cell)
            frame.cells[reg] = nil
        end
    end
end

local runFrames
local invokeClosure

local function checkStack(context: any)
    local count = #context.frames
    if count >= HARD_FRAMES then
        error(errors.errorInErrorHandling(), 0)
    end
    if count >= MAX_FRAMES and context.handlerDepth == 0 then
        raiseVm(context, errors.stackOverflow())
    end
end

local function pushCFrame(context: any, name: string?): any
    checkStack(context)
    local frame = {
        kind = "c",
        source = "[C]",
        line = -1,
        name = name,
    }
    context.frames[#context.frames + 1] = frame
    return frame
end

local function unwind(context: any, depth: number)
    local frames = context.frames
    for index = #frames, depth + 1, -1 do
        local frame = frames[index]
        if frame.cells ~= nil then
            closeCells(frame, 0)
        end
        frames[index] = nil
    end
end

local function makeClosure(context: any, proto: any, upvalues: { any }): any
    local metadata = {
        proto = proto,
        upvalues = upvalues,
    }
    local trampoline = function(...: any): ...any
        return invokeClosure(context, metadata, table.pack(...))
    end
    metadata.closure = trampoline
    context.closures[trampoline] = metadata
    return trampoline
end

local function pushFrame(
    context: any,
    metadata: any,
    args: any,
    returnA: number,
    returnCount: number,
    trampolineRoot: boolean?
): any
    checkStack(context)
    local proto = metadata.proto
    local frames = context.frames
    local registers = table.create(proto.maxStack)
    local count = args.n or 0
    local params = math.min(count, proto.numParams)
    for index = 0, params - 1 do
        registers[index] = args[index + 1]
    end
    local varargs = { n = 0 }
    if proto.isVararg and count > proto.numParams then
        varargs.n = count - proto.numParams
        for index = 1, varargs.n do
            varargs[index] = args[proto.numParams + index]
        end
    end
    local frame = {
        kind = "lua",
        proto = proto,
        closure = metadata.closure or nil,
        pc = 1,
        line = 0,
        source = errors.shortSource(context.chunkName),
        name = proto.debugName,
        registers = registers,
        varargs = varargs,
        cells = {},
        top = 0,
        caller = frames[#frames],
        returnA = returnA,
        returnCount = returnCount,
        trampolineRoot = trampolineRoot == true,
    }
    frames[#frames + 1] = frame
    return frame
end

local function finishReturn(context: any, results: any): any?
    local frames = context.frames
    local frame = frames[#frames]
    closeCells(frame, 0)
    frames[#frames] = nil
    if frame.trampolineRoot or #frames == 0 then
        return results
    end
    local caller = frames[#frames]
    local base = frame.returnA
    local wanted = frame.returnCount
    if wanted < 0 then
        for index = 1, results.n do
            caller.registers[base + index - 1] = results[index]
        end
        caller.top = base + results.n
    else
        for index = 1, wanted do
            caller.registers[base + index - 1] = results[index]
        end
    end
    return nil
end

local function invokeHostValue(context: any, callee: any, args: any): any
    local metadata = context.closures[callee]
    if metadata ~= nil then
        pushFrame(context, metadata, args, 0, -1, true)
        return runFrames(context)
    end
    if type(callee) ~= "function" then
        raiseVm(context, errors.call(typeName(callee)))
    end
    local name = context.builtinNames[callee]
    pushCFrame(context, name)
    local results
    if name ~= nil then
        results = callee(context, args)
    else
        results = table.pack(callee(table.unpack(args, 1, args.n)))
    end
    context.frames[#context.frames] = nil
    return results
end

-- shortcut: a protected call nests one host runFrames; yielding across it needs ticket 32's protected frames.
local function protectedCall(context: any, kind: string, callee: any, args: any, handler: any): any
    local depth = #context.frames
    local ok, value = xpcall(function()
        return invokeHostValue(context, callee, args)
    end, function(errorValue: any): any
        return errorValue
    end)
    if ok then
        local results = { n = value.n + 1 }
        results[1] = true
        for index = 1, value.n do
            results[index + 1] = value[index]
        end
        return results
    end
    local results
    if kind == "xpcall" then
        local handlerArgs = { n = 1 }
        handlerArgs[1] = value
        context.handlerDepth += 1
        local handlerOk, handlerValue = xpcall(function()
            return invokeHostValue(context, handler, handlerArgs)
        end, function(errorValue: any): any
            return errorValue
        end)
        context.handlerDepth -= 1
        results = { n = 2 }
        results[1] = false
        results[2] = if handlerOk then handlerValue[1] else errors.errorInErrorHandling()
    else
        results = { n = 2 }
        results[1] = false
        results[2] = value
    end
    unwind(context, depth)
    return results
end

local function createContext(vm: any, environment: any, chunkName: string): any
    local context = {
        adapter = vm.adapter,
        mirror = vm.mirror,
        closures = vm.closures,
        builtinNames = vm.builtinNames,
        tableIterator = vm.tableIterator,
        environment = environment,
        chunkName = chunkName,
        frames = {},
        handlerDepth = 0,
    }
    context.raiseLibrary = function(body: string)
        raiseLibrary(context, body)
    end
    context.raiseUnlocated = function(body: string)
        error(errors.truncate(body), 0)
    end
    context.raiseError = function(value: any, level: number)
        raiseErrorValue(context, value, level)
    end
    context.call = function(callee: any, args: any): any
        return invokeHostValue(context, callee, args)
    end
    context.protectedCall = function(kind: string, callee: any, args: any, handler: any): any
        return protectedCall(context, kind, callee, args, handler)
    end
    return context
end

local function callValue(context: any, callee: any, base: number, argc: number, nresults: number, frame: any)
    local args = { n = argc }
    for index = 1, argc do
        args[index] = frame.registers[base + index]
    end
    local metadata = context.closures[callee]
    if metadata ~= nil then
        pushFrame(context, metadata, args, base, nresults, false)
        return
    end
    local results = invokeHostValue(context, callee, args)
    if nresults < 0 then
        for index = 1, results.n do
            frame.registers[base + index - 1] = results[index]
        end
        frame.top = base + results.n
    else
        for index = 1, nresults do
            frame.registers[base + index - 1] = results[index]
        end
    end
end

function runFrames(context: any): any
    local frames = context.frames
    while #frames > 0 do
        local frame = frames[#frames]
        local proto = frame.proto
        local registers = frame.registers
        local code = proto.code
        local constants = proto.constants
        local pc = frame.pc
        frame.line = lineAt(proto, pc)
        local word = code[pc]
        local op = word % 256
        local a = math.floor(word / 256) % 256
        local b = math.floor(word / 65536) % 256
        local c = math.floor(word / 16777216) % 256
        local nextPc = pc + 1

        if op == OP.LOADNIL then
            registers[a] = nil
        elseif op == OP.LOADB then
            registers[a] = b ~= 0
            nextPc = pc + 1 + c
        elseif op == OP.LOADN then
            registers[a] = decodeD(word)
        elseif op == OP.LOADK then
            registers[a] = constants[decodeD(word) + 1]
        elseif op == OP.MOVE then
            registers[a] = registers[b]
        elseif op == OP.GETGLOBAL then
            local name = constants[code[pc + 1] + 1]
            registers[a] = sandbox.getGlobal(context.adapter, context.mirror, context.environment, name)
            nextPc = pc + 2
        elseif op == OP.SETGLOBAL then
            local name = constants[code[pc + 1] + 1]
            context.adapter.raw.set(context.environment, name, registers[a])
            nextPc = pc + 2
        elseif op == OP.GETUPVAL then
            local metadata = context.closures[frame.closure]
            registers[a] = readCell(metadata.upvalues[b + 1])
        elseif op == OP.SETUPVAL then
            local metadata = context.closures[frame.closure]
            writeCell(metadata.upvalues[b + 1], registers[a])
        elseif op == OP.CLOSEUPVALS then
            closeCells(frame, a)
        elseif op == OP.GETVARARGS then
            local varargs = frame.varargs
            if b == 0 then
                for index = 1, varargs.n do
                    registers[a + index - 1] = varargs[index]
                end
                frame.top = a + varargs.n
            else
                local wanted = b - 1
                for index = 1, wanted do
                    registers[a + index - 1] = varargs[index]
                end
            end
        elseif op == OP.GETTABLE then
            registers[a] = getTable(context, registers[b], registers[c])
        elseif op == OP.SETTABLE then
            setTable(context, registers[b], registers[c], registers[a])
        elseif op == OP.GETTABLEKS then
            local name = constants[code[pc + 1] + 1]
            registers[a] = getTable(context, registers[b], name)
            nextPc = pc + 2
        elseif op == OP.SETTABLEKS then
            local name = constants[code[pc + 1] + 1]
            setTable(context, registers[b], name, registers[a])
            nextPc = pc + 2
        elseif op == OP.GETTABLEN then
            registers[a] = getTable(context, registers[b], c + 1)
        elseif op == OP.SETTABLEN then
            setTable(context, registers[b], c + 1, registers[a])
        elseif op == OP.NEWTABLE then
            registers[a] = context.adapter.raw.create(code[pc + 1])
            nextPc = pc + 2
        elseif op == OP.SETLIST then
            local table_ = registers[a]
            local index = code[pc + 1]
            local count = if c > 0 then c - 1 else frame.top - b
            for offset = 0, count - 1 do
                setTable(context, table_, index + offset, registers[b + offset])
            end
            nextPc = pc + 2
        elseif op == OP.NEWCLOSURE then
            local child = proto.children[decodeD(word) + 1]
            local metadata = context.closures[frame.closure]
            local upvalues = table.create(child.nups)
            local capturePc = pc + 1
            for index = 1, child.nups do
                local capture = code[capturePc]
                local kind = math.floor(capture / 256) % 256
                local register = math.floor(capture / 65536) % 256
                if kind == CAPTURE.VAL then
                    upvalues[index] = { open = false, value = registers[register] }
                elseif kind == CAPTURE.REF then
                    upvalues[index] = getCell(frame, register)
                else
                    upvalues[index] = metadata.upvalues[register + 1]
                end
                capturePc += 1
            end
            registers[a] = makeClosure(context, child, upvalues)
            nextPc = capturePc
        elseif op == OP.NAMECALL then
            local name = constants[code[pc + 1] + 1]
            local object = registers[b]
            local method = getTable(context, object, name)
            if method == nil then
                raiseVm(context, errors.missingMethod(name, typeName(object)))
            end
            registers[a] = method
            registers[a + 1] = object
            nextPc = pc + 2
        elseif op == OP.CALL then
            local argc = if b > 0 then b - 1 else frame.top - (a + 1)
            local nresults = c - 1
            frame.pc = nextPc
            callValue(context, registers[a], a, argc, nresults, frame)
            continue
        elseif op == OP.RETURN then
            local count = if b > 0 then b - 1 else frame.top - a
            local results = { n = count }
            for index = 1, count do
                results[index] = registers[a + index - 1]
            end
            local done = finishReturn(context, results)
            if done ~= nil then
                return done
            end
            continue
        elseif ARITHMETIC[op] ~= nil then
            registers[a] = arithmetic(context, registers[b], registers[c], ARITHMETIC[op])
        elseif op == OP.NOT then
            registers[a] = not truthy(registers[b])
        elseif op == OP.MINUS then
            registers[a] = negate(context, registers[b])
        elseif op == OP.LENGTH then
            registers[a] = lengthOf(context, registers[b])
        elseif op == OP.CONCAT then
            local result = concatenate(context, registers[b], registers[b + 1])
            for index = b + 2, c do
                result = concatenate(context, result, registers[index])
            end
            registers[a] = result
        elseif op == OP.JUMP or op == OP.JUMPBACK then
            nextPc = pc + 1 + decodeD(word)
        elseif op == OP.JUMPIF then
            if truthy(registers[a]) then
                nextPc = pc + 1 + decodeD(word)
            end
        elseif op == OP.JUMPIFNOT then
            if not truthy(registers[a]) then
                nextPc = pc + 1 + decodeD(word)
            end
        elseif op == OP.JUMPIFEQ or op == OP.JUMPIFNOTEQ then
            local aux = code[pc + 1]
            local matches = equal(registers[a], registers[aux])
            if op == OP.JUMPIFNOTEQ then
                matches = not matches
            end
            nextPc = matches and (pc + 1 + decodeD(word)) or (pc + 2)
        elseif op == OP.JUMPIFLT or op == OP.JUMPIFLE or op == OP.JUMPIFNOTLT or op == OP.JUMPIFNOTLE then
            local aux = code[pc + 1]
            local inclusive = op == OP.JUMPIFLE or op == OP.JUMPIFNOTLE
            local negated = op == OP.JUMPIFNOTLT or op == OP.JUMPIFNOTLE
            local result = lessThan(context, registers[a], registers[aux], inclusive)
            if negated then
                result = not result
            end
            nextPc = result and (pc + 1 + decodeD(word)) or (pc + 2)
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
            nextPc = enter and (pc + 1) or (pc + 1 + decodeD(word))
        elseif op == OP.FORNLOOP then
            local limit = registers[a]
            local step = registers[a + 1]
            local index = registers[a + 2] + step
            registers[a + 2] = index
            if if step > 0 then index <= limit else limit <= index then
                nextPc = pc + 1 + decodeD(word)
            end
        elseif op == OP.FORGPREP then
            prepareGenericLoop(context, registers, a, "general")
            nextPc = pc + 1 + decodeD(word)
        elseif op == OP.FORGPREP_NEXT then
            prepareGenericLoop(context, registers, a, "next")
            nextPc = pc + 1 + decodeD(word)
        elseif op == OP.FORGPREP_INEXT then
            prepareGenericLoop(context, registers, a, "ipairs")
            nextPc = pc + 1 + decodeD(word)
        elseif op == OP.FORGLOOP then
            local aux = code[pc + 1]
            local count = aux % 256
            local iterator = registers[a]
            if iterator == context.tableIterator then
                local exit, key, value
                if aux >= 2147483648 then
                    local index = registers[a + 2] + 1
                    value = context.adapter.raw.get(registers[a + 1], index)
                    key = index
                    exit = value == nil
                else
                    local state = registers[a + 1]
                    local index = state.index
                    repeat
                        index += 1
                        if index > #state.keys then
                            exit = true
                            break
                        end
                        key = state.keys[index]
                        value = context.adapter.raw.get(state.target, key)
                    until value ~= nil
                    state.index = index
                end
                if exit then
                    nextPc = pc + 2
                else
                    setGenericVariables(registers, a, count, key, value)
                    nextPc = pc + 1 + decodeD(word)
                end
            else
                local results = context.call(iterator, { n = 2, [1] = registers[a + 1], [2] = registers[a + 2] })
                for index = 1, count do
                    registers[a + 2 + index] = results[index]
                end
                registers[a + 2] = results[1]
                if results[1] == nil then
                    nextPc = pc + 2
                else
                    nextPc = pc + 1 + decodeD(word)
                end
            end
        elseif op == OP.CAPTURE or op == OP.PREPVARARGS then
            -- PREPVARARGS carries no work and captures are consumed by NEWCLOSURE.
            nextPc = pc + 1
        else
            error(string.format("luae: unknown opcode %d", op), 0)
        end

        frame.pc = nextPc
    end
    return { n = 0 }
end

function invokeClosure(context: any, metadata: any, args: any): ...any
    local depth = #context.frames
    pushFrame(context, metadata, args, 0, -1, true)
    local ok, results = xpcall(function()
        return runFrames(context)
    end, function(value)
        return value
    end)
    if not ok then
        unwind(context, depth)
        error(results, 0)
    end
    return table.unpack(results, 1, results.n)
end

function execute.run(vm: any, module: any, environment: any, chunkName: string, args: any): (any?, any?, string?)
    local proto = module.protos[module.main + 1]
    local context = createContext(vm, environment, chunkName)
    pushFrame(context, { proto = proto }, args, 0, -1, true)

    local ok, result = xpcall(function()
        return runFrames(context)
    end, function(value)
        return value
    end)
    if ok then
        return result
    end
    local traceback = errors.hostTraceback(context.frames)
    unwind(context, 0)
    return nil, result, traceback
end

return execute
