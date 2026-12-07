local lexer = {}

local SYMBOLS = {
    ["("] = true,
    [")"] = true,
    [","] = true,
    [";"] = true,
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

local function isNameStart(character: string): boolean
    return character:match("[A-Za-z_]") ~= nil
end

local function isNameContinue(character: string): boolean
    return character:match("[A-Za-z0-9_]") ~= nil
end

export type Diagnostic = {
    line: number,
    message: string,
}

function lexer.lex(source: string): ({ any }?, Diagnostic?)
    local tokens = {}
    local index = 1
    local line = 1
    local length = #source

    while index <= length do
        local character = source:sub(index, index)
        if character == "\n" then
            line += 1
            index += 1
        elseif character == " " or character == "\t" or character == "\r" then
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
            tokens[#tokens + 1] = {
                kind = "name",
                value = source:sub(start, index - 1),
                line = line,
            }
        elseif character == '"' or character == "'" then
            local quote = character
            local startLine = line
            index += 1
            local parts = {}
            local start = index
            local closed = false
            while index <= length do
                local current = source:sub(index, index)
                if current == quote then
                    parts[#parts + 1] = source:sub(start, index - 1)
                    index += 1
                    closed = true
                    break
                elseif current == "\n" then
                    return nil, { line = startLine, message = "Unterminated string" }
                elseif current == "\\" then
                    parts[#parts + 1] = source:sub(start, index - 1)
                    local escaped = source:sub(index + 1, index + 1)
                    if escaped == "" then
                        return nil, { line = line, message = "Unterminated string" }
                    elseif escaped == "z" then
                        index += 2
                        while index <= length do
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
                    elseif escaped == "x" then
                        local digits = source:sub(index + 2, index + 3)
                        if not digits:match("^%x%x$") then
                            return nil, { line = line, message = "Invalid escape sequence" }
                        end
                        parts[#parts + 1] = string.char(tonumber(digits, 16) :: number)
                        index += 4
                    elseif escaped:match("%d") then
                        local digits = source:sub(index + 1, index + 3):match("^%d%d?%d?") :: string
                        local value = tonumber(digits) :: number
                        if value > 255 then
                            return nil, { line = line, message = "Invalid escape sequence" }
                        end
                        parts[#parts + 1] = string.char(value)
                        index += 1 + #digits
                    elseif ESCAPES[escaped] ~= nil then
                        parts[#parts + 1] = ESCAPES[escaped]
                        index += 2
                    else
                        return nil, { line = line, message = "Invalid escape sequence" }
                    end
                    start = index
                else
                    index += 1
                end
            end
            if not closed then
                return nil, { line = startLine, message = "Unterminated string" }
            end
            tokens[#tokens + 1] = {
                kind = "string",
                value = table.concat(parts),
                line = startLine,
            }
        elseif SYMBOLS[character] then
            tokens[#tokens + 1] = {
                kind = "symbol",
                value = character,
                line = line,
            }
            index += 1
        else
            return nil, { line = line, message = string.format("Unexpected character '%s'", character) }
        end
    end

    tokens[#tokens + 1] = {
        kind = "eof",
        line = line,
    }
    return tokens
end

return lexer
