local bytecode = require("../bytecode")
local environments = require("../sandbox/environments")
local errors = require("../errors")

local execute = {}

local OP = bytecode.OP
local CAPTURE = bytecode.CAPTURE
local decodeD = bytecode.decodeD
local decodeE = bytecode.decodeE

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

local MAXTAGLOOP = 100

local function typeName(context: any, value: any): string
    return context.mirror:typeName(value)
end

local function metamethod(context: any, value: any, name: string): any
    return context.mirror:metamethod(value, name)
end

local function raiseVm(context: any, body: string): never
    local text = errors.truncate(body)
    local frame = context.frames[#context.frames]
    if frame ~= nil and frame.kind == "lua" then
        text = errors.located(frame.source, frame.line or 0, text)
    end
    error(text, 0)
end

local function callerFrame(context: any): any
    local frames = context.frames
    local index = #frames
    if index > 0 and frames[index].kind == "c" then
        index -= 1
    end
    return frames[index]
end

local function raiseLibrary(context: any, body: string): never
    local frame = callerFrame(context)
    local text = errors.truncate(body)
    if frame ~= nil and frame.kind == "lua" and (frame.line or 0) > 0 then
        text = errors.located(frame.source, frame.line, text)
    end
    error(text, 0)
end

-- wrap rethrows at the immediate caller and prefixes string and number errors with its location.
local function raiseWrapped(context: any, value: any): never
    if type(value) == "string" or type(value) == "number" then
        local text = tostring(value)
        local frame = callerFrame(context)
        if frame ~= nil and frame.kind == "lua" and (frame.line or 0) > 0 then
            text = errors.located(frame.source, frame.line, text)
        end
        value = text
    end
    error(value, 0)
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

local function tryBinary(context: any, left: any, right: any, event: string): (boolean, any)
    local tm = metamethod(context, left, event)
    if tm == nil then
        tm = metamethod(context, right, event)
    end
    if tm == nil then
        return false, nil
    end
    local results = context.call(tm, { n = 2, [1] = left, [2] = right })
    return true, results[1]
end

local function numericScalar(value: any): boolean
    if type(value) == "number" then
        return true
    end
    return type(value) == "string" and tonumber(value) ~= nil
end

local VECTOR_OPS = {
    add = true,
    sub = true,
    mul = true,
    div = true,
    idiv = true,
}

-- Upstream supports add/sub only between vectors, and mul/div/idiv with a number or numeric string on either side.
local function vectorBinary(left: any, right: any, name: string): boolean
    local leftVector = type(left) == "vector"
    local rightVector = type(right) == "vector"
    if name == "add" or name == "sub" then
        return leftVector and rightVector
    end
    if leftVector and rightVector then
        return true
    end
    if leftVector then
        return numericScalar(right)
    end
    return rightVector and numericScalar(left)
end

local function arithmetic(context: any, left: any, right: any, operation: any): any
    local first = toNumber(left)
    local second = toNumber(right)
    if first ~= nil and second ~= nil then
        return operation.apply(first, second)
    end
    local name = operation.name
    if VECTOR_OPS[name] and vectorBinary(left, right, name) then
        return context.adapter.vector[name](left, right)
    end
    local found, value = tryBinary(context, left, right, "__" .. name)
    if found then
        return value
    end
    raiseVm(context, errors.arithmetic(name, typeName(context, left), typeName(context, right)))
end

local function negate(context: any, value: any): any
    local number = toNumber(value)
    if number ~= nil then
        return -number
    end
    if type(value) == "vector" then
        return context.adapter.vector.unm(value)
    end
    local found, result = tryBinary(context, value, value, "__unm")
    if found then
        return result
    end
    raiseVm(context, errors.negate(typeName(context, value)))
end

local function compareMetamethod(context: any, left: any, right: any, event: string): any
    local tm1 = metamethod(context, left, event)
    if tm1 == nil then
        return nil
    end
    if context.mirror:metatableFor(left) == context.mirror:metatableFor(right) then
        return tm1
    end
    local tm2 = metamethod(context, right, event)
    if tm2 == nil or not rawequal(tm1, tm2) then
        return nil
    end
    return tm1
end

local function compareError(context: any, left: any, right: any, inclusive: boolean): never
    raiseVm(context, errors.compare(typeName(context, left), if inclusive then "<=" else "<", typeName(context, right)))
end

local function lessThan(context: any, left: any, right: any, inclusive: boolean): boolean
    local leftType = type(left)
    local rightType = type(right)
    if leftType ~= rightType then
        compareError(context, left, right, inclusive)
    end
    if leftType == "number" then
        return if inclusive then left <= right else left < right
    end
    if leftType == "string" then
        return if inclusive then left <= right else left < right
    end
    if inclusive then
        local tm = compareMetamethod(context, left, right, "__le")
        if tm ~= nil then
            local results = context.call(tm, { n = 2, [1] = left, [2] = right })
            return truthy(results[1])
        end
        tm = compareMetamethod(context, right, left, "__lt")
        if tm == nil then
            compareError(context, left, right, true)
        end
        local results = context.call(tm, { n = 2, [1] = right, [2] = left })
        return not truthy(results[1])
    end
    local tm = compareMetamethod(context, left, right, "__lt")
    if tm == nil then
        compareError(context, left, right, false)
    end
    local results = context.call(tm, { n = 2, [1] = left, [2] = right })
    return truthy(results[1])
end

local function equal(context: any, left: any, right: any): boolean
    if type(left) ~= type(right) then
        return false
    end
    local kind = type(left)
    if kind == "table" or kind == "userdata" then
        local tm = compareMetamethod(context, left, right, "__eq")
        if tm ~= nil then
            local results = context.call(tm, { n = 2, [1] = left, [2] = right })
            return truthy(results[1])
        end
    end
    return rawequal(left, right)
end

local function indexError(context: any, base: any, key: any): never
    raiseVm(context, errors.index(typeName(context, base), key, typeName(context, key)))
end

local function vectorAxis(key: any): string?
    if type(key) ~= "string" or #key ~= 1 then
        return nil
    end
    local axis = key:lower()
    if axis == "x" or axis == "y" or axis == "z" then
        return axis
    end
    return nil
end

local function getTable(context: any, base: any, key: any): any
    for _ = 1, MAXTAGLOOP do
        local tm
        if type(base) == "table" then
            local value = context.adapter.raw.get(base, key)
            if value ~= nil then
                return value
            end
            tm = metamethod(context, base, "__index")
            if tm == nil then
                return nil
            end
        else
            if type(base) == "vector" then
                local axis = vectorAxis(key)
                if axis ~= nil then
                    return context.adapter.vector.component(base, axis)
                end
            end
            tm = metamethod(context, base, "__index")
            if tm == nil then
                indexError(context, base, key)
            end
        end
        if type(tm) == "function" then
            local results = context.call(tm, { n = 2, [1] = base, [2] = key })
            return results[1]
        end
        base = tm
    end
    raiseVm(context, errors.metamethodChain("index"))
end

local function writeTable(context: any, base: any, key: any, value: any)
    if key == nil then
        raiseVm(context, errors.tableIndexNil())
    end
    if type(key) == "number" and key ~= key then
        raiseVm(context, errors.tableIndexNaN())
    end
    context.adapter.raw.set(base, key, value)
end

local function setTable(context: any, base: any, key: any, value: any)
    for _ = 1, MAXTAGLOOP do
        local tm
        if type(base) == "table" then
            local old = context.adapter.raw.get(base, key)
            if old ~= nil then
                if context.adapter.raw.isfrozen(base) then
                    raiseVm(context, errors.readonlyTable())
                end
                writeTable(context, base, key, value)
                return
            end
            tm = metamethod(context, base, "__newindex")
            if tm == nil then
                if context.adapter.raw.isfrozen(base) then
                    raiseVm(context, errors.readonlyTable())
                end
                writeTable(context, base, key, value)
                return
            end
        else
            tm = metamethod(context, base, "__newindex")
            if tm == nil then
                indexError(context, base, key)
            end
        end
        if type(tm) == "function" then
            context.call(tm, { n = 3, [1] = base, [2] = key, [3] = value })
            return
        end
        base = tm
    end
    raiseVm(context, errors.metamethodChain("newindex"))
end

local function lengthOf(context: any, value: any): number
    local valueType = type(value)
    if valueType == "string" then
        return #value
    end
    local tm = metamethod(context, value, "__len")
    if tm == nil then
        if valueType == "table" then
            return context.adapter.raw.len(value)
        end
        raiseVm(context, errors.length(typeName(context, value)))
    end
    local results = context.call(tm, { n = 2, [1] = value, [2] = nil })
    if type(results[1]) ~= "number" then
        raiseVm(context, errors.lengthReturn())
    end
    return results[1]
end

local function concatenate(context: any, left: any, right: any): any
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
    local found, value = tryBinary(context, left, right, "__concat")
    if found then
        return value
    end
    raiseVm(context, errors.concatenate(typeName(context, left), typeName(context, right)))
end

local function prepareForNumbers(context: any, registers: { any }, base: number)
    local limit = registers[base]
    local step = registers[base + 1]
    local initial = registers[base + 2]
    local converted = toNumber(initial)
    if converted == nil then
        raiseVm(context, errors.forValue("initial value", typeName(context, initial)))
    end
    registers[base + 2] = converted
    converted = toNumber(limit)
    if converted == nil then
        raiseVm(context, errors.forValue("limit", typeName(context, limit)))
    end
    registers[base] = converted
    converted = toNumber(step)
    if converted == nil then
        raiseVm(context, errors.forValue("step", typeName(context, step)))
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

local function prepareGenericLoop(context: any, registers: { any }, base: number)
    local iterator = registers[base]
    if type(iterator) == "function" then
        return
    end
    local kind = type(iterator)
    if kind == "table" or kind == "userdata" then
        local iter = metamethod(context, iterator, "__iter")
        if iter ~= nil then
            local results = context.call(iter, { n = 1, [1] = iterator })
            registers[base] = results[1]
            registers[base + 1] = results[2]
            registers[base + 2] = results[3]
            if results[1] == nil then
                raiseVm(context, errors.call("nil"))
            end
            return
        end
        if metamethod(context, iterator, "__call") ~= nil then
            return
        end
    end
    if kind == "table" then
        markTableIteration(context, registers, base, iterator)
        return
    end
    raiseVm(context, errors.iterate(typeName(context, iterator)))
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

local function captureKind(capture: number): number
    return math.floor(capture / 256) % 256
end

local function captureSlot(capture: number): number
    return math.floor(capture / 65536) % 256
end

-- A value capture becomes its own closed cell, while an outer upvalue must share the parent's cell.
local function captureCell(registers: { any }, metadata: any, capture: number): any
    local kind = captureKind(capture)
    if kind == CAPTURE.VAL then
        return { open = false, value = registers[captureSlot(capture)] }
    elseif kind == CAPTURE.UPVAL then
        return metadata.upvalues[captureSlot(capture) + 1]
    end
    error("luae: a shared closure captured a register by reference", 0)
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

local function pushCFrame(context: any, name: string?, closure: any): any
    checkStack(context)
    local frame = {
        kind = "c",
        source = "[C]",
        line = -1,
        name = name,
        closure = closure,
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

local function closureEnvironment(context: any, closure: any): any
    local metadata = context.closures[closure]
    if metadata ~= nil and metadata.environment ~= nil then
        return metadata.environment
    end
    return nil
end

local function frameEnvironment(context: any, frame: any): any
    if frame.kind == "lua" then
        local environment = closureEnvironment(context, frame.closure)
        if environment ~= nil then
            return environment
        end
    end
    return context.environment
end

local function makeClosure(context: any, proto: any, upvalues: { any }, source: string, environment: any): any
    local metadata = {
        proto = proto,
        upvalues = upvalues,
        source = source,
        environment = environment,
    }
    -- A closure runs on the calling thread, so the trampoline resolves the active thread context.
    local vm = context.vm
    local trampoline = function(...: any): ...any
        local record = vm.current
        return invokeClosure(if record ~= nil then record.context else context, metadata, table.pack(...))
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
        source = metadata.source or context.source,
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

local function resolveCallee(context: any, callee: any, args: any): (any, any)
    if type(callee) == "function" then
        return callee, args
    end
    local tm = metamethod(context, callee, "__call")
    if type(tm) ~= "function" then
        raiseVm(context, errors.call(typeName(context, callee)))
    end
    local shifted = { n = args.n + 1 }
    shifted[1] = callee
    for index = 1, args.n do
        shifted[index + 1] = args[index]
    end
    return tm, shifted
end

local function invokeHostValue(context: any, callee: any, args: any): any
    local metadata = context.closures[callee]
    if metadata ~= nil then
        pushFrame(context, metadata, args, 0, -1, true)
        return runFrames(context)
    end
    if type(callee) ~= "function" then
        callee, args = resolveCallee(context, callee, args)
        metadata = context.closures[callee]
        if metadata ~= nil then
            pushFrame(context, metadata, args, 0, -1, true)
            return runFrames(context)
        end
    end
    local name = context.builtinNames[callee]
    pushCFrame(context, name, callee)
    local results
    if name ~= nil then
        results = callee(context, args)
    else
        results = table.pack(callee(table.unpack(args, 1, args.n)))
    end
    context.frames[#context.frames] = nil
    return results
end

local function storeResults(frame: any, base: number, results: any, nresults: number)
    local registers = frame.registers
    if nresults < 0 then
        for index = 1, results.n do
            registers[base + index - 1] = results[index]
        end
        frame.top = base + results.n
    else
        for index = 1, nresults do
            registers[base + index - 1] = results[index]
        end
    end
end

local function fastResults(context: any, frame: any, callee: any, args: any, ra: number, nresults: number)
    local results = invokeHostValue(context, callee, args)
    storeResults(frame, ra, results, nresults)
end

local function protectedCall(context: any, kind: string, callee: any, args: any, handler: any): any
    local depth = #context.frames
    local savedCalls = context.calls
    local savedBaseCalls = context.baseCalls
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
        context.calls += 1
        local handlerOk, handlerValue = xpcall(function()
            return invokeHostValue(context, handler, handlerArgs)
        end, function(errorValue: any): any
            return errorValue
        end)
        context.calls -= 1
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
    context.calls = savedCalls
    context.baseCalls = savedBaseCalls
    return results
end

local function createContext(vm: any, environment: any, chunkName: string): any
    local context = {
        vm = vm,
        adapter = vm.adapter,
        mirror = vm.mirror,
        closures = vm.closures,
        builtinNames = vm.builtinNames,
        fastcalls = vm.fastcalls,
        fastpcalls = vm.fastpcalls,
        tableIterator = vm.tableIterator,
        nextIterator = vm.nextIterator,
        inextIterator = vm.inextIterator,
        environment = environment,
        chunkName = chunkName,
        source = errors.shortSource(chunkName),
        frames = {},
        handlerDepth = 0,
        -- Yieldability mirrors upstream nCcalls/baseCcalls; library calls into user code raise calls above baseCalls.
        calls = 0,
        baseCalls = 0,
    }
    context.raiseLibrary = function(body: string)
        raiseLibrary(context, body)
    end
    context.raiseUnlocated = function(body: string)
        error(errors.truncate(body), 0)
    end
    context.raiseWrapped = function(value: any)
        raiseWrapped(context, value)
    end
    context.raiseError = function(value: any, level: number)
        raiseErrorValue(context, value, level)
    end
    -- A call into user code from a library or metamethod boundary cannot yield.
    context.call = function(callee: any, args: any): any
        context.calls += 1
        local results = invokeHostValue(context, callee, args)
        context.calls -= 1
        return results
    end
    context.invoke = function(callee: any, args: any): any
        return invokeHostValue(context, callee, args)
    end
    context.protectedCall = function(kind: string, callee: any, args: any, handler: any): any
        return protectedCall(context, kind, callee, args, handler)
    end
    context.typeName = function(value: any): string
        return typeName(context, value)
    end
    context.getMetamethod = function(value: any, name: string): any
        return metamethod(context, value, name)
    end
    context.frameEnvironment = function(frame: any): any
        return frameEnvironment(context, frame)
    end
    context.closureEnvironment = function(closure: any): any
        return closureEnvironment(context, closure)
    end
    context.index = function(base: any, key: any): any
        return getTable(context, base, key)
    end
    context.lessThan = function(left: any, right: any): boolean
        return lessThan(context, left, right, false)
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
    if type(callee) ~= "function" then
        callee, args = resolveCallee(context, callee, args)
        metadata = context.closures[callee]
        if metadata ~= nil then
            pushFrame(context, metadata, args, base, nresults, false)
            return
        end
    end
    local results = invokeHostValue(context, callee, args)
    storeResults(frame, base, results, nresults)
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
            registers[a] = getTable(context, frameEnvironment(context, frame), name)
            nextPc = pc + 2
        elseif op == OP.SETGLOBAL then
            local name = constants[code[pc + 1] + 1]
            setTable(context, frameEnvironment(context, frame), name, registers[a])
            nextPc = pc + 2
        elseif op == OP.GETIMPORT then
            local imported = constants[decodeD(word) + 1]
            local environment = frameEnvironment(context, frame)
            if imported ~= nil and environments.isSafe(environment) then
                registers[a] = imported
            else
                local aux = code[pc + 1]
                local count = math.floor(aux / 2 ^ 30)
                local value = environment
                for index = 0, count - 1 do
                    local id = math.floor(aux / 2 ^ (20 - 10 * index)) % 1024
                    value = getTable(context, value, constants[id + 1])
                end
                registers[a] = value
            end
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
            local hint = code[pc + 1]
            if hint > 67108864 then
                raiseVm(context, errors.tableOverflow())
            end
            registers[a] = context.adapter.raw.create(hint)
            nextPc = pc + 2
        elseif op == OP.DUPTABLE then
            registers[a] = context.adapter.raw.clone(constants[decodeD(word) + 1])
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
            -- The closure lands in its register before the captures run, so a self-recursive closure captures itself.
            registers[a] = makeClosure(context, child, upvalues, frame.source, frameEnvironment(context, frame))
            local capturePc = pc + 1
            for index = 1, child.nups do
                local capture = code[capturePc]
                if captureKind(capture) == CAPTURE.REF then
                    upvalues[index] = getCell(frame, captureSlot(capture))
                else
                    upvalues[index] = captureCell(registers, metadata, capture)
                end
                capturePc += 1
            end
            nextPc = capturePc
        elseif op == OP.DUPCLOSURE then
            local descriptor = constants[decodeD(word) + 1]
            local child = descriptor.proto
            local metadata = context.closures[frame.closure]
            local environment = frameEnvironment(context, frame)
            local closure = descriptor.closure
            local reuse = closure ~= nil and descriptor.environment == environment
            if reuse then
                -- The candidate lands in its register first, so a self-recursive closure compares against itself.
                registers[a] = closure
                for index = 1, child.nups do
                    local capture = code[pc + index]
                    local kind = captureKind(capture)
                    local slot = captureSlot(capture)
                    local stored = context.closures[closure].upvalues[index]
                    local same
                    if kind == CAPTURE.VAL then
                        same = not stored.open and rawequal(stored.value, registers[slot])
                    elseif kind == CAPTURE.UPVAL then
                        same = rawequal(stored, metadata.upvalues[slot + 1])
                    else
                        error("luae: a shared closure captured a register by reference", 0)
                    end
                    if not same then
                        reuse = false
                        break
                    end
                end
            end
            if not reuse then
                local firstCapture = descriptor.closure == nil
                local upvalues = table.create(child.nups)
                -- The target register is filled before the captures run, so a self-recursive closure captures itself.
                closure = makeClosure(context, child, upvalues, frame.source, environment)
                registers[a] = closure
                for index = 1, child.nups do
                    upvalues[index] = captureCell(registers, metadata, code[pc + index])
                end
                -- Only the first capture set is compared later; a mismatch always duplicates.
                if firstCapture then
                    descriptor.closure = closure
                    descriptor.environment = environment
                end
            end
            registers[a] = closure
            nextPc = pc + 1 + child.nups
        elseif op == OP.NAMECALL then
            local name = constants[code[pc + 1] + 1]
            local object = registers[b]
            local method
            if type(object) == "table" then
                method = getTable(context, object, name)
            else
                method = metamethod(context, object, "__namecall")
                if method == nil then
                    method = getTable(context, object, name)
                end
            end
            if method == nil then
                raiseVm(context, errors.missingMethod(name, typeName(context, object)))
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
        elseif bytecode.isFastcall(op) and op ~= OP.FASTPCALL then
            local call = code[pc + 1 + c]
            local ra = math.floor(call / 256) % 256
            local nresults = math.floor(call / 16777216) % 256 - 1
            local callee = context.fastcalls[a]
            if
                callee ~= nil
                and rawequal(registers[ra], callee)
                and environments.isSafe(frameEnvironment(context, frame))
            then
                local args
                if op == OP.FASTCALL then
                    local nparams = math.floor(call / 65536) % 256 - 1
                    if nparams < 0 then
                        nparams = frame.top - (ra + 1)
                    end
                    args = { n = nparams }
                    for index = 1, nparams do
                        args[index] = registers[ra + index]
                    end
                elseif op == OP.FASTCALL1 then
                    args = { n = 1, [1] = registers[b] }
                elseif op == OP.FASTCALL2 then
                    args = { n = 2, [1] = registers[b], [2] = registers[code[pc + 1]] }
                elseif op == OP.FASTCALL2K then
                    args = { n = 2, [1] = registers[b], [2] = constants[code[pc + 1] + 1] }
                else
                    local aux = code[pc + 1]
                    local second = aux % 256
                    local third = math.floor(aux / 256) % 256
                    args = { n = 3, [1] = registers[b], [2] = registers[second], [3] = registers[third] }
                end
                frame.pc = pc + c + 2
                fastResults(context, frame, callee, args, ra, nresults)
                continue
            end
            nextPc = pc + (if op == OP.FASTCALL2 or op == OP.FASTCALL2K or op == OP.FASTCALL3 then 2 else 1)
        elseif op == OP.FASTPCALL then
            local call = code[pc + 1 + c]
            local ra = math.floor(call / 256) % 256
            local nresults = math.floor(call / 16777216) % 256 - 1
            local callee = context.fastpcalls[a]
            if
                callee ~= nil
                and rawequal(registers[ra], callee)
                and environments.isSafe(frameEnvironment(context, frame))
                and context.calls == context.baseCalls
            then
                local nparams = math.floor(call / 65536) % 256 - 1
                if nparams < 0 then
                    nparams = frame.top - (ra + 1)
                end
                local args = { n = nparams }
                for index = 1, nparams do
                    args[index] = registers[ra + index]
                end
                frame.pc = pc + c + 2
                fastResults(context, frame, callee, args, ra, nresults)
                continue
            end
            nextPc = pc + 1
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
            local result = registers[c]
            for index = c - 1, b, -1 do
                result = concatenate(context, registers[index], result)
            end
            registers[a] = result
        elseif op == OP.JUMP or op == OP.JUMPBACK then
            nextPc = pc + 1 + decodeD(word)
        elseif op == OP.JUMPX then
            nextPc = pc + 1 + decodeE(word)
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
            local matches = equal(context, registers[a], registers[aux])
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
        elseif bytecode.isJumpEqual(op) then
            local index, negated = bytecode.decodeJumpEqualAux(code[pc + 1])
            local value = registers[a]
            local matches
            if op == OP.JUMPXEQKNIL then
                matches = value == nil
            elseif op == OP.JUMPXEQKB then
                matches = type(value) == "boolean" and value == (index % 2 == 1)
            elseif op == OP.JUMPXEQKN then
                -- Numbers compare by value, so NaN never matches and negative zero matches zero.
                matches = type(value) == "number" and value == constants[index + 1]
            else
                matches = type(value) == "string" and value == constants[index + 1]
            end
            if negated then
                matches = not matches
            end
            nextPc = matches and (pc + 1 + decodeD(word)) or (pc + 2)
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
            prepareGenericLoop(context, registers, a)
            nextPc = pc + 1 + decodeD(word)
        elseif op == OP.FORGPREP_INEXT or op == OP.FORGPREP_NEXT then
            -- The call left (generator, state, index) in the three registers; the fast traversal only replaces it
            -- when the environment is safe, the generator is the real builtin and the state/index pair matches its protocol.
            local target = registers[a + 1]
            local expected = if op == OP.FORGPREP_INEXT then context.inextIterator else context.nextIterator
            local ready = rawequal(registers[a], expected) and type(target) == "table"
            if op == OP.FORGPREP_INEXT then
                ready = ready and registers[a + 2] == 0
            else
                ready = ready and registers[a + 2] == nil
            end
            if ready and environments.isSafe(frameEnvironment(context, frame)) then
                registers[a] = context.tableIterator
                registers[a + 1] = { target = target, mode = if op == OP.FORGPREP_INEXT then "ipairs" else "next" }
            elseif type(registers[a]) ~= "function" then
                raiseVm(context, errors.iterate(typeName(context, registers[a])))
            end
            nextPc = pc + 1 + decodeD(word)
        elseif op == OP.FORGLOOP then
            local aux = code[pc + 1]
            local count = aux % 256
            local iterator = registers[a]
            if iterator == context.tableIterator then
                local state = registers[a + 1]
                local key, value
                if state.mode == "next" then
                    local ok
                    ok, key, value = pcall(context.adapter.raw.next, state.target, registers[a + 2])
                    if not ok then
                        context.raiseUnlocated(errors.invalidKeyToNext())
                    end
                elseif state.mode == "ipairs" then
                    key = registers[a + 2] + 1
                    value = context.adapter.raw.get(state.target, key)
                else
                    local index = state.index
                    repeat
                        index += 1
                        if index > #state.keys then
                            break
                        end
                        key = state.keys[index]
                        value = context.adapter.raw.get(state.target, key)
                    until value ~= nil
                    state.index = index
                end
                if value == nil then
                    nextPc = pc + 2
                else
                    setGenericVariables(registers, a, count, key, value)
                    nextPc = pc + 1 + decodeD(word)
                end
            else
                local results = context.invoke(iterator, { n = 2, [1] = registers[a + 1], [2] = registers[a + 2] })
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

execute.createContext = createContext
execute.makeClosure = makeClosure
execute.pushFrame = pushFrame
execute.runFrames = runFrames
execute.invokeValue = invokeHostValue
execute.unwind = unwind

return execute
