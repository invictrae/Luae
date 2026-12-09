-- Lua 5.1 pattern engine with Luau's %f and %b forms, ported from lstrlib.cpp.
local pattern = {}

local MAX_CAPTURES = 32
-- LUAI_MAXCCALLS bounds the recursive match depth upstream.
local MAX_DEPTH = 200
local CAP_UNFINISHED = -1
local CAP_POSITION = -2
local SPECIALS = "^$*+?.([%-"
local SPECIAL_BYTES = {}
for index = 1, #SPECIALS do
    SPECIAL_BYTES[SPECIALS:byte(index)] = true
end

local function isAlpha(c: number): boolean
    return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
end

local function isDigit(c: number): boolean
    return c >= 48 and c <= 57
end

local function isLower(c: number): boolean
    return c >= 97 and c <= 122
end

local function isUpper(c: number): boolean
    return c >= 65 and c <= 90
end

local function isSpace(c: number): boolean
    return c == 32 or (c >= 9 and c <= 13)
end

local function isControl(c: number): boolean
    return c < 32 or c == 127
end

local function isGraph(c: number): boolean
    return c > 32 and c < 127
end

local function isPunct(c: number): boolean
    return isGraph(c) and not isAlpha(c) and not isDigit(c)
end

local function isXdigit(c: number): boolean
    return isDigit(c) or (c >= 65 and c <= 70) or (c >= 97 and c <= 102)
end

-- C locale classification: only ASCII bytes carry a class.
local function matchClass(c: number, cl: number): boolean
    local lower = cl
    if isUpper(cl) then
        lower = cl + 32
    end
    local result
    if lower == 97 then
        result = isAlpha(c)
    elseif lower == 99 then
        result = isControl(c)
    elseif lower == 100 then
        result = isDigit(c)
    elseif lower == 103 then
        result = isGraph(c)
    elseif lower == 108 then
        result = isLower(c)
    elseif lower == 112 then
        result = isPunct(c)
    elseif lower == 115 then
        result = isSpace(c)
    elseif lower == 117 then
        result = isUpper(c)
    elseif lower == 119 then
        result = isAlpha(c) or isDigit(c)
    elseif lower == 120 then
        result = isXdigit(c)
    elseif lower == 122 then
        result = c == 0
    else
        return cl == c
    end
    return if isLower(cl) then result else not result
end

local function createMatcher(vm: any, subject: string, patternText: string): any
    local adapter = vm.adapter
    return {
        vm = vm,
        byte = adapter.string.byte,
        sub = adapter.string.sub,
        tostring = adapter.number.tostring,
        subject = subject,
        patternText = patternText,
        srcLen = #subject,
        patLen = #patternText,
        level = 0,
        captures = {},
        depth = MAX_DEPTH,
    }
end

local function raise(ms: any, body: string): never
    ms.vm.raiseLibrary(body)
end

local function patternByte(ms: any, index: number): number
    return ms.byte(ms.patternText, index) or 0
end

local function subjectByte(ms: any, index: number): number
    return ms.byte(ms.subject, index) or 0
end

local function resetMatch(ms: any)
    ms.level = 0
    ms.depth = MAX_DEPTH
end

-- Returns the pattern index one past the class that starts at p.
local function classEnd(ms: any, p: number): number
    local c = patternByte(ms, p)
    p += 1
    if c == 37 then
        if p > ms.patLen then
            raise(ms, "malformed pattern (ends with '%')")
        end
        return p + 1
    elseif c == 91 then
        if patternByte(ms, p) == 94 then
            p += 1
        end
        while true do
            if p > ms.patLen then
                raise(ms, "malformed pattern (missing ']')")
            end
            local cc = patternByte(ms, p)
            p += 1
            if cc == 37 and p <= ms.patLen then
                p += 1
            end
            if patternByte(ms, p) == 93 then
                return p + 1
            end
        end
    end
    return p
end

