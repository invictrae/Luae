local ast = require("./ast")
local diagnostic = require("./diagnostic")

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
    diagnostic.raise(token.line, message)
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

local function declare(name: string, line: number, isConst: boolean?): ast.Local
    local localVariable = ast.declareLocal(name, line, isConst)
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
local parseType: () -> ()
local parseSimpleType: (boolean) -> ()
local parseTypeSuffix: () -> ()
local parseTypeParams: () -> ()
local parseGenericParams: (boolean) -> ()
local parseAttributes: () -> ()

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
        local trailingEdge = expr.endLine or expr.line
        if token.kind == "symbol" and token.value == "." then
            advance()
            local name = expectName()
            expr = ast.indexName(expr, name.value, name.line, expr.line)
            expr.endLine = name.line
        elseif token.kind == "symbol" and token.value == "[" then
            advance()
            local key = parseExpr(0)
            local close = expectSymbol("]")
            expr = ast.index(expr, key, token.line)
            expr.endLine = close.line
        elseif token.kind == "symbol" and token.value == "(" then
            if token.line ~= trailingEdge then
                fail(
                    token,
                    "Ambiguous syntax: this looks like an argument list for a function call, but could also be a start of new statement; use ';' to separate statements"
                )
            end
            advance()
            expr = ast.call(expr, parseCallArguments(), expr.line)
            expr.endLine = tokens[position - 1].line
        elseif token.kind == "string" then
            advance()
            expr = ast.call(expr, { ast.string(token.value, token.line) }, expr.line)
            expr.endLine = token.line
        elseif token.kind == "symbol" and token.value == "{" then
            advance()
            expr = ast.call(expr, { parseTableConstructor(token.line) }, expr.line)
            expr.endLine = tokens[position - 1].line
        elseif token.kind == "symbol" and token.value == ":" then
            advance()
            local name = expectName()
            if checkSymbol("<") and peek(1).kind == "symbol" and peek(1).value == "<" then
                advance()
                parseTypeParams()
                expectSymbol(">")
            end
            if checkSymbol("(") and peek().line ~= name.line then
                fail(
                    peek(),
                    "Ambiguous syntax: this looks like an argument list for a function call, but could also be a start of new statement; use ';' to separate statements"
                )
            end
            local callee = ast.indexName(expr, name.value, name.line, expr.line)
            expr = ast.call(callee, parseSuffixArguments(), expr.line, true)
            expr.endLine = tokens[position - 1].line
        elseif token.kind == "symbol" and token.value == "<" and peek(1).kind == "symbol" and peek(1).value == "<" then
            advance()
            parseTypeParams()
            expectSymbol(">")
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
    elseif token.kind == "attribute" or token.kind == "attributeOpen" then
        parseAttributes()
        expectKeyword("function")
        return parseFunctionBody(false, nil, token.line)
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
            local close = expectSymbol(")")
            return ast.group(expr, token.line, close.line)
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
    local expr = parseSimpleExpr()
    local kind = expr.kind
    if kind == "Local" or kind == "Global" or kind == "Group" then
        expr = parseSuffixes(expr)
    end
    if checkSymbol("::") then
        advance()
        parseType()
        expr.asserted = true
    end
    return expr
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
        if statement ~= nil then
            body[#body + 1] = statement
        end
        matchSymbol(";")
        if
            statement ~= nil
            and (statement.kind == "Return" or statement.kind == "Break" or statement.kind == "Continue")
        then
            break
        end
    end
    return body
end

local function isLValue(expr: ast.Expr): boolean
    if expr.asserted then
        return false
    elseif expr.kind == "Local" then
        return not expr.localVar.isConst
    end
    return expr.kind == "Global" or expr.kind == "Index" or expr.kind == "IndexName"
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

local ATTRIBUTE_NAMES = {
    checked = true,
    native = true,
    deprecated = true,
}

local function isConstantLiteral(expr: ast.Expr): boolean
    local kind = expr.kind
    return kind == "Nil" or kind == "Boolean" or kind == "Number" or kind == "String"
end

local function isLiteralTable(expr: ast.Expr): boolean
    if expr.kind ~= "Table" then
        return false
    end
    for _, item in ipairs(expr.items) do
        if item.itemKind == "keyed" then
            return false
        elseif not isConstantLiteral(item.value) and not isLiteralTable(item.value) then
            return false
        end
    end
    return true
end

local function validateAttributeArguments(token: any, name: string, args: { ast.Expr })
    for _, argument in ipairs(args) do
        if not isConstantLiteral(argument) and not isLiteralTable(argument) then
            fail(token, "Only literals can be passed as arguments for attributes")
        end
    end
    if name ~= "deprecated" or #args == 0 then
        return
    end
    if #args > 1 then
        fail(token, "@deprecated can be parametrized only by 1 argument")
    end
    local argument = args[1]
    if argument.kind ~= "Table" then
        fail(argument, "Unknown argument type for @deprecated")
    end
    for _, item in ipairs(argument.items) do
        if item.itemKind ~= "record" then
            fail(item, "Only constants keys 'use' and 'reason' are allowed for @deprecated attribute")
        end
        local key = item.key.value
        if key ~= "use" and key ~= "reason" then
            fail(
                item.key,
                string.format(
                    "Unknown argument '%s' for @deprecated. Only string constants for 'use' and 'reason' are allowed",
                    key
                )
            )
        elseif item.value.kind ~= "String" then
            fail(item.value, string.format("Only constant string allowed as value for '%s'", key))
        end
    end
end

local function parseAttributeArguments(): { ast.Expr }
    local token = peek()
    if token.kind == "symbol" and token.value == "(" then
        advance()
        local args = {}
        if not checkSymbol(")") then
            args = parseExprList()
        end
        expectSymbol(")")
        return args
    elseif token.kind == "symbol" and token.value == "{" then
        advance()
        return { parseTableConstructor(token.line) }
    elseif token.kind == "string" then
        advance()
        return { ast.string(token.value, token.line) }
    end
    return {}
end

function parseAttributes()
    local seen: { [string]: boolean } = {}
    while true do
        local token = peek()
        if token.kind == "attribute" then
            advance()
            if token.value == "" then
                fail(token, "Attribute name is missing")
            elseif not ATTRIBUTE_NAMES[token.value] then
                fail(token, "Invalid attribute '@" .. token.value .. "'")
            elseif seen[token.value] then
                fail(token, "Cannot duplicate attribute '@" .. token.value .. "'")
            end
            seen[token.value] = true
        elseif token.kind == "attributeOpen" then
            advance()
            if checkSymbol("]") then
                fail(peek(), "Attribute list cannot be empty")
            end
            while true do
                local name = expectName()
                if not ATTRIBUTE_NAMES[name.value] then
                    fail(name, "Invalid attribute '@" .. name.value .. "'")
                elseif seen[name.value] then
                    fail(name, "Cannot duplicate attribute '@" .. name.value .. "'")
                end
                seen[name.value] = true
                validateAttributeArguments(name, name.value, parseAttributeArguments())
                if not matchSymbol(",") then
                    break
                end
            end
            expectSymbol("]")
        else
            break
        end
    end
end

function parseTypeParams()
    if not checkSymbol("<") then
        return
    end
    advance()
    while not checkSymbol(">") do
        if checkSymbol("...") then
            advance()
            parseType()
        elseif peek().kind == "name" and peek(1).kind == "symbol" and peek(1).value == "..." then
            advance()
            advance()
        elseif checkSymbol("(") then
            parseSimpleType(true)
            parseTypeSuffix()
        else
            parseType()
        end
        if not matchSymbol(",") then
            break
        end
    end
    expectSymbol(">")
end

local function parsePackValue()
    if checkSymbol("...") then
        advance()
        parseType()
    elseif peek().kind == "name" and peek(1).kind == "symbol" and peek(1).value == "..." then
        advance()
        advance()
    elseif checkSymbol("(") then
        parseSimpleType(true)
        parseTypeSuffix()
    else
        parseType()
    end
end

function parseGenericParams(withDefaults: boolean)
    if not checkSymbol("<") then
        return
    end
    advance()
    local seenPack = false
    while true do
        expectName()
        if checkSymbol("...") then
            advance()
            seenPack = true
            if withDefaults and matchSymbol("=") then
                parsePackValue()
            end
        elseif seenPack then
            if not (peek().kind == "symbol" and peek().value == ",") then
                fail(peek(), "Generic types come before generic type packs")
            end
            if withDefaults and matchSymbol("=") then
                parsePackValue()
            end
        elseif withDefaults and matchSymbol("=") then
            parseType()
        end
        if not matchSymbol(",") then
            break
        end
        if checkSymbol(">") then
            fail(peek(), "Expected type after ',' but got '>' instead")
        end
    end
    expectSymbol(">")
end

local function parseTypeList(): (number, boolean, boolean)
    local count = 0
    local pack = false
    local named = false
    if checkSymbol(")") then
        return count, pack, named
    end
    while true do
        if checkSymbol("...") then
            advance()
            parseType()
            pack = true
            break
        elseif peek().kind == "name" and peek(1).kind == "symbol" and peek(1).value == "..." then
            advance()
            advance()
            pack = true
            break
        end
        if peek().kind == "name" and peek(1).kind == "symbol" and peek(1).value == ":" then
            advance()
            advance()
            named = true
        end
        parseType()
        count += 1
        if not matchSymbol(",") then
            break
        end
        if checkSymbol(")") then
            fail(peek(), "Expected type after ',' but got ')' instead")
        end
    end
    return count, pack, named
end

local function parseFunctionType(allowPack: boolean)
    local token = peek()
    local hasGenerics = false
    if checkSymbol("<") then
        parseGenericParams(false)
        hasGenerics = true
    end
    expectSymbol("(")
    local count, pack, named = parseTypeList()
    expectSymbol(")")
    if matchSymbol("->") then
        parsePackValue()
        return
    end
    if hasGenerics or named then
        fail(peek(), "Expected '->' in function type")
    end
    if pack or count ~= 1 then
        if allowPack then
            return
        end
        fail(token, "Expected '->' after function type parameters")
    end
end

local function parseTableType()
    expectSymbol("{")
    if matchSymbol("}") then
        return
    end
    local first = peek()
    local access = first.kind == "name" and (first.value == "read" or first.value == "write")
    local followedByField = peek(1).kind == "symbol" and peek(1).value == ":"
    local propertyStart = (first.kind == "symbol" and first.value == "[")
        or (first.kind == "name" and followedByField)
        or (access and not followedByField)
    if not propertyStart then
        parseType()
        expectSymbol("}")
        return
    end
    while not checkSymbol("}") do
        local token = peek()
        if token.kind == "name" and (token.value == "read" or token.value == "write") then
            local after = peek(1)
            if not (after.kind == "symbol" and after.value == ":") then
                advance()
            end
        end
        if checkSymbol("[") then
            advance()
            if peek().kind == "string" and peek(1).kind == "symbol" and peek(1).value == "]" then
                advance()
                advance()
                expectSymbol(":")
                parseType()
            else
                parseType()
                expectSymbol("]")
                expectSymbol(":")
                parseType()
            end
        else
            expectName()
            expectSymbol(":")
            parseType()
        end
        if not (matchSymbol(",") or matchSymbol(";")) then
            break
        end
    end
    expectSymbol("}")
end

function parseSimpleType(allowPack: boolean)
    local token = peek()
    if token.kind == "attribute" or token.kind == "attributeOpen" then
        fail(token, "Attributes are not allowed in type annotations")
    elseif token.kind == "keyword" then
        if token.value == "nil" or token.value == "true" or token.value == "false" then
            advance()
        elseif token.value == "function" then
            fail(
                token,
                "Using 'function' as a type annotation is not supported, consider replacing with a function type annotation e.g. '(...any) -> ...any'"
            )
        else
            fail(token, "Expected type, got '" .. token.value .. "'")
        end
    elseif token.kind == "string" then
        advance()
    elseif token.kind == "interpSimple" or token.kind == "interpBegin" then
        fail(token, "Interpolated string literals cannot be used as types")
    elseif token.kind == "name" then
        advance()
        local hasPrefix = false
        if checkSymbol(".") then
            advance()
            expectName()
            hasPrefix = true
        end
        if not hasPrefix and token.value == "typeof" then
            expectSymbol("(")
            parseExpr(0)
            expectSymbol(")")
        elseif checkSymbol("<") then
            parseTypeParams()
        end
    elseif token.kind == "symbol" then
        if token.value == "{" then
            parseTableType()
        elseif token.value == "(" or token.value == "<" then
            parseFunctionType(allowPack)
        else
            fail(token, "Expected type, got '" .. token.value .. "'")
        end
    else
        fail(token, "Expected type")
    end
end

function parseTypeSuffix()
    local union = false
    local intersection = false
    while true do
        local token = peek()
        if token.kind == "symbol" and token.value == "|" then
            union = true
            advance()
            parseSimpleType(false)
        elseif token.kind == "symbol" and token.value == "&" then
            intersection = true
            advance()
            parseSimpleType(false)
        elseif token.kind == "symbol" and token.value == "?" then
            union = true
            advance()
        else
            break
        end
    end
    if union and intersection then
        fail(peek(), "Mixing union and intersection types is not allowed; consider wrapping in parentheses.")
    end
end

function parseType()
    local token = peek()
    if not (token.kind == "symbol" and (token.value == "|" or token.value == "&")) then
        parseSimpleType(false)
    end
    parseTypeSuffix()
end

function parseFunctionBody(hasSelf: boolean, debugName: string?, functionLine: number?): ast.Expr
    local line = functionLine or peek().line
    parseGenericParams(false)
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
                if matchSymbol(":") then
                    parsePackValue()
                end
                vararg = true
                break
            end
            local name = expectName()
            if matchSymbol(":") then
                parseType()
            end
            params[#params + 1] = declare(name.value, name.line)
            if not matchSymbol(",") then
                break
            end
        end
    end
    expectSymbol(")")
    if matchSymbol(":") then
        parsePackValue()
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
    return ast.functionExpr(params, vararg, body, line, debugName, hasSelf)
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

local function rejectConditionBinding(keyword: string)
    local token = peek()
    if token.kind == "keyword" and token.value == "local" then
        fail(token, "Experimental '" .. keyword .. " local' syntax is not supported")
    elseif token.kind == "name" and token.value == "const" and peek(1).kind == "name" then
        fail(token, "Experimental '" .. keyword .. " const' syntax is not supported")
    end
end

local function parseIfStatement(): ast.Stat
    local line = advance().line
    rejectConditionBinding("if")
    return parseIfStatementRest(line)
end

function parseIfStatementRest(line: number): ast.Stat
    rejectConditionBinding("if")
    local condition = parseExpr(0)
    expectKeyword("then")
    pushScope()
    local thenBody = parseBlock({ ["elseif"] = true, ["else"] = true, ["end"] = true })
    popScope()
    local elseBody = nil
    if matchKeyword("elseif") then
        rejectConditionBinding("elseif")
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
    rejectConditionBinding("while")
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
    if matchSymbol(":") then
        parseType()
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
        local variable = expectName()
        if matchSymbol(":") then
            parseType()
        end
        names[#names + 1] = variable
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

local function rejectClassDeclaration(token: any)
    local classStart = token.kind == "name" and token.value == "class" and peek(1).kind == "name"
    local openClass = token.kind == "name"
        and token.value == "open"
        and peek(1).kind == "name"
        and peek(1).value == "class"
    if classStart or openClass then
        fail(token, "User-defined classes are not supported")
    end
end

local function parseLocalStatement(isConst: boolean?): ast.Stat
    local line = advance().line
    rejectClassDeclaration(peek())
    if checkKeyword("function") then
        local keyword = advance()
        local name = expectName()
        local localVariable = declare(name.value, name.line, isConst)
        local func = parseFunctionBody(false, name.value, keyword.line)
        return ast.localFunction(localVariable, func, line)
    end
    local names = {}
    while true do
        local name = expectName()
        if matchSymbol(":") then
            parseType()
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
    if isConst then
        local enough = #values == #names
        if #values > 0 then
            local last = values[#values]
            enough = enough or last.kind == "Call" or last.kind == "Vararg"
        end
        if not enough then
            fail({ line = line }, "Missing initializer in const declaration")
        end
    end
    local vars = {}
    for index, name in ipairs(names) do
        vars[index] = declare(name.value, name.line, isConst)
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
    if not isLValue(target) then
        fail(target, "cannot assign to this expression")
    end
    local func = parseFunctionBody(hasself, debugName, line)
    local stat = ast.functionStat(target, func, line)
    return stat
end

local function parseTypeAlias(): nil
    advance()
    if checkKeyword("function") then
        local keyword = advance()
        local name = expectName()
        parseFunctionBody(false, name.value, keyword.line)
        return nil
    end
    expectName()
    parseGenericParams(true)
    expectSymbol("=")
    parseType()
    return nil
end

local function parseAttributeStatement(): ast.Stat
    parseAttributes()
    if checkKeyword("function") then
        return parseFunctionStatement()
    elseif checkKeyword("local") then
        local follower = peek(1)
        if follower.kind ~= "keyword" or follower.value ~= "function" then
            fail(peek(), "Expected 'function' after local declaration with attribute")
        end
        return parseLocalStatement(false)
    end
    local token = peek()
    if token.kind == "name" then
        local follower = peek(1)
        if token.value == "const" and follower.kind == "keyword" and follower.value == "function" then
            return parseLocalStatement(true)
        elseif token.value == "export" then
            local exportValue = follower.kind == "keyword"
                and (follower.value == "local" or follower.value == "function")
            if exportValue or (follower.kind == "name" and follower.value == "const") then
                fail(token, "Export-by-value syntax is not supported")
            end
        elseif
            (token.value == "class" and follower.kind == "name")
            or (token.value == "open" and follower.kind == "name" and follower.value == "class")
        then
            fail(token, "User-defined classes are not supported")
        elseif token.value == "declare" and follower.kind ~= "symbol" then
            fail(token, "Declaration syntax is not supported")
        end
    end
    fail(token, "Expected 'function' after attribute")
end

function parseStatement(): ast.Stat
    local token = peek()
    if token.kind == "attribute" or token.kind == "attributeOpen" then
        return parseAttributeStatement()
    elseif token.kind == "keyword" then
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
        local follower = peek(1)
        if
            token.value == "type"
            and (follower.kind == "name" or (follower.kind == "keyword" and follower.value == "function"))
        then
            return parseTypeAlias()
        elseif token.value == "export" then
            if follower.kind == "name" and follower.value == "type" then
                advance()
                return parseTypeAlias()
            elseif
                (follower.kind == "keyword" and (follower.value == "local" or follower.value == "function"))
                or (follower.kind == "name" and follower.value == "const")
            then
                fail(token, "Export-by-value syntax is not supported")
            elseif follower.kind == "name" and (follower.value == "class" or follower.value == "open") then
                fail(token, "User-defined classes are not supported")
            end
        elseif token.value == "const" then
            if follower.kind == "name" or (follower.kind == "keyword" and follower.value == "function") then
                return parseLocalStatement(true)
            end
        elseif
            (token.value == "class" and follower.kind == "name")
            or (token.value == "open" and follower.kind == "name" and follower.value == "class")
        then
            fail(token, "User-defined classes are not supported")
        elseif
            token.value == "declare"
            and (follower.kind == "name" or (follower.kind == "keyword" and follower.value == "function"))
        then
            fail(token, "Declaration syntax is not supported")
        end
        if token.value == "continue" then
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
