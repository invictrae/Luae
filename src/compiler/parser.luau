local ast = require("./ast")

local parser = {}

local BINARY = {
    ["or"] = { op = "or", left = 1, right = 1 },
    ["and"] = { op = "and", left = 2, right = 2 },
    ["=="] = { op = "eq", left = 3, right = 3 },
    ["~="] = { op = "ne", left = 3, right = 3 },
    ["<"] = { op = "lt", left = 3, right = 3 },
    ["<="] = { op = "le", left = 3, right = 3 },
    [">"] = { op = "gt", left = 3, right = 3 },
    [">="] = { op = "ge", left = 3, right = 3 },
    [".."] = { op = "concat", left = 5, right = 4 },
    ["+"] = { op = "add", left = 6, right = 6 },
    ["-"] = { op = "sub", left = 6, right = 6 },
    ["*"] = { op = "mul", left = 7, right = 7 },
    ["/"] = { op = "div", left = 7, right = 7 },
    ["//"] = { op = "idiv", left = 7, right = 7 },
    ["%"] = { op = "mod", left = 7, right = 7 },
    ["^"] = { op = "pow", left = 10, right = 9 },
}

local COMPOUND = {
    ["+="] = "add",
    ["-="] = "sub",
    ["*="] = "mul",
    ["/="] = "div",
    ["//="] = "idiv",
    ["%="] = "mod",
    ["^="] = "pow",
    ["..="] = "concat",
}

local CONTINUE_EXPRESSION_FOLLOWERS = {
    ["="] = true,
    [","] = true,
    ["."] = true,
    ["["] = true,
    ["("] = true,
    [":"] = true,
}
for operator in pairs(COMPOUND) do
    CONTINUE_EXPRESSION_FOLLOWERS[operator] = true
end

local tokens = {}
local position = 1
local scopes: { { [string]: ast.Local } } = {}
local loopDepth = 0
local varargFunctions: { boolean } = {}

local function fail(token: any, message: string): never
    error({ line = token.line, message = message }, 0)
end

local function peek(offset: number?): any
    return tokens[position + (offset or 0)]
end

local function advance(): any
    local token = tokens[position]
    position += 1
    return token
end

local function checkSymbol(value: string): boolean
    local token = peek()
    return token.kind == "symbol" and token.value == value
end

local function checkKeyword(value: string): boolean
    local token = peek()
    return token.kind == "keyword" and token.value == value
end

local function matchSymbol(value: string): boolean
    if checkSymbol(value) then
        advance()
        return true
    end
    return false
end

local function matchKeyword(value: string): boolean
    if checkKeyword(value) then
        advance()
        return true
    end
    return false
end

local function expectSymbol(value: string): any
    local token = peek()
    if token.kind ~= "symbol" or token.value ~= value then
        fail(token, "Expected '" .. value .. "'")
    end
    return advance()
end

local function expectKeyword(value: string): any
    local token = peek()
    if token.kind ~= "keyword" or token.value ~= value then
        fail(token, "Expected '" .. value .. "'")
    end
    return advance()
end

local function expectName(): any
    local token = peek()
    if token.kind ~= "name" then
        fail(token, "Expected identifier")
    end
    return advance()
end