-- ec is the index of the closing bracket.
local function matchBracketClass(ms: any, c: number, p: number, ec: number): boolean
    local signal = true
    if patternByte(ms, p + 1) == 94 then
        signal = false
        p += 1
    end
    p += 1
    while p < ec do
        local pc = patternByte(ms, p)
        if pc == 37 then
            p += 1
            if matchClass(c, patternByte(ms, p)) then
                return signal
            end
        elseif patternByte(ms, p + 1) == 45 and p + 2 < ec then
            p += 2
            if patternByte(ms, p - 2) <= c and c <= patternByte(ms, p) then
                return signal
            end
        elseif pc == c then
            return signal
        end
        p += 1
    end
    return not signal
end

local function singleMatch(ms: any, s: number, p: number, ep: number): boolean
    if s > ms.srcLen then
        return false
    end
    local c = subjectByte(ms, s)
    local pc = patternByte(ms, p)
    if pc == 46 then
        return true
    elseif pc == 37 then
        return matchClass(c, patternByte(ms, p + 1))
    elseif pc == 91 then
        return matchBracketClass(ms, c, p, ep - 1)
    end
    return pc == c
end

local function matchBalance(ms: any, s: number, p: number): number?
    if p >= ms.patLen then
        raise(ms, "malformed pattern (missing arguments to '%b')")
    end
    local open = patternByte(ms, p)
    if subjectByte(ms, s) ~= open then
        return nil
    end
    local close = patternByte(ms, p + 1)
    local count = 1
    s += 1
    while s <= ms.srcLen do
        local c = subjectByte(ms, s)
        if c == close then
            count -= 1
            if count == 0 then
                return s + 1
            end
        elseif c == open then
            count += 1
        end
        s += 1
    end
    return nil
end

local match

local function maxExpand(ms: any, s: number, p: number, ep: number): number?
    local count = 0
    while singleMatch(ms, s + count, p, ep) do
        count += 1
    end
    while count >= 0 do
        local result = match(ms, s + count, ep + 1)
        if result ~= nil then
            return result
        end
        count -= 1
    end
    return nil
end

local function minExpand(ms: any, s: number, p: number, ep: number): number?
    while true do
        local result = match(ms, s, ep + 1)
        if result ~= nil then
            return result
        end
        if not singleMatch(ms, s, p, ep) then
            return nil
        end
        s += 1
    end
end

local function checkCapture(ms: any, l: number): number
    l -= 49
    if l < 0 or l >= ms.level or ms.captures[l].len == CAP_UNFINISHED then
        raise(ms, string.format("invalid capture index %%%d", l + 1))
    end
    return l
end

local function captureToClose(ms: any): number
    local level = ms.level - 1
    while level >= 0 do
        if ms.captures[level].len == CAP_UNFINISHED then
            return level
        end
        level -= 1
    end
    raise(ms, "invalid pattern capture")
end

local function startCapture(ms: any, s: number, p: number, what: number): number?
    local level = ms.level
    if level >= MAX_CAPTURES then
        raise(ms, "too many captures")
    end
    ms.captures[level] = { init = s, len = what }
    ms.level = level + 1
    local result = match(ms, s, p)
    if result == nil then
        ms.level -= 1
    end
    return result
end

local function endCapture(ms: any, s: number, p: number): number?
    local level = captureToClose(ms)
    local capture = ms.captures[level]
    capture.len = s - capture.init
    local result = match(ms, s, p)
    if result == nil then
        capture.len = CAP_UNFINISHED
    end
    return result
end

local function matchCapture(ms: any, s: number, l: number): number?
    l = checkCapture(ms, l)
    local capture = ms.captures[l]
    local len = capture.len
    if len < 0 or ms.srcLen - s + 1 < len then
        return nil
    end
    if ms.sub(ms.subject, capture.init, capture.init + len - 1) == ms.sub(ms.subject, s, s + len - 1) then
        return s + len
    end
    return nil
end

