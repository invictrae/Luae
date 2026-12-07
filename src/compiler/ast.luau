local ast = {}

export type StringNode = {
    kind: "string",
    value: string,
    line: number,
}

export type CallNode = {
    kind: "call",
    name: string,
    args: { StringNode },
    line: number,
}

function ast.call(name: string, arguments: { StringNode }, line: number): CallNode
    return {
        kind = "call",
        name = name,
        args = arguments,
        line = line,
    }
end

function ast.string(value: string, line: number): StringNode
    return {
        kind = "string",
        value = value,
        line = line,
    }
end

return ast
