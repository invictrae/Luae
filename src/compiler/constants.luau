-- fold literals, locals and unescaped local tables into constants; O2 also handles builtin calls and math constants
local builtinfold = require("./builtinfold")
local registry = require("../stdlib/registry")
local constants = {}

local STRING_LIMIT = 4096

local function nilConstant(): any
    return { kind = "nil" }
end

local function booleanConstant(value: boolean): any
    return { kind = "boolean", value = value }
end

local function numberConstant(value: number): any
    return { kind = "number", value = value }
end

local function stringConstant(value: string): any
    return { kind = "string", value = value }
end

local function isTruthful(constant: any): boolean
    if constant.kind == "nil" then
        return false
    end
    if constant.kind == "boolean" then
        return constant.value
    end
    return true
end

local function sameConstant(left: any, right: any): boolean
    if left.kind ~= right.kind then
        return false
    end
    if left.kind == "nil" then
        return true
    end
    if left.kind == "table" then
        return left.props == right.props
    end
    return left.value == right.value
end

local function foldUnary(op: string, argument: any): any?
    if op == "not" then
        return booleanConstant(not isTruthful(argument))
    end
    if op == "minus" and argument.kind == "number" then
        return numberConstant(-argument.value)
    end
    if op == "length" and argument.kind == "string" then
        return numberConstant(#argument.value)
    end
    return nil
end

local function foldNumbers(op: string, left: number, right: number): number?
    if op == "add" then
        return left + right
    elseif op == "sub" then
        return left - right
    elseif op == "mul" then
        return left * right
    elseif op == "div" then
        return left / right
    elseif op == "idiv" then
        return math.floor(left / right)
    elseif op == "mod" then
        return left - math.floor(left / right) * right
    elseif op == "pow" then
        return left ^ right
    end
    return nil
end

local function foldBinary(op: string, left: any, right: any?): any?
    if right ~= nil and left.kind == "number" and right.kind == "number" then
        local value = foldNumbers(op, left.value, right.value)
        if value ~= nil then
            return numberConstant(value)
        end
    end
    if op == "and" then
        if isTruthful(left) then
            return right
        end
        return left
    elseif op == "or" then
        if isTruthful(left) then
            return left
        end
        return right
    end
    if right == nil then
        return nil
    end
    if op == "concat" then
        if left.kind == "string" and right.kind == "string" and #left.value + #right.value <= STRING_LIMIT then
            return stringConstant(left.value .. right.value)
        end
        return nil
    end
    if op == "eq" or op == "ne" then
        return booleanConstant(sameConstant(left, right) == (op == "eq"))
    end
    if left.kind == "number" and right.kind == "number" then
        local a, b = left.value, right.value
        if op == "lt" then
            return booleanConstant(a < b)
        elseif op == "le" then
            return booleanConstant(a <= b)
        elseif op == "gt" then
            return booleanConstant(a > b)
        elseif op == "ge" then
            return booleanConstant(a >= b)
        end
    end
    return nil
end

local function recordValue(state: any, localVariable: any, constant: any)
    if localVariable.written then
        return
    end
    if constant ~= nil and constant.kind == "table" then
        if state.tableKinds[localVariable] then
            state.tableLocals[localVariable] = constant
        end
    else
        if state.changes ~= nil then
            state.changes[#state.changes + 1] = { localVariable = localVariable, value = localVariable.constantValue }
        end
        localVariable.constantValue = constant
        state.locals[localVariable] = constant
    end
end

local function unwrapGroup(expression: any): any
    while expression.kind == "Group" do
        expression = expression.expr
    end
    return expression
end

local function resolveGlobal(state: any, expression: any): (string?, string?)
    expression = unwrapGroup(expression)
    if expression.kind == "Local" then
        local localVariable = expression.localVar
        if localVariable.written or localVariable.init == nil then
            return nil, nil
        end
        return resolveGlobal(state, localVariable.init)
    elseif expression.kind == "Global" then
        if state.globals[expression.name] ~= nil then
            return nil, nil
        end
        return nil, expression.name
    elseif expression.kind == "IndexName" then
        local base = unwrapGroup(expression.base)
        local owner: string? = nil
        if base.kind == "Global" then
            owner = base.name
        elseif base.kind == "Local" then
            local localVariable = base.localVar
            if not localVariable.written and localVariable.init ~= nil then
                local init = unwrapGroup(localVariable.init)
                if init.kind == "Global" then
                    owner = init.name
                elseif init.kind == "Binary" and init.op == "or" then
                    local left = unwrapGroup(init.left)
                    if left.kind == "Global" then
                        owner = left.name
                    end
                end
            end
        end
        if owner == nil or state.globals[owner] ~= nil then
            return nil, nil
        end
        return owner, expression.name
    end
    return nil, nil
end

local analyze
local visitStat

local function foldInterpString(state: any, node: any): any?
    local values = table.create(#node.expressions)
    local foldable = true
    for index, expression in ipairs(node.expressions) do
        local constant = analyze(state, expression)
        values[index] = constant
        if constant == nil or constant.kind ~= "string" then
            foldable = false
        end
    end
    if not foldable then
        return nil
    end
    local length = 0
    for _, text in ipairs(node.strings) do
        length += #text
    end
    for _, constant in ipairs(values) do
        length += #constant.value
    end
    if length > STRING_LIMIT then
        return nil
    end
    local parts = {}
    for index, text in ipairs(node.strings) do
        parts[#parts + 1] = text
        if values[index] ~= nil then
            parts[#parts + 1] = values[index].value
        end
    end
    return stringConstant(table.concat(parts))
end

local function foldingEnabled(state: any): boolean
    return state.optimizationLevel >= 2 and not state.getfenvUsed and not state.setfenvUsed
end

function analyze(state: any, node: any): any?
    local kind = node.kind
    local result = nil
    if kind == "Group" then
        result = analyze(state, node.expr)
    elseif kind == "Nil" then
        result = nilConstant()
    elseif kind == "Boolean" then
        result = booleanConstant(node.value)
    elseif kind == "Number" then
        result = numberConstant(node.value)
    elseif kind == "String" then
        result = stringConstant(node.value)
    elseif kind == "Local" then
        result = state.locals[node.localVar] or state.tableLocals[node.localVar]
    elseif kind == "Global" or kind == "Vararg" then
        result = nil
    elseif kind == "Call" then
        analyze(state, node.callee)
        local arguments = table.create(#node.args)
        for index, argument in ipairs(node.args) do
            arguments[index] = analyze(state, argument)
        end
        if foldingEnabled(state) and not node.selfCall then
            local owner, method = resolveGlobal(state, node.callee)
            local entry = if method ~= nil then registry.entry(owner, method) else nil
            if entry ~= nil and entry.fold then
                local foldable = true
                for index = 1, #node.args do
                    local argument = arguments[index]
                    if argument == nil or argument.kind == "table" then
                        foldable = false
                        break
                    end
                end
                if foldable then
                    result = builtinfold.fold(owner, method, arguments)
                end
            end
        end
    elseif kind == "IndexName" then
        local base = analyze(state, node.base)
        if base ~= nil and base.kind == "table" then
            result = base.props[node.name]
        elseif foldingEnabled(state) then
            local owner = resolveGlobal(state, node)
            if owner == "math" then
                result = builtinfold.mathConstant(node.name)
            end
        end
    elseif kind == "Index" then
        local index = analyze(state, node.key)
        local base = analyze(state, node.base)
        if base ~= nil and base.kind == "table" and index ~= nil and index.kind == "string" and #index.value > 0 then
            result = base.props[index.value]
        end
    elseif kind == "Function" then
        for _, statement in ipairs(node.body) do
            visitStat(state, statement)
        end
    elseif kind == "Table" then
        local props = {}
        local count = 0
        for _, item in ipairs(node.items) do
            local value = analyze(state, item.value)
            if item.key ~= nil then
                local key = analyze(state, item.key)
                if
                    key ~= nil
                    and key.kind == "string"
                    and #key.value > 0
                    and value ~= nil
                    and value.kind ~= "table"
                then
                    if props[key.value] == nil then
                        count += 1
                    end
                    props[key.value] = value
                end
            end
        end
        if count == #node.items then
            result = { kind = "table", props = props }
        end
    elseif kind == "Unary" then
        local argument = analyze(state, node.expr)
        if argument ~= nil then
            result = foldUnary(node.op, argument)
        end
    elseif kind == "Binary" then
        local left = analyze(state, node.left)
        local right = analyze(state, node.right)
        if left ~= nil then
            result = foldBinary(node.op, left, right)
        end
    elseif kind == "IfElse" then
        local condition = analyze(state, node.condition)
        local thenValue = analyze(state, node.thenExpr)
        local elseValue = analyze(state, node.elseExpr)
        if condition ~= nil then
            result = if isTruthful(condition) then thenValue else elseValue
        end
    elseif kind == "InterpString" then
        result = foldInterpString(state, node)
    end
    if result == nil or result.kind ~= "table" then
        state.values[node] = result
    end
    return result
end

function visitStat(state: any, statement: any)
    local kind = statement.kind
    if kind == "Local" then
        local vars = statement.vars
        local values = statement.values
        for index = 1, math.min(#vars, #values) do
            recordValue(state, vars[index], analyze(state, values[index]))
        end
        if #vars > #values then
            local last = values[#values]
            local multRet = last ~= nil and (last.kind == "Call" or last.kind == "Vararg")
            if not multRet then
                for index = #values + 1, #vars do
                    recordValue(state, vars[index], nilConstant())
                end
            end
        else
            for index = #vars + 1, #values do
                analyze(state, values[index])
            end
        end
    elseif kind == "LocalFunction" then
        analyze(state, statement.func)
    elseif kind == "Assign" then
        for _, variable in ipairs(statement.vars) do
            analyze(state, variable)
        end
        for _, value in ipairs(statement.values) do
            analyze(state, value)
        end
    elseif kind == "CompoundAssign" then
        analyze(state, statement.var)
        analyze(state, statement.value)
    elseif kind == "FunctionStat" then
        analyze(state, statement.target)
        analyze(state, statement.func)
    elseif kind == "CallStat" then
        analyze(state, statement.expr)
    elseif kind == "Do" then
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
    elseif kind == "If" then
        analyze(state, statement.condition)
        for _, child in ipairs(statement.thenBody) do
            visitStat(state, child)
        end
        if statement.elseBody ~= nil then
            visitStat(state, statement.elseBody)
        end
    elseif kind == "While" then
        analyze(state, statement.condition)
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
    elseif kind == "Repeat" then
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
        analyze(state, statement.condition)
    elseif kind == "For" then
        analyze(state, statement.from)
        analyze(state, statement.to)
        if statement.step ~= nil then
            analyze(state, statement.step)
        end
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
    elseif kind == "ForIn" then
        for _, value in ipairs(statement.values) do
            analyze(state, value)
        end
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
    elseif kind == "Return" then
        for _, value in ipairs(statement.values or {}) do
            analyze(state, value)
        end
    end
end

-- table mutation tracker: a local table keeps its constant map only if it never mutates or escapes
local markEscaped
local trackExpr
local trackStat

local function unwrap(expression: any): any
    while expression.kind == "Group" do
        expression = expression.expr
    end
    return expression
end

function markEscaped(tracker: any, expression: any)
    while expression ~= nil do
        local kind = expression.kind
        if kind == "Local" then
            tracker.escaped[expression.localVar] = true
            return
        elseif kind == "Group" then
            expression = expression.expr
        elseif kind == "IfElse" then
            markEscaped(tracker, expression.thenExpr)
            expression = expression.elseExpr
        elseif kind == "Binary" and (expression.op == "and" or expression.op == "or") then
            markEscaped(tracker, expression.left)
            expression = expression.right
        else
            return
        end
    end
end

local function markEscapedIndex(tracker: any, expression: any)
    if expression.kind == "IndexName" then
        markEscaped(tracker, expression.base)
    elseif expression.kind == "Index" then
        markEscaped(tracker, expression.base)
        markEscaped(tracker, expression.key)
    end
end

local function markEscapedBinaryOp(tracker: any, left: any, right: any, op: string)
    -- comparisons and and/or never pass both operands together to a metamethod
    if
        op == "lt"
        or op == "le"
        or op == "gt"
        or op == "ge"
        or op == "eq"
        or op == "ne"
        or op == "and"
        or op == "or"
    then
        return
    end
    markEscaped(tracker, left)
    markEscaped(tracker, right)
end

function trackExpr(tracker: any, expression: any)
    local kind = expression.kind
    if kind == "Call" then
        if expression.selfCall then
            markEscapedIndex(tracker, expression.callee)
        end
        for _, argument in ipairs(expression.args) do
            markEscaped(tracker, argument)
        end
        trackExpr(tracker, expression.callee)
        for _, argument in ipairs(expression.args) do
            trackExpr(tracker, argument)
        end
    elseif kind == "Table" then
        for _, item in ipairs(expression.items) do
            if item.key ~= nil then
                markEscaped(tracker, item.key)
            end
            markEscaped(tracker, item.value)
        end
        for _, item in ipairs(expression.items) do
            if item.key ~= nil then
                trackExpr(tracker, item.key)
            end
            trackExpr(tracker, item.value)
        end
    elseif kind == "Binary" then
        markEscapedBinaryOp(tracker, expression.left, expression.right, expression.op)
        trackExpr(tracker, expression.left)
        trackExpr(tracker, expression.right)
    elseif kind == "Index" then
        markEscaped(tracker, expression.key)
        trackExpr(tracker, expression.base)
        trackExpr(tracker, expression.key)
    elseif kind == "IndexName" then
        trackExpr(tracker, expression.base)
    elseif kind == "Group" or kind == "Unary" then
        trackExpr(tracker, expression.expr)
    elseif kind == "IfElse" then
        trackExpr(tracker, expression.condition)
        trackExpr(tracker, expression.thenExpr)
        trackExpr(tracker, expression.elseExpr)
    elseif kind == "Function" then
        for _, statement in ipairs(expression.body) do
            trackStat(tracker, statement)
        end
    elseif kind == "InterpString" then
        for _, value in ipairs(expression.expressions) do
            trackExpr(tracker, value)
        end
    end
end

function trackStat(tracker: any, statement: any)
    local kind = statement.kind
    if kind == "Local" then
        if #statement.vars == 1 and #statement.values == 1 then
            local localVariable = statement.vars[1]
            if not localVariable.written and unwrap(statement.values[1]).kind == "Table" then
                tracker.candidates[localVariable] = true
            end
        end
        for _, value in ipairs(statement.values) do
            markEscaped(tracker, value)
            trackExpr(tracker, value)
        end
    elseif kind == "LocalFunction" then
        trackExpr(tracker, statement.func)
    elseif kind == "Assign" then
        for _, target in ipairs(statement.vars) do
            markEscapedIndex(tracker, target)
        end
        for _, target in ipairs(statement.vars) do
            trackExpr(tracker, target)
        end
        for _, value in ipairs(statement.values) do
            markEscaped(tracker, value)
            trackExpr(tracker, value)
        end
    elseif kind == "CompoundAssign" then
        markEscapedIndex(tracker, statement.var)
        markEscapedBinaryOp(tracker, statement.var, statement.value, statement.op)
        trackExpr(tracker, statement.var)
        trackExpr(tracker, statement.value)
    elseif kind == "FunctionStat" then
        markEscapedIndex(tracker, statement.target)
        trackExpr(tracker, statement.target)
        trackExpr(tracker, statement.func)
    elseif kind == "CallStat" then
        trackExpr(tracker, statement.expr)
    elseif kind == "Do" then
        for _, child in ipairs(statement.body) do
            trackStat(tracker, child)
        end
    elseif kind == "If" then
        trackExpr(tracker, statement.condition)
        for _, child in ipairs(statement.thenBody) do
            trackStat(tracker, child)
        end
        if statement.elseBody ~= nil then
            trackStat(tracker, statement.elseBody)
        end
    elseif kind == "While" then
        trackExpr(tracker, statement.condition)
        for _, child in ipairs(statement.body) do
            trackStat(tracker, child)
        end
    elseif kind == "Repeat" then
        for _, child in ipairs(statement.body) do
            trackStat(tracker, child)
        end
        trackExpr(tracker, statement.condition)
    elseif kind == "For" then
        trackExpr(tracker, statement.from)
        trackExpr(tracker, statement.to)
        if statement.step ~= nil then
            trackExpr(tracker, statement.step)
        end
        for _, child in ipairs(statement.body) do
            trackStat(tracker, child)
        end
    elseif kind == "ForIn" then
        for _, value in ipairs(statement.values) do
            markEscaped(tracker, value)
        end
        for _, value in ipairs(statement.values) do
            trackExpr(tracker, value)
        end
        for _, child in ipairs(statement.body) do
            trackStat(tracker, child)
        end
    elseif kind == "Return" then
        for _, value in ipairs(statement.values or {}) do
            markEscaped(tracker, value)
            trackExpr(tracker, value)
        end
    end
end

local function collectTableKinds(tree: any): { [any]: boolean }
    local tracker = { escaped = {}, candidates = {} }
    for _, statement in ipairs(tree.body) do
        trackStat(tracker, statement)
    end
    local kinds = {}
    for localVariable in pairs(tracker.candidates) do
        if not tracker.escaped[localVariable] then
            kinds[localVariable] = true
        end
    end
    return kinds
end

local function newState(tree: any, options: any?): any
    return {
        values = {},
        locals = {},
        tableLocals = {},
        tableKinds = collectTableKinds(tree),
        optimizationLevel = if options ~= nil then options.optimizationLevel or 1 else 1,
        getfenvUsed = options ~= nil and options.getfenvUsed == true,
        setfenvUsed = options ~= nil and options.setfenvUsed == true,
        globals = if options ~= nil then options.globals or {} else {},
    }
end

function constants.run(tree: any, options: any?): any
    local state = newState(tree, options)
    for _, statement in ipairs(tree.body) do
        visitStat(state, statement)
    end
    return state
end

-- a region folds a function or loop body with constant overrides, then restores everything it wrote
function constants.region(base: any, overrides: { [any]: any }?): any
    local state = {
        values = {},
        locals = table.clone(base.locals),
        tableLocals = table.clone(base.tableLocals),
        tableKinds = base.tableKinds,
        optimizationLevel = base.optimizationLevel,
        getfenvUsed = base.getfenvUsed,
        setfenvUsed = base.setfenvUsed,
        globals = base.globals,
        changes = {},
    }
    if overrides ~= nil then
        for localVariable, constant in pairs(overrides) do
            state.changes[#state.changes + 1] = { localVariable = localVariable, value = localVariable.constantValue }
            localVariable.constantValue = constant
            state.locals[localVariable] = constant
        end
    end
    return state
end

function constants.analyzeBody(state: any, body: { any })
    for _, statement in ipairs(body) do
        visitStat(state, statement)
    end
end

function constants.closeRegion(state: any)
    for index = #state.changes, 1, -1 do
        local change = state.changes[index]
        change.localVariable.constantValue = change.value
    end
end

return constants