match = function(ms: any, s: number, p: number): number?
    if ms.depth == 0 then
        raise(ms, "pattern too complex")
    end
    ms.depth -= 1
    local result
    while true do
        if p > ms.patLen then
            result = s
            break
        end
        local pc = patternByte(ms, p)
        local fallback = false
        if pc == 40 then
            if patternByte(ms, p + 1) == 41 then
                result = startCapture(ms, s, p + 2, CAP_POSITION)
            else
                result = startCapture(ms, s, p + 1, CAP_UNFINISHED)
            end
            break
        elseif pc == 41 then
            result = endCapture(ms, s, p + 1)
            break
        elseif pc == 36 and p == ms.patLen then
            result = if s == ms.srcLen + 1 then s else nil
            break
        elseif pc == 37 then
            local op = patternByte(ms, p + 1)
            if op == 98 then
                local nextS = matchBalance(ms, s, p + 2)
                if nextS == nil then
                    result = nil
                    break
                end
                s = nextS
                p += 4
            elseif op == 102 then
                p += 2
                if patternByte(ms, p) ~= 91 then
                    raise(ms, "missing '[' after '%f' in pattern")
                end
                local ep = classEnd(ms, p)
                local previous = if s == 1 then 0 else subjectByte(ms, s - 1)
                if
                    not matchBracketClass(ms, previous, p, ep - 1)
                    and matchBracketClass(ms, subjectByte(ms, s), p, ep - 1)
                then
                    p = ep
                else
                    result = nil
                    break
                end
            elseif op >= 48 and op <= 57 then
                local nextS = matchCapture(ms, s, op)
                if nextS == nil then
                    result = nil
                    break
                end
                s = nextS
                p += 2
            else
                fallback = true
            end
        else
            fallback = true
        end
        if fallback then
            local ep = classEnd(ms, p)
            local suffix = patternByte(ms, ep)
            if not singleMatch(ms, s, p, ep) then
                if suffix == 42 or suffix == 63 or suffix == 45 then
                    p = ep + 1
                    continue
                end
                result = nil
                break
            elseif suffix == 63 then
                local nextS = match(ms, s + 1, ep + 1)
                if nextS ~= nil then
                    result = nextS
                    break
                end
                p = ep + 1
                continue
            elseif suffix == 43 or suffix == 42 then
                if suffix == 43 then
                    s += 1
                end
                result = maxExpand(ms, s, p, ep)
                break
            elseif suffix == 45 then
                result = minExpand(ms, s, p, ep)
                break
            end
            s += 1
            p = ep
        end
    end
    ms.depth += 1
    return result
end

local function pushOneCapture(ms: any, index: number, s: number, e: number): any
    if index >= ms.level then
        if index == 0 then
            return ms.sub(ms.subject, s, e - 1)
        end
        raise(ms, "invalid capture index")
    end
    local capture = ms.captures[index]
    local len = capture.len
    if len == CAP_UNFINISHED then
        raise(ms, "unfinished capture")
    end
    if len == CAP_POSITION then
        return capture.init
    end
    return ms.sub(ms.subject, capture.init, capture.init + len - 1)
end

local function pushCaptures(ms: any, s: number?, e: number?): { any }
    local count = if ms.level == 0 and s ~= nil then 1 else ms.level
    local results = { n = count }
    for index = 0, count - 1 do
        results[index + 1] = pushOneCapture(ms, index, s, e)
    end
    return results
end

local function hasNoSpecials(patternText: string): boolean
    for index = 1, #patternText do
        if SPECIAL_BYTES[patternText:byte(index)] then
            return false
        end
    end
    return true
end

local function findPlain(subject: string, init: number, patternText: string): number?
    local length = #patternText
    if length == 0 then
        return init
    end
    local last = #subject - length + 1
    for index = init, last do
        if subject:sub(index, index + length - 1) == patternText then
            return index
        end
    end
    return nil
end

