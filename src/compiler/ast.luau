local ast = {}

function ast.call(name: string, arguments: { any }, line: number)
    return {
        kind = "call",
        name = name,
        args = arguments,
        line = line,
    }
end

function ast.string(value: string, line: number)
    return {
        kind = "string",
        value = value,
        line = line,
    }
end

return ast
