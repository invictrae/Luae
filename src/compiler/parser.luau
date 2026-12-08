local ast = require("./ast")

local parser = {}

function parser.parse(tokens: { any }): (any?, number?, string?)
    local position = 1

    local function peek()
        return tokens[position]
    end

    local function advance()
        local token = tokens[position]
        position += 1
        return token
    end

    local name = peek()
    if name.kind ~= "name" then
        return nil, name.line, "Expected statement"
    end
    advance()

    local open = peek()
    if open.kind ~= "symbol" or open.value ~= "(" then
        return nil, name.line, "Incomplete statement: expected assignment or a function call"
    end
    advance()

    local arguments = {}
    local current = peek()
    if not (current.kind == "symbol" and current.value == ")") then
        while true do
            local argument = peek()
            if argument.kind ~= "string" then
                return nil, argument.line, "Expected a string argument"
            end
            advance()
            arguments[#arguments + 1] = ast.string(argument.value, argument.line)
            local separator = peek()
            if separator.kind == "symbol" and separator.value == "," then
                advance()
            else
                break
            end
        end
    end

    local close = peek()
    if close.kind ~= "symbol" or close.value ~= ")" then
        return nil, close.line, "Expected ')'"
    end
    advance()

    local trailing = peek()
    if trailing.kind ~= "eof" then
        return nil, trailing.line, "Expected end of file"
    end

    return ast.call(name.value, arguments, name.line)
end

return parser
