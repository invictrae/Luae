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

local function lexQuotedString(source: string, index: number, line: number): (string, number)
    local quote = source:sub(index, index)
    local startLine = line
    index += 1
    local parts = {}
    local start = index
    while index <= #source do
        local current = source:sub(index, index)
        if current == quote then
            parts[#parts + 1] = source:sub(start, index - 1)
            return table.concat(parts), index + 1
        elseif current == "\n" then
            malformed(startLine, "Unterminated string")
        elseif current == "\\" then
            parts[#parts + 1] = source:sub(start, index - 1)
            local escaped = source:sub(index + 1, index + 1)
            if escaped == "" then
                malformed(line, "Unterminated string")
            elseif escaped == "z" then
                index += 2
                while index <= #source do
                    local following = source:sub(index, index)
                    if following == " " or following == "\t" or following == "\r" then
                        index += 1
                    elseif following == "\n" then
                        line += 1
                        index += 1
                    else
                        break
                    end
                end
            elseif escaped == "\n" then
                line += 1
                parts[#parts + 1] = "\n"
                index += 2
            elseif escaped == "\r" then
                line += 1
                parts[#parts + 1] = "\n"
                index += if source:sub(index + 2, index + 2) == "\n" then 3 else 2
            elseif escaped == "x" then
                local digits = source:sub(index + 2, index + 3)
                if not digits:match("^%x%x$") then
                    malformed(line, "String literal contains malformed escape sequence")
                end
                parts[#parts + 1] = string.char(tonumber(digits, 16) :: number)
                index += 4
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
                parts[#parts + 1] = encoded
                index = close + 1
            elseif escaped:match("%d") then
                local digits = source:sub(index + 1, index + 3):match("^%d%d?%d?") :: string
                local value = tonumber(digits) :: number
                if value > 255 then
                    malformed(line, "String literal contains malformed escape sequence")
                end
                parts[#parts + 1] = string.char(value)
                index += 1 + #digits
            elseif ESCAPES[escaped] ~= nil then
                parts[#parts + 1] = ESCAPES[escaped]
                index += 2
            else
                parts[#parts + 1] = escaped
                index += 2
            end
            start = index
        else
            index += 1
        end
    end
    malformed(startLine, "Unterminated string")
end

function lexer.lex(source: string): ({ any }?, Diagnostic?)
    local tokens = {}
    local index = 1
    local line = 1
    local length = #source

    local function add(kind: string, value: any, tokenLine: number)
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
            if source:sub(index + 2, index + 2) == "[" then
                return nil, { line = line, message = "Long comments are not supported" }
            end
            local newline = source:find("\n", index, true)
            index = if newline then newline else length + 1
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
            local value
            value, index = lexQuotedString(source, index, line)
            add("string", value, line)
        elseif
            character == "[" and (source:sub(index + 1, index + 1) == "[" or source:sub(index + 1, index + 1) == "=")
        then
            return nil, { line = line, message = "Long strings are not supported" }
        else
            local matched = nil
            for candidate in pairs(SYMBOLS) do
                if
                    source:sub(index, index + #candidate - 1) == candidate and (matched == nil or #candidate > #matched)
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
    return tokens
end

return lexer