local function pushScope()
    scopes[#scopes + 1] = {}
end

local function popScope()
    scopes[#scopes] = nil
end

local function declare(name: string, line: number): ast.Local
    local localVariable = ast.declareLocal(name, line)
    scopes[#scopes][name] = localVariable
    return localVariable
end

local function resolve(name: string): ast.Local?
    for index = #scopes, 1, -1 do
        local found = scopes[index][name]
        if found ~= nil then
            return found
        end
    end
    return nil
end

local parseExpr: (number) -> ast.Expr
local parseSuffixedExpr: () -> ast.Expr
local parseIfStatementRest: (number) -> ast.Stat
local parseFunctionBody: (boolean, string?, number?) -> ast.Expr
local parseTableConstructor: (number) -> ast.Expr

local function parseExprList(): { ast.Expr }
    local values = { parseExpr(0) }
    while matchSymbol(",") do
        values[#values + 1] = parseExpr(0)
    end
    return values
end

local function parseCallArguments(): { ast.Expr }
    if matchSymbol(")") then
        return {}
    end
    local arguments = parseExprList()
    expectSymbol(")")
    return arguments
end

local function parseIfExprRest(line: number): ast.Expr
    local condition = parseExpr(0)
    expectKeyword("then")
    local thenExpr = parseExpr(0)
    local elseExpr
    if matchKeyword("elseif") then
        elseExpr = parseIfExprRest(peek().line)
    else
        expectKeyword("else")
        elseExpr = parseExpr(0)
    end
    return ast.ifElse(condition, thenExpr, elseExpr, line)
end

local function parseIfExpr(): ast.Expr
    local line = advance().line
    return parseIfExprRest(line)
end

local function parseSuffixArguments(): { ast.Expr }
    local token = peek()
    if token.kind == "symbol" and token.value == "(" then
        advance()
        return parseCallArguments()
    elseif token.kind == "string" then
        advance()
        return { ast.string(token.value, token.line) }
    elseif token.kind == "symbol" and token.value == "{" then
        advance()
        return { parseTableConstructor(token.line) }
    end
    fail(token, "Expected '('")
end

local function parseSuffixes(expr: ast.Expr): ast.Expr
    while true do
        local token = peek()
        if token.kind == "symbol" and token.value == "." then
            advance()
            local name = expectName()
            expr = ast.indexName(expr, name.value, name.line, expr.line)
        elseif token.kind == "symbol" and token.value == "[" then
            advance()
            local key = parseExpr(0)
            expectSymbol("]")
            expr = ast.index(expr, key, token.line)
        elseif token.kind == "symbol" and token.value == "(" then
            advance()
            expr = ast.call(expr, parseCallArguments(), expr.line)
        elseif token.kind == "string" then
            advance()
            expr = ast.call(expr, { ast.string(token.value, token.line) }, expr.line)
        elseif token.kind == "symbol" and token.value == "{" then
            advance()
            expr = ast.call(expr, { parseTableConstructor(token.line) }, expr.line)
        elseif token.kind == "symbol" and token.value == ":" then
            advance()
            local name = expectName()
            local callee = ast.indexName(expr, name.value, name.line, expr.line)
            expr = ast.call(callee, parseSuffixArguments(), expr.line, true)
        elseif token.kind == "symbol" and token.value == "::" then
            fail(token, "Type assertions are not supported yet")
        else
            break
        end
    end
    return expr
end

local function parseSimpleExpr(): ast.Expr
    local token = peek()
    if token.kind == "number" then
        advance()
        return ast.number(token.value, token.line)
    elseif token.kind == "string" then
        advance()
        return ast.string(token.value, token.line)
    elseif token.kind == "interpSimple" then
        advance()
        return ast.interpString({ token.value }, {}, token.line)
    elseif token.kind == "interpBegin" then
        advance()
        local strings = { token.value }
        local expressions = {}
        while true do
            expressions[#expressions + 1] = parseExpr(0)
            local section = peek()
            strings[#strings + 1] = section.value
            if section.kind == "interpEnd" then
                advance()
                break
            elseif section.kind == "interpMid" then
                advance()
            else
                fail(section, "Malformed interpolated string")
            end
        end
        return ast.interpString(strings, expressions, token.line)
    elseif token.kind == "keyword" then
        if token.value == "nil" then
            advance()
            return ast.nilExpr(token.line)
        elseif token.value == "true" then
            advance()
            return ast.boolean(true, token.line)
        elseif token.value == "false" then
            advance()
            return ast.boolean(false, token.line)
        elseif token.value == "if" then
            return parseIfExpr()
        elseif token.value == "function" then
            advance()
            return parseFunctionBody(false, nil, token.line)
        end
        fail(token, "Expected expression")
    elseif token.kind == "name" then
        advance()
        local localVariable = resolve(token.value)
        if localVariable ~= nil then
            return ast.localRef(localVariable, token.line)
        end
        return ast.global(token.value, token.line)
    elseif token.kind == "symbol" then
        if token.value == "(" then
            advance()
            local expr = parseExpr(0)
            expectSymbol(")")
            return ast.group(expr, token.line)
        elseif token.value == "{" then
            advance()
            return parseTableConstructor(token.line)
        elseif token.value == "..." then
            advance()
            if varargFunctions[#varargFunctions] ~= true then
                fail(token, "Cannot use '...' outside of a vararg function")
            end
            return ast.vararg(token.line)
        end
        fail(token, "Expected expression")
    end
    fail(token, "Expected expression")
end

local function parseUnary(): ast.Expr
    local token = peek()
    if token.kind == "keyword" and token.value == "not" then
        advance()
        return ast.unary("not", parseExpr(8), token.line)
    elseif token.kind == "symbol" and token.value == "-" then
        advance()
        return ast.unary("minus", parseExpr(8), token.line)
    elseif token.kind == "symbol" and token.value == "#" then
        advance()
        return ast.unary("length", parseExpr(8), token.line)
    end
    return parseSuffixedExpr()
end

function parseExpr(limit: number): ast.Expr
    local left = parseUnary()
    while true do
        local token = peek()
        local binary = if token.kind == "symbol" or token.kind == "keyword" then BINARY[token.value] else nil
        if binary == nil or binary.left <= limit then
            break
        end
        advance()
        local right = parseExpr(binary.right)
        left = ast.binary(binary.op, left, right, token.line)
    end
    return left
end

function parseSuffixedExpr(): ast.Expr
    return parseSuffixes(parseSimpleExpr())
end

local function isBlockEnd(token: any, terminators: { [string]: boolean }): boolean
    return token.kind == "eof" or (token.kind == "keyword" and terminators[token.value] == true)
end

local parseStatement: () -> ast.Stat

local function parseBlock(terminators: { [string]: boolean }): { ast.Stat }
    local body = {}
    while true do
        local token = peek()
        if isBlockEnd(token, terminators) then
            break
        end
        local statement = parseStatement()
        body[#body + 1] = statement
        matchSymbol(";")
        if statement.kind == "Return" or statement.kind == "Break" or statement.kind == "Continue" then
            break
        end
    end
    return body
end

local function isLValue(expr: ast.Expr): boolean
    return expr.kind == "Local" or expr.kind == "Global" or expr.kind == "Index" or expr.kind == "IndexName"
end

function parseTableConstructor(line: number): ast.Expr
    local items = {}
    while not checkSymbol("}") do
        local item
        if checkSymbol("[") then
            advance()
            local key = parseExpr(0)
            expectSymbol("]")
            expectSymbol("=")
            local value = parseExpr(0)
            item = ast.tableItem("keyed", key, value, value.line)
        elseif peek().kind == "name" and peek(1).kind == "symbol" and peek(1).value == "=" then
            local name = advance()
            advance()
            local value = parseExpr(0)
            if value.kind == "Function" then
                value.debugName = name.value
            end
            item = ast.tableItem("record", ast.string(name.value, name.line), value, value.line)
        else
            local value = parseExpr(0)
            item = ast.tableItem("list", nil, value, value.line)
        end
        items[#items + 1] = item
        if not (matchSymbol(",") or matchSymbol(";")) then
            break
        end
    end
    expectSymbol("}")
    return ast.tableConstructor(items, line)
end

function parseFunctionBody(hasSelf: boolean, debugName: string?, functionLine: number?): ast.Expr
    local line = functionLine or peek().line
    expectSymbol("(")
    pushScope()
    local params = {}
    if hasSelf then
        params[1] = declare("self", line)
    end
    local vararg = false
    if not checkSymbol(")") then
        while true do
            if checkSymbol("...") then
                advance()
                vararg = true
                break
            end
            local name = expectName()
            if checkSymbol(":") then
                fail(peek(), "Type annotations are not supported yet")
            end
            params[#params + 1] = declare(name.value, name.line)
            if not matchSymbol(",") then
                break
            end
        end
    end
    expectSymbol(")")
    if checkSymbol(":") then
        fail(peek(), "Return type annotations are not supported yet")
    end
    local savedLoopDepth = loopDepth
    loopDepth = 0
    varargFunctions[#varargFunctions + 1] = vararg
    pushScope()
    local body = parseBlock({ ["end"] = true })
    popScope()
    varargFunctions[#varargFunctions] = nil
    loopDepth = savedLoopDepth
    expectKeyword("end")
    popScope()
    return ast.functionExpr(params, vararg, body, line, debugName)
end

local function parseExpressionStatement(): ast.Stat
    local first = parseSuffixedExpr()
    local token = peek()
    if token.kind == "symbol" and (token.value == "," or token.value == "=") then
        local vars = { first }
        while matchSymbol(",") do
            vars[#vars + 1] = parseSuffixedExpr()
        end
        expectSymbol("=")
        local values = parseExprList()
        for _, variable in ipairs(vars) do
            if not isLValue(variable) then
                fail(variable, "cannot assign to this expression")
            end
        end
        return ast.assign(vars, values, first.line)
    end
    if token.kind == "symbol" and COMPOUND[token.value] ~= nil then
        if not isLValue(first) then
            fail(first, "cannot assign to this expression")
        end
        advance()
        return ast.compoundAssign(first, COMPOUND[token.value], parseExpr(0), first.line)
    end
    if first.kind == "Call" then
        return ast.callStat(first, first.line)
    end
    fail(token, "Incomplete statement: expected assignment or a function call")
end

local function parseIfStatement(): ast.Stat
    local line = advance().line
    return parseIfStatementRest(line)
end

function parseIfStatementRest(line: number): ast.Stat
    local condition = parseExpr(0)
    expectKeyword("then")
    pushScope()
    local thenBody = parseBlock({ ["elseif"] = true, ["else"] = true, ["end"] = true })
    popScope()
    local elseBody = nil
    if matchKeyword("elseif") then
        elseBody = parseIfStatementRest(peek().line)
    elseif matchKeyword("else") then
        local elseLine = peek().line
        pushScope()
        local body = parseBlock({ ["end"] = true })
        popScope()
        expectKeyword("end")
        elseBody = ast.doBlock(body, elseLine)
    else
        expectKeyword("end")
    end
    return ast.ifStat(condition, thenBody, elseBody, line)
end

local function parseWhileStatement(): ast.Stat
    local line = advance().line
    local condition = parseExpr(0)
    expectKeyword("do")
    loopDepth += 1
    pushScope()
    local body = parseBlock({ ["end"] = true })
    popScope()
    loopDepth -= 1
    expectKeyword("end")
    return ast.whileStat(condition, body, line)
end

local function parseRepeatStatement(): ast.Stat
    local line = advance().line
    loopDepth += 1
    pushScope()
    local body = parseBlock({ ["until"] = true })
    expectKeyword("until")
    local condition = parseExpr(0)
    popScope()
    loopDepth -= 1
    return ast.repeatStat(body, condition, line)
end

local function parseForStatement(): ast.Stat
    local line = advance().line
    local name = expectName()
    if checkSymbol(":") then
        fail(peek(), "Type annotations are not supported yet")
    end
    if checkSymbol("=") then
        advance()
        local from = parseExpr(0)
        expectSymbol(",")
        local to = parseExpr(0)
        local step = nil
        if matchSymbol(",") then
            step = parseExpr(0)
        end
        expectKeyword("do")
        loopDepth += 1
        pushScope()
        local variable = declare(name.value, name.line)
        local body = parseBlock({ ["end"] = true })
        popScope()
        loopDepth -= 1
        expectKeyword("end")
        return ast.forStat(variable, from, to, step, body, line)
    end

    local names = { name }
    while matchSymbol(",") do
        names[#names + 1] = expectName()
    end
    expectKeyword("in")
    local values = parseExprList()
    expectKeyword("do")
    loopDepth += 1
    pushScope()
    local vars = table.create(#names)
    for index, variable in ipairs(names) do
        vars[index] = declare(variable.value, variable.line)
    end
    local body = parseBlock({ ["end"] = true })
    popScope()
    loopDepth -= 1
    expectKeyword("end")
    return ast.forInStat(vars, values, body, line)
end

local function parseLocalStatement(): ast.Stat
    local line = advance().line
    if checkKeyword("function") then
        local keyword = advance()
        local name = expectName()
        local localVariable = declare(name.value, name.line)
        local func = parseFunctionBody(false, name.value, keyword.line)
        return ast.localFunction(localVariable, func, line)
    end
    local names = {}
    while true do
        local name = expectName()
        if checkSymbol(":") then
            fail(peek(), "Type annotations are not supported yet")
        end
        names[#names + 1] = { value = name.value, line = name.line }
        if not matchSymbol(",") then
            break
        end
    end
    local values = {}
    if matchSymbol("=") then
        values = parseExprList()
    end
    local vars = {}
    for index, name in ipairs(names) do
        vars[index] = declare(name.value, name.line)
    end
    return ast.localStat(vars, values, line)
end

local function parseReturnStatement(): ast.Stat
    local token = advance()
    local nextToken = peek()
    local blockEnd = (nextToken.kind == "eof" or nextToken.kind == "symbol" and nextToken.value == ";")
        or (
            nextToken.kind == "keyword"
            and (
                nextToken.value == "end"
                or nextToken.value == "else"
                or nextToken.value == "elseif"
                or nextToken.value == "until"
            )
        )
    local values = nil
    if not blockEnd then
        values = parseExprList()
    end
    return ast.returnStat(values, token.line)
end

local function parseFunctionStatement(): ast.Stat
    local line = advance().line
    local name = expectName()
    local target
    local localVariable = resolve(name.value)
    if localVariable ~= nil then
        target = ast.localRef(localVariable, name.line)
    else
        target = ast.global(name.value, name.line)
    end
    local debugName = name.value
    local hasself = false
    while matchSymbol(".") do
        local field = expectName()
        target = ast.indexName(target, field.value, field.line, target.line)
        debugName = field.value
    end
    if matchSymbol(":") then
        local method = expectName()
        target = ast.indexName(target, method.value, method.line, target.line)
        debugName = method.value
        hasself = true
    end
    local func = parseFunctionBody(hasself, debugName, line)
    local stat = ast.functionStat(target, func, line)
    return stat
end

function parseStatement(): ast.Stat
    local token = peek()
    if token.kind == "keyword" then
        if token.value == "local" then
            return parseLocalStatement()
        elseif token.value == "function" then
            return parseFunctionStatement()
        elseif token.value == "if" then
            return parseIfStatement()
        elseif token.value == "while" then
            return parseWhileStatement()
        elseif token.value == "repeat" then
            return parseRepeatStatement()
        elseif token.value == "do" then
            local line = advance().line
            pushScope()
            local body = parseBlock({ ["end"] = true })
            popScope()
            expectKeyword("end")
            return ast.doBlock(body, line)
        elseif token.value == "for" then
            return parseForStatement()
        elseif token.value == "break" then
            advance()
            if loopDepth == 0 then
                fail(token, "break statement must be inside a loop")
            end
            return ast.breakStat(token.line)
        elseif token.value == "return" then
            return parseReturnStatement()
        end
        fail(token, "Expected statement")
    elseif token.kind == "name" then
        if token.value == "continue" then
            local follower = peek(1)
            local expression = follower.kind == "symbol" and CONTINUE_EXPRESSION_FOLLOWERS[follower.value] == true
            if not expression then
                advance()
                if loopDepth == 0 then
                    fail(token, "continue statement must be inside a loop")
                end
                return ast.continueStat(token.line)
            end
        end
        return parseExpressionStatement()
    elseif token.kind == "symbol" and token.value == "(" then
        return parseExpressionStatement()
    end
    fail(token, "Expected statement")
end

function parser.parse(tokenList: { any }): ast.Expr
    tokens = tokenList
    position = 1
    scopes = {}
    loopDepth = 0
    varargFunctions = { true }
    pushScope()
    local body = parseBlock({})
    local last = peek()
    if last.kind ~= "eof" then
        fail(last, "Expected end of file")
    end
    return ast.chunk(body, 1)
end

return parser