local function findAux(
    vm: any,
    find: boolean,
    subject: string,
    patternText: string,
    init: number,
    plain: boolean
): { any }
    if init < 0 then
        init += #subject + 1
    end
    if init < 1 then
        init = 1
    end
    if init > #subject + 1 then
        return { n = 1, [1] = nil }
    end
    if find and (plain or hasNoSpecials(patternText)) then
        local found = findPlain(subject, init, patternText)
        if found == nil then
            return { n = 1, [1] = nil }
        end
        return { n = 2, [1] = found, [2] = found + #patternText - 1 }
    end
    local ms = createMatcher(vm, subject, patternText)
    local p = 1
    local anchor = false
    if patternByte(ms, 1) == 94 then
        anchor = true
        p = 2
    end
    local s = init
    while true do
        resetMatch(ms)
        local e = match(ms, s, p)
        if e ~= nil then
            if find then
                local results = { n = 2 + ms.level }
                results[1] = s
                results[2] = e - 1
                for index = 0, ms.level - 1 do
                    results[index + 3] = pushOneCapture(ms, index, nil, nil)
                end
                return results
            end
            return pushCaptures(ms, s, e)
        end
        if anchor or s >= ms.srcLen + 1 then
            break
        end
        s += 1
    end
    return { n = 1, [1] = nil }
end

function pattern.find(vm: any, subject: string, patternText: string, init: number, plain: boolean): { any }
    return findAux(vm, true, subject, patternText, init, plain)
end

function pattern.match(vm: any, subject: string, patternText: string, init: number): { any }
    return findAux(vm, false, subject, patternText, init, false)
end

-- The iterator keeps its own zero-based offset, like the upvalue gmatch_aux reads.
function pattern.gmatch(subject: string, patternText: string): any
    local position = 0
    return function(context: any): { any }
        local ms = createMatcher(context, subject, patternText)
        local s = position + 1
        while s <= ms.srcLen + 1 do
            resetMatch(ms)
            local e = match(ms, s, 1)
            if e ~= nil then
                local newstart = e - 1
                if e == s then
                    newstart += 1
                end
                position = newstart
                return pushCaptures(ms, s, e)
            end
            s += 1
        end
        return { n = 0 }
    end
end

local function appendReplacement(ms: any, out: { string }, s: number, e: number, value: any)
    if value == nil or value == false then
        out[#out + 1] = ms.sub(ms.subject, s, e - 1)
    elseif type(value) == "string" then
        out[#out + 1] = value
    elseif type(value) == "number" then
        out[#out + 1] = ms.tostring(value)
    else
        raise(ms, "invalid replacement value (a " .. ms.vm.typeName(value) .. ")")
    end
end

local function addString(ms: any, out: { string }, s: number, e: number, replacement: any)
    local text = replacement
    if type(text) == "number" then
        text = ms.tostring(text)
    end
    local length = #text
    local position = 1
    while position <= length do
        local percent = text:find("%", position, true)
        if percent == nil then
            out[#out + 1] = text:sub(position)
            break
        end
        if percent > position then
            out[#out + 1] = text:sub(position, percent - 1)
        end
        position = percent + 1
        if position > length then
            raise(ms, "invalid use of '%' in replacement string")
        end
        local code = text:byte(position)
        if code >= 48 and code <= 57 then
            if code == 48 then
                out[#out + 1] = ms.sub(ms.subject, s, e - 1)
            else
                local value = pushOneCapture(ms, code - 49, s, e)
                if type(value) == "number" then
                    out[#out + 1] = ms.tostring(value)
                else
                    out[#out + 1] = value
                end
            end
        elseif code == 37 then
            out[#out + 1] = "%"
        else
            raise(ms, "invalid use of '%' in replacement string")
        end
        position += 1
    end
end

local function appendValue(ms: any, out: { string }, s: number, e: number, replacement: any)
    local kind = type(replacement)
    if kind == "function" then
        local results = ms.vm.call(replacement, pushCaptures(ms, s, e))
        appendReplacement(ms, out, s, e, results[1])
    elseif kind == "table" then
        appendReplacement(ms, out, s, e, ms.vm.index(replacement, pushOneCapture(ms, 0, s, e)))
    else
        addString(ms, out, s, e, replacement)
    end
end

function pattern.gsub(vm: any, subject: string, patternText: string, replacement: any, max: number): { any }
    local ms = createMatcher(vm, subject, patternText)
    local out = {}
    local p = 1
    local anchor = false
    if patternByte(ms, 1) == 94 then
        anchor = true
        p = 2
    end
    local count = 0
    local s = 1
    while count < max do
        resetMatch(ms)
        local e = match(ms, s, p)
        if e ~= nil then
            count += 1
            appendValue(ms, out, s, e, replacement)
        end
        if e ~= nil and e > s then
            s = e
        elseif s <= ms.srcLen then
            out[#out + 1] = ms.sub(subject, s, s)
            s += 1
        else
            break
        end
        if anchor then
            break
        end
    end
    out[#out + 1] = ms.sub(subject, s)
    return { n = 2, [1] = table.concat(out), [2] = count }
end

return pattern
