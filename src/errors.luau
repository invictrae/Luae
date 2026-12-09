local errors = {}

local MAX_BODY = 511
local TRACEBACK_SIZE = 4096

function errors.shortSource(source: string): string
    local first = source:sub(1, 1)
    if first == "=" then
        local value = source:sub(2)
        if #value > 255 then
            value = value:sub(1, 255)
        end
        return value
    elseif first == "@" then
        local value = source:sub(2)
        if #value <= 255 then
            return value
        end
        return "..." .. value:sub(-252)
    end
    local newline = source:find("[\r\n]")
    local head
    local truncated = false
    if newline then
        head = source:sub(1, newline - 1)
        truncated = true
    else
        head = source
        if #head > 241 then
            head = head:sub(1, 241)
            truncated = true
        end
    end
    if truncated then
        head ..= "..."
    end
    return '[string "' .. head .. '"]'
end

function errors.truncate(body: string): string
    if #body > MAX_BODY then
        return body:sub(1, MAX_BODY)
    end
    return body
end

function errors.located(source: string, line: number, body: string): string
    return string.format("%s:%d: %s", source, line, body)
end

function errors.arithmetic(operation: string, left: string, right: string): string
    if left == right then
        return string.format("attempt to perform arithmetic (%s) on %s", operation, left)
    end
    return string.format("attempt to perform arithmetic (%s) on %s and %s", operation, left, right)
end

function errors.negate(operand: string): string
    return string.format("attempt to perform arithmetic (unm) on %s", operand)
end

function errors.compare(left: string, operation: string, right: string): string
    return string.format("attempt to compare %s %s %s", left, operation, right)
end

function errors.index(target: string, key: any, keyType: string?): string
    if type(key) == "string" and #key <= 64 then
        return string.format("attempt to index %s with '%s'", target, key)
    end
    return string.format("attempt to index %s with %s", target, keyType or type(key))
end

function errors.metamethodChain(name: string): string
    return string.format("'__%s' chain too long; possible loop", name)
end

function errors.lengthReturn(): string
    return "'__len' must return a number"
end

function errors.tostringReturn(): string
    return "'__tostring' must return a string"
end

function errors.metatableProtected(): string
    return "cannot change a protected metatable"
end

function errors.call(target: string): string
    return "attempt to call a " .. target .. " value"
end

function errors.missingMethod(name: string, target: string): string
    return string.format("attempt to call missing method '%s' of %s", name, target)
end

function errors.length(target: string): string
    return "attempt to get length of a " .. target .. " value"
end

function errors.concatenate(left: string, right: string): string
    return string.format("attempt to concatenate %s with %s", left, right)
end

function errors.iterate(target: string): string
    return "attempt to iterate over a " .. target .. " value"
end

function errors.invalidKeyToNext(): string
    return "invalid key to 'next'"
end

function errors.tableOverflow(): string
    return "table overflow"
end

function errors.concatValue(target: string, index: number): string
    return string.format("invalid value (%s) at index %d in table for 'concat'", target, index)
end

function errors.wrongArgumentCount(name: string): string
    return "wrong number of arguments to '" .. name .. "'"
end

function errors.tooManyUnpackResults(): string
    return "too many results to unpack"
end

function errors.forValue(name: string, actual: string): string
    return string.format("invalid 'for' %s (number expected, got %s)", name, actual)
end

function errors.tableIndexNil(): string
    return "table index is nil"
end

function errors.tableIndexNaN(): string
    return "table index is NaN"
end

function errors.readonlyTable(): string
    return "attempt to modify a readonly table"
end

function errors.tableModifiedDuringSort(): string
    return "table modified during sorting"
end

function errors.invalidOrderFunction(): string
    return "invalid order function for sorting"
end

function errors.stackOverflow(): string
    return "stack overflow"
end

function errors.errorInErrorHandling(): string
    return "error in error handling"
end

function errors.yieldBoundary(): string
    return "attempt to yield across metamethod/C-call boundary"
end

function errors.cannotResume(status: string): string
    return "cannot resume " .. status .. " coroutine"
end

function errors.cannotClose(status: string): string
    return "cannot close " .. status .. " coroutine"
end

function errors.cannotRegisterFinalizerDead(): string
    return "cannot register a finalizer on dead coroutine"
end

function errors.cannotRunFinalizersFromWrap(): string
    return "cannot run finalizers from a wrapped coroutine"
end

function errors.threadYielded(): string
    return "thread yielded unexpectedly"
end

function errors.missingArgument(index: number): string
    return string.format("missing argument #%d", index)
end

function errors.missingArgumentExpectedUnnamed(index: number, expected: string): string
    return string.format("missing argument #%d (%s expected)", index, expected)
end

function errors.invalidArgumentTypeUnnamed(index: number, expected: string, actual: string): string
    return string.format("invalid argument #%d (%s expected, got %s)", index, expected, actual)
end

function errors.missingArgumentExpected(index: number, name: string, expected: string): string
    return string.format("missing argument #%d to '%s' (%s expected)", index, name, expected)
end

function errors.invalidArgument(index: number, name: string, detail: string): string
    return string.format("invalid argument #%d to '%s' (%s)", index, name, detail)
end

function errors.invalidArgumentType(index: number, name: string, expected: string, actual: string): string
    return string.format("invalid argument #%d to '%s' (%s expected, got %s)", index, name, expected, actual)
end

function errors.assertionFailed(): string
    return "assertion failed!"
end

function errors.hostTraceback(frames: { any }): string
    local parts = {}
    local size = 0
    local function append(text: string): boolean
        local count = #text
        if size + count >= TRACEBACK_SIZE then
            count = TRACEBACK_SIZE - size - 1
            if count > 0 then
                parts[#parts + 1] = text:sub(1, count)
                size += count
            end
            return false
        end
        parts[#parts + 1] = text
        size += count
        return true
    end

    local depth = #frames
    local index = depth
    local printed = 0
    while index >= 1 do
        local frame = frames[index]
        local text = frame.source
        if frame.line > 0 then
            text ..= ":" .. frame.line
        end
        if frame.name ~= nil and frame.name ~= "" then
            text ..= " function " .. frame.name
        end
        if not append(text .. "\n") then
            break
        end
        printed += 1
        if depth > 20 and printed == 10 then
            if not append(string.format("... (+%d frames)\n", depth - 20)) then
                break
            end
            index = 10
        else
            index -= 1
        end
    end
    return table.concat(parts)
end

-- debug.traceback skips C frames and never compacts or truncates.
function errors.debugTraceback(frames: { any }, level: number, message: string?): string
    local parts = {}
    if message ~= nil then
        parts[#parts + 1] = message .. "\n"
    end
    local index = #frames - level
    while index >= 1 do
        local frame = frames[index]
        if frame.kind ~= "c" then
            local text = frame.source
            if frame.line > 0 then
                text ..= ":" .. frame.line
            end
            if frame.name ~= nil and frame.name ~= "" then
                text ..= " function " .. frame.name
            end
            parts[#parts + 1] = text .. "\n"
        end
        index -= 1
    end
    return table.concat(parts)
end

return errors
