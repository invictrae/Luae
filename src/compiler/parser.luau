local ast = require("./ast")

local parser = {}

export type Diagnostic = {
    line: number,
    message: string,
}

function parser.parse(tokens: { any }): (ast.CallNode?, Diagnostic?)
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
        return nil, { line = name.line, message = "Expected statement" }
    end
    advance()

    local open = peek()
    if open.kind ~= "symbol" or open.value ~= "(" then
        return nil, { line = name.line, message = "Incomplete statement: expected assignment or a function call" }
    end
    advance()

    local arguments = {}
    local current = peek()
    if not (current.kind == "symbol" and current.value == ")") then
        while true do
            local argument = peek()
            if argument.kind ~= "string" then
                return nil, { line = argument.line, message = "Expected a string argument" }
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
        return nil, { line = close.line, message = "Expected ')'" }
    end
    advance()

    local trailing = peek()
    if trailing.kind ~= "eof" then
        return nil, { line = trailing.line, message = "Expected end of file" }
    end

    return ast.call(name.value, arguments, name.line)
end

return parser
