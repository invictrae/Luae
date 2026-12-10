local ast = {}

export type Local = {
    name: string,
    line: number,
    isConst: boolean,
}

export type Expr = any
export type Stat = any

function ast.declareLocal(name: string, line: number, isConst: boolean?): Local
    return {
        name = name,
        line = line,
        isConst = isConst == true,
    }
end

local function node(kind: string, line: number, fields: { [string]: any }): any
    fields.kind = kind
    fields.line = line
    return fields
end

function ast.chunk(body: { Stat }, line: number): any
    return node("Chunk", line, { body = body })
end

function ast.group(expr: Expr, line: number, endLine: number?): any
    return node("Group", line, { expr = expr, endLine = endLine })
end

function ast.nilExpr(line: number): any
    return node("Nil", line, {})
end

function ast.boolean(value: boolean, line: number): any
    return node("Boolean", line, { value = value })
end

function ast.number(value: number, line: number): any
    return node("Number", line, { value = value })
end

function ast.string(value: string, line: number): any
    return node("String", line, { value = value })
end

function ast.interpString(strings: { string }, expressions: { Expr }, line: number): any
    return node("InterpString", line, { strings = strings, expressions = expressions })
end

function ast.localRef(localVariable: Local, line: number): any
    return node("Local", line, { localVar = localVariable })
end

function ast.global(name: string, line: number): any
    return node("Global", line, { name = name })
end

function ast.unary(op: string, expr: Expr, line: number): any
    return node("Unary", line, { op = op, expr = expr })
end

function ast.binary(op: string, left: Expr, right: Expr, line: number): any
    return node("Binary", line, { op = op, left = left, right = right })
end

function ast.ifElse(condition: Expr, thenExpr: Expr, elseExpr: Expr, line: number): any
    return node("IfElse", line, { condition = condition, thenExpr = thenExpr, elseExpr = elseExpr })
end

function ast.index(base: Expr, key: Expr, line: number): any
    return node("Index", line, { base = base, key = key })
end

function ast.indexName(base: Expr, name: string, indexLine: number, line: number): any
    return node("IndexName", line, { base = base, name = name, indexLine = indexLine })
end

function ast.call(callee: Expr, arguments: { Expr }, line: number, selfCall: boolean?): any
    return node("Call", line, { callee = callee, args = arguments, selfCall = selfCall == true })
end

function ast.vararg(line: number): any
    return node("Vararg", line, {})
end

function ast.functionExpr(
    params: { Local },
    vararg: boolean,
    body: { Stat },
    line: number,
    debugName: string?,
    method: boolean?
): any
    return node("Function", line, {
        params = params,
        vararg = vararg,
        body = body,
        debugName = debugName,
        method = method == true,
    })
end

function ast.tableConstructor(items: { any }, line: number): any
    return node("Table", line, { items = items })
end

function ast.tableItem(kind: string, key: Expr?, value: Expr, line: number): any
    return node("TableItem", line, { itemKind = kind, key = key, value = value })
end

function ast.localStat(vars: { Local }, values: { Expr }, line: number): any
    return node("Local", line, { vars = vars, values = values })
end

function ast.assign(vars: { Expr }, values: { Expr }, line: number): any
    return node("Assign", line, { vars = vars, values = values })
end

function ast.compoundAssign(variable: Expr, op: string, value: Expr, line: number): any
    return node("CompoundAssign", line, { var = variable, op = op, value = value })
end

function ast.callStat(expr: Expr, line: number): any
    return node("CallStat", line, { expr = expr })
end

function ast.functionStat(target: Expr, func: Expr, line: number): any
    return node("FunctionStat", line, { target = target, func = func })
end

function ast.localFunction(localVariable: Local, func: Expr, line: number): any
    return node("LocalFunction", line, { localVar = localVariable, func = func })
end

function ast.doBlock(body: { Stat }, line: number): any
    return node("Do", line, { body = body })
end

function ast.ifStat(condition: Expr, thenBody: { Stat }, elseBody: Stat?, line: number): any
    return node("If", line, { condition = condition, thenBody = thenBody, elseBody = elseBody })
end

function ast.whileStat(condition: Expr, body: { Stat }, line: number): any
    return node("While", line, { condition = condition, body = body })
end

function ast.repeatStat(body: { Stat }, condition: Expr, line: number): any
    return node("Repeat", line, { body = body, condition = condition })
end

function ast.forStat(variable: Local, from: Expr, to: Expr, step: Expr?, body: { Stat }, line: number): any
    return node("For", line, {
        var = variable,
        from = from,
        to = to,
        step = step,
        body = body,
    })
end

function ast.forInStat(vars: { Local }, values: { Expr }, body: { Stat }, line: number): any
    return node("ForIn", line, {
        vars = vars,
        values = values,
        body = body,
    })
end

function ast.breakStat(line: number): any
    return node("Break", line, {})
end

function ast.continueStat(line: number): any
    return node("Continue", line, {})
end

function ast.returnStat(values: { Expr }?, line: number): any
    return node("Return", line, { values = values })
end

return ast
