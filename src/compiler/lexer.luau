local lexer = {}

local KEYWORDS = {
    ["and"] = true,
    ["break"] = true,
    ["do"] = true,
    ["else"] = true,
    ["elseif"] = true,
    ["end"] = true,
    ["false"] = true,
    ["for"] = true,
    ["function"] = true,
    ["if"] = true,
    ["in"] = true,
    ["local"] = true,
    ["nil"] = true,
    ["not"] = true,
    ["or"] = true,
    ["repeat"] = true,
    ["return"] = true,
    ["then"] = true,
    ["true"] = true,
    ["until"] = true,
    ["while"] = true,
}

local SYMBOLS = {
    ["..."] = true,
    ["..="] = true,
    ["//="] = true,
    ["+="] = true,
    ["-="] = true,
    ["*="] = true,
    ["/="] = true,
    ["%="] = true,
    ["^="] = true,
    ["~="] = true,
    ["=="] = true,
    ["<="] = true,
    [">="] = true,
    ["::"] = true,
    [".."] = true,
    ["//"] = true,
    ["+"] = true,
    ["-"] = true,
    ["*"] = true,
    ["/"] = true,
    ["%"] = true,
    ["^"] = true,
    ["#"] = true,
    ["<"] = true,
    [">"] = true,
    ["="] = true,
    ["("] = true,
    [")"] = true,
    ["{"] = true,
    ["}"] = true,
    ["["] = true,
    ["]"] = true,
    [";"] = true,
    [","] = true,
    ["."] = true,
    [":"] = true,
    ["|"] = true,
    ["&"] = true,
    ["?"] = true,
    ["->"] = true,
}

local ESCAPES = {
    a = "\a",
    b = "\b",
    f = "\f",
    n = "\n",
    r = "\r",
    t = "\t",
    v = "\v",
    ["\\"] = "\\",
    ['"'] = '"',
    ["'"] = "'",
}

export type Diagnostic = {
    line: number,
    message: string,
}

local function isNameStart(character: string): boolean
    return character:match("[A-Za-z_]") ~= nil
end

local function isNameContinue(character: string): boolean
    return character:match("[A-Za-z0-9_]") ~= nil
end

local function malformed(line: number, message: string): never
    error({ line = line, message = message }, 0)
end

local function cleanUnderscores(text: string): string
    return (text:gsub("_", ""))
end

