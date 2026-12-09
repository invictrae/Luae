local errors = require("../errors")
local execute = require("./execute")

local thread = {}

-- A thread body reports back through a private sentinel so error objects never cross the host resume boundary.
local function finish(record: any, ok: boolean, results: any): ...any
    record.state = "dead"
    if not ok then
        record.errored = true
        record.error = results[1]
        record.traceback = errors.hostTraceback(record.context.frames)
    end
    return record.done, ok, results
end

local function runCoroutineBody(record: any, ...: any): ...any
    local args = table.pack(...)
    local ok, results = xpcall(function()
        return execute.invokeValue(record.context, record.fn, args)
    end, function(value: any): any
        return table.pack(value)
    end)
    return finish(record, ok, results)
end

local function runMainBody(record: any): ...any
    local ok, results = xpcall(function()
        return execute.runFrames(record.context)
    end, function(value: any): any
        return table.pack(value)
    end)
    return finish(record, ok, results)
end

local function newRecord(vm: any, environment: any, chunkName: string, main: boolean): any
    return {
        vm = vm,
        main = main,
        state = if main then "running" else "suspended",
        context = execute.createContext(vm, environment, chunkName),
        finalizers = {},
        errored = false,
        done = {},
    }
end

local function register(record: any, body: () -> ...any): any
    local value = record.vm.adapter.thread.create(body)
    record.value = value
    if not record.main then
        record.vm.threads[value] = record
    end
    return value
end

local function statusOf(vm: any, record: any): string
    if record == vm.current then
        return "running"
    end
    return record.state
end

local function packFrom(source: any, first: number): { any }
    local packed = { n = source.n - first + 1 }
    for index = first, source.n do
        packed[index - first + 1] = source[index]
    end
    return packed
end

local function packWithPrefix(value: any, source: any): { any }
    local packed = { n = source.n + 1, [1] = value }
    for index = 1, source.n do
        packed[index + 1] = source[index]
    end
    return packed
end

local function runFinalizers(vm: any, record: any, status: string, values: any): (boolean, any)
    local callbacks = record.finalizers
    record.finalizers = {}
    local context = vm.current.context
    for index = #callbacks, 1, -1 do
        local args = packWithPrefix(status, values)
        local depth = #context.frames
        local ok, result = xpcall(function()
            return execute.invokeValue(context, callbacks[index], args)
        end, function(value: any): any
            return value
        end)
        if not ok then
            execute.unwind(context, depth)
            return false, result
        end
    end
    return true, nil
end

local function resumeRecord(context: any, record: any, args: any, wrap: boolean): { any }
    local vm = context.vm
    local status = statusOf(vm, record)
    if status ~= "suspended" then
        local message = errors.cannotResume(status)
        if wrap then
            context.raiseWrapped(message)
        end
        return { n = 2, [1] = false, [2] = message }
    end

    local target = record.context
    target.calls = context.calls + 1
    target.baseCalls = target.calls
    record.state = "running"
    local resumer = vm.current
    resumer.state = "normal"
    vm.current = record
    local raw = table.pack(vm.adapter.thread.resume(record.value, table.unpack(args, 1, args.n)))
    vm.current = resumer
    resumer.state = "running"

    local values
    local concluded = false
    if raw[2] == record.done then
        concluded = true
        values = raw[4]
    else
        values = packFrom(raw, 2)
        -- Host code (a capability) can yield without going through operations.yield.
        record.state = "suspended"
    end
    if not raw[1] then
        concluded = true
        record.state = "dead"
        record.errored = true
        record.error = raw[2]
    end

    if concluded and #record.finalizers > 0 then
        if wrap then
            record.finalizers = {}
            context.raiseWrapped(errors.cannotRunFinalizersFromWrap())
        end
        local ok, finalError = runFinalizers(vm, record, if record.errored then "error" else "finished", values)
        if not ok then
            if wrap then
                context.raiseWrapped(finalError)
            end
            return { n = 2, [1] = false, [2] = finalError }
        end
    end

    if record.errored then
        if wrap then
            context.raiseWrapped(record.error)
        end
        return { n = 2, [1] = false, [2] = record.error }
    end
    if wrap then
        return values
    end
    return packWithPrefix(true, values)
end

local operations = {}

function operations.create(context: any, fn: any): any
    local record = newRecord(context.vm, context.environment, context.chunkName, false)
    record.fn = fn
    register(record, function(...: any): ...any
        return runCoroutineBody(record, ...)
    end)
    return record
end

operations.resume = resumeRecord

function operations.status(context: any, record: any): string
    return statusOf(context.vm, record)
end

function operations.running(context: any): any
    local record = context.vm.current
    if record == nil or record.main then
        return nil
    end
    return record.value
end

function operations.isyieldable(context: any): boolean
    return context.calls == context.baseCalls
end

function operations.yield(context: any, args: any): { any }
    if context.calls ~= context.baseCalls then
        context.raiseUnlocated(errors.yieldBoundary())
    end
    local record = context.vm.current
    record.state = "suspended"
    local results = table.pack(context.vm.adapter.thread.yield(table.unpack(args, 1, args.n)))
    record.state = "running"
    return results
end

function operations.close(context: any, record: any): { any }
    local vm = context.vm
    local status = statusOf(vm, record)
    if status ~= "dead" and status ~= "suspended" then
        context.raiseLibrary(errors.cannotClose(status))
    end
    if record.state == "dead" then
        local errored = record.errored
        local value = record.error
        execute.unwind(record.context, 0)
        record.errored = false
        record.error = nil
        if errored then
            return { n = 2, [1] = false, [2] = value }
        end
        return { n = 1, [1] = true }
    end
    record.state = "dead"
    execute.unwind(record.context, 0)
    if #record.finalizers > 0 then
        local ok, finalError = runFinalizers(vm, record, "cancelled", { n = 0 })
        if not ok then
            return { n = 2, [1] = false, [2] = finalError }
        end
    end
    return { n = 1, [1] = true }
end

function operations.addFinalizer(context: any, record: any, callback: any)
    if statusOf(context.vm, record) == "dead" then
        context.raiseUnlocated(errors.cannotRegisterFinalizerDead())
    end
    record.finalizers[#record.finalizers + 1] = callback
end

function thread.install(): { [string]: any }
    return operations
end

function thread.run(vm: any, module: any, environment: any, chunkName: string, args: any): (any?, any?, string?)
    local record = newRecord(vm, environment, chunkName, true)
    local proto = module.protos[module.main + 1]
    local frame = execute.pushFrame(record.context, { proto = proto }, args, 0, -1, true)
    frame.closure = execute.makeClosure(record.context, proto, {}, record.context.source, environment)
    record.context.calls = 1
    record.context.baseCalls = 1
    local value = register(record, function(): ...any
        return runMainBody(record)
    end)
    local previous = vm.current
    vm.current = record
    local raw = table.pack(vm.adapter.thread.resume(value))
    vm.current = previous
    if not raw[1] then
        return nil, raw[2], record.traceback
    end
    if raw[2] ~= record.done then
        return nil, errors.threadYielded(), errors.hostTraceback(record.context.frames)
    end
    if raw[3] then
        return raw[4]
    end
    return nil, record.error, record.traceback
end

return thread