local function encodeUtf8(code: number): string?
    if code < 0x80 then
        return string.char(code)
    elseif code < 0x800 then
        return string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64)
    elseif code < 0x10000 then
        return string.char(0xE0 + math.floor(code / 4096), 0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
    elseif code < 0x110000 then
        return string.char(
            0xF0 + math.floor(code / 262144),
            0x80 + math.floor(code / 4096) % 64,
            0x80 + math.floor(code / 64) % 64,
            0x80 + code % 64
        )
    end
    return nil
end

local function lexNumber(source: string, index: number, line: number): (number, number)
    local start = index
    local first = source:sub(index, index + 1)
    local value: number?
    if first == "0x" or first == "0X" then
        index += 2
        local digitsStart = index
        while index <= #source and source:sub(index, index):match("[0-9a-fA-F_]") do
            index += 1
        end
        local digits = cleanUnderscores(source:sub(digitsStart, index - 1))
        if digits == "" then
            malformed(line, "Malformed number")
        end
        value = tonumber(digits, 16)
    elseif first == "0b" or first == "0B" then
        index += 2
        local digitsStart = index
        while index <= #source and source:sub(index, index):match("[01_]") do
            index += 1
        end
        local digits = cleanUnderscores(source:sub(digitsStart, index - 1))
        if digits == "" then
            malformed(line, "Malformed number")
        end
        value = 0
        for position = 1, #digits do
            value = (value :: number) * 2 + (if digits:sub(position, position) == "1" then 1 else 0)
        end
    else
        while index <= #source and source:sub(index, index):match("[0-9_]") do
            index += 1
        end
        if source:sub(index, index) == "." and source:sub(index + 1, index + 1) ~= "." then
            index += 1
            while index <= #source and source:sub(index, index):match("[0-9_]") do
                index += 1
            end
        end
        local exponent = source:sub(index, index)
        if exponent == "e" or exponent == "E" then
            index += 1
            local sign = source:sub(index, index)
            if sign == "+" or sign == "-" then
                index += 1
            end
            local digitsStart = index
            while index <= #source and source:sub(index, index):match("[0-9_]") do
                index += 1
            end
            if index == digitsStart then
                malformed(line, "Malformed number")
            end
        end
        value = tonumber(cleanUnderscores(source:sub(start, index - 1)))
    end
    if value == nil then
        malformed(line, "Malformed number")
    end
    if isNameContinue(source:sub(index, index + 1):sub(1, 1)) then
        malformed(line, "Malformed number")
    end
    return value, index
end

local function decodeEscape(source: string, index: number, line: number): (string, number, number)
    local escaped = source:sub(index + 1, index + 1)
    if escaped == "" then
        malformed(line, "Unterminated string")
    elseif escaped == "z" then
        index += 2
        while index <= #source do
            local following = source:sub(index, index)
            if following == " " or following == "\t" or following == "\r" or following == "\v" or following == "\f" then
                index += 1
            elseif following == "\n" then
                line += 1
                index += 1
            else
                break
            end
        end
        return "", index, line
    elseif escaped == "\n" then
        return "\n", index + 2, line + 1
    elseif escaped == "\r" then
        if source:sub(index + 2, index + 2) == "\n" then
            return "\n", index + 3, line + 1
        end
        return "\n", index + 2, line
    elseif escaped == "x" then
        local digits = source:sub(index + 2, index + 3)
        if not digits:match("^%x%x$") then
            malformed(line, "String literal contains malformed escape sequence")
        end
        return string.char(tonumber(digits, 16) :: number), index + 4, line
    elseif escaped == "u" then
        if source:sub(index + 2, index + 2) ~= "{" then
            malformed(line, "String literal contains malformed escape sequence")
        end
        local close = source:find("}", index + 3, true)
        if close == nil then
            malformed(line, "String literal contains malformed escape sequence")
        end
        local digits = source:sub(index + 3, close - 1)
        if digits == "" or #digits > 16 or not digits:match("^%x+$") then
            malformed(line, "String literal contains malformed escape sequence")
        end
        local encoded = encodeUtf8(tonumber(digits, 16) :: number)
        if encoded == nil then
            malformed(line, "String literal contains malformed escape sequence")
        end
        return encoded, close + 1, line
    elseif escaped:match("%d") then
        local digits = source:sub(index + 1, index + 3):match("^%d%d?%d?") :: string
        local value = tonumber(digits) :: number
        if value > 255 then
            malformed(line, "String literal contains malformed escape sequence")
        end
        return string.char(value), index + 1 + #digits, line
    elseif ESCAPES[escaped] ~= nil then
        return ESCAPES[escaped], index + 2, line
    else
        return escaped, index + 2, line
    end
end

local function lexQuotedString(source: string, index: number, line: number): (string, number, number)
    local quote = source:sub(index, index)
    local startLine = line
    index += 1
    local parts = {}
    local start = index
    while index <= #source do
        local current = source:sub(index, index)
        if current == quote then
            parts[#parts + 1] = source:sub(start, index - 1)
            return table.concat(parts), index + 1, line
        elseif current == "\n" or current == "\r" then
            malformed(startLine, "Unterminated string")
        elseif current == "\\" then
            parts[#parts + 1] = source:sub(start, index - 1)
            local text, nextIndex, nextLine = decodeEscape(source, index, line)
            parts[#parts + 1] = text
            index = nextIndex
            line = nextLine
            start = index
        else
            index += 1
        end
    end
    malformed(startLine, "Unterminated string")
end

local function longBracketOpen(source: string, index: number): number?
    if source:sub(index + 1, index + 1) == "[" then
        return 0
    end
    if source:sub(index + 1, index + 1) ~= "=" then
        return nil
    end
    local separator = index + 1
    while source:sub(separator, separator) == "=" do
        separator += 1
    end
    if source:sub(separator, separator) == "[" then
        return separator - index - 1
    end
    return nil
end

local function normalizeLongString(raw: string): string
    local start = 1
    if raw:sub(1, 2) == "\r\n" then
        start = 3
    elseif raw:sub(1, 1) == "\n" then
        start = 2
    end
    return (raw:sub(start):gsub("\r\n", "\n"))
end

local function lexLongString(source: string, index: number, separator: number, line: number): (string, number, number)
    local contentStart = index + separator + 2
    local scan = contentStart
    local length = #source
    while scan <= length do
        local bracket = source:find("]", scan, true)
        if bracket == nil then
            break
        end
        local close = bracket + separator + 1
        if source:sub(close, close) == "]" and source:sub(bracket + 1, close - 1) == string.rep("=", separator) then
            local raw = source:sub(contentStart, bracket - 1)
            local _, newlines = raw:gsub("\n", "")
            return normalizeLongString(raw), close + 1, line + newlines
        end
        scan = bracket + 1
    end
    malformed(line, "Malformed multi-line string")
end

local function lexInterpolationSection(source: string, index: number, line: number): (string, boolean, number, number)
    local parts = {}
    local start = index
    while index <= #source do
        local current = source:sub(index, index)
        if current == "`" then
            parts[#parts + 1] = source:sub(start, index - 1)
            return table.concat(parts), false, index + 1, line
        elseif current == "\n" or current == "\r" then
            malformed(line, "Malformed interpolated string")
        elseif current == "{" then
            if source:sub(index + 1, index + 1) == "{" then
                malformed(line, "Double braces are not permitted within interpolated strings; did you mean '\\{'?")
            end
            parts[#parts + 1] = source:sub(start, index - 1)
            return table.concat(parts), true, index + 1, line
        elseif current == "\\" then
            parts[#parts + 1] = source:sub(start, index - 1)
            local text, nextIndex, nextLine = decodeEscape(source, index, line)
            parts[#parts + 1] = text
            index = nextIndex
            line = nextLine
            start = index
        else
            index += 1
        end
    end
    malformed(line, "Malformed interpolated string")
end

function lexer.lex(source: string): ({ any }?, Diagnostic?, { any }?)
    local tokens = {}
    local hotComments = {}
    local index = 1
    local line = 1
    local length = #source
    local braceStack: { string } = {}
    local atStart = true

    local function add(kind: string, value: any, tokenLine: number)
        atStart = false
        tokens[#tokens + 1] = {
            kind = kind,
            value = value,
            line = tokenLine,
        }
    end

    while index <= length do
        local character = source:sub(index, index)
        if character == "\n" then
            line += 1
            index += 1
        elseif character == " " or character == "\t" or character == "\r" or character == "\v" or character == "\f" then
            index += 1
        elseif character == "-" and source:sub(index + 1, index + 1) == "-" then
            local separator = if source:sub(index + 2, index + 2) == "["
                then longBracketOpen(source, index + 2)
                else nil
            if separator ~= nil then
                local _, nextIndex, nextLine = lexLongString(source, index + 2, separator, line)
                index = nextIndex
                line = nextLine
            else
                local newline = source:find("\n", index, true)
                local stop = if newline then newline else length + 1
                local text = source:sub(index + 2, stop - 1)
                if atStart and text:sub(1, 1) == "!" then
                    hotComments[#hotComments + 1] = { content = (text:sub(2):gsub("%s+$", "")) }
                end
                index = if newline then newline else length + 1
            end
        elseif isNameStart(character) then
            local start = index
            index += 1
            while index <= length and isNameContinue(source:sub(index, index)) do
                index += 1
            end
            local value = source:sub(start, index - 1)
            add(if KEYWORDS[value] then "keyword" else "name", value, line)
        elseif character:match("%d") or (character == "." and source:sub(index + 1, index + 1):match("%d")) then
            local value
            value, index = lexNumber(source, index, line)
            add("number", value, line)
        elseif character == '"' or character == "'" then
            local tokenLine = line
            local value
            value, index, line = lexQuotedString(source, index, line)
            add("string", value, tokenLine)
        elseif character == "@" then
            local tokenLine = line
            if source:sub(index + 1, index + 1) == "[" then
                index += 2
                add("attributeOpen", nil, tokenLine)
            else
                index += 1
                local start = index
                if index <= length and isNameStart(source:sub(index, index)) then
                    index += 1
                    while index <= length and isNameContinue(source:sub(index, index)) do
                        index += 1
                    end
                end
                add("attribute", source:sub(start, index - 1), tokenLine)
            end
        elseif character == "`" then
            local tokenLine = line
            local value, opened, nextIndex, nextLine = lexInterpolationSection(source, index + 1, line)
            index = nextIndex
            line = nextLine
            if opened then
                braceStack[#braceStack + 1] = "interp"
                add("interpBegin", value, tokenLine)
            else
                add("interpSimple", value, tokenLine)
            end
        elseif
            character == "[" and (source:sub(index + 1, index + 1) == "[" or source:sub(index + 1, index + 1) == "=")
        then
            local separator = longBracketOpen(source, index)
            if separator == nil then
                return nil, { line = line, message = "Malformed multi-line string" }
            end
            local tokenLine = line
            local value
            value, index, line = lexLongString(source, index, separator, line)
            add("string", value, tokenLine)
        elseif character == "{" then
            index += 1
            if #braceStack > 0 then
                braceStack[#braceStack + 1] = "normal"
            end
            add("symbol", "{", line)
        elseif character == "}" then
            index += 1
            if #braceStack == 0 then
                add("symbol", "}", line)
            else
                local kind = braceStack[#braceStack]
                braceStack[#braceStack] = nil
                if kind == "interp" then
                    local tokenLine = line
                    local value, opened, nextIndex, nextLine = lexInterpolationSection(source, index, line)
                    index = nextIndex
                    line = nextLine
                    if opened then
                        braceStack[#braceStack + 1] = "interp"
                        add("interpMid", value, tokenLine)
                    else
                        add("interpEnd", value, tokenLine)
                    end
                else
                    add("symbol", "}", line)
                end
            end
        else
            local matched = nil
            for candidate in pairs(SYMBOLS) do
                if
                    source:sub(index, index + #candidate - 1) == candidate
                    and (matched == nil or #candidate > #matched)
                then
                    matched = candidate
                end
            end
            if matched == nil then
                return nil, { line = line, message = string.format("Unexpected character '%s'", character) }
            end
            add("symbol", matched, line)
            index += #matched
        end
    end

    add("eof", nil, line)
    return tokens, nil, hotComments
end

return lexer
