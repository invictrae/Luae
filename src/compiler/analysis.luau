-- Value tracking records which globals are written anywhere in the chunk, where each local is declared and last read,
-- whether a nested function captures it, and whether the chunk uses getfenv or setfenv.
local analysis = {}

local WRITTEN = "written"
local MUTABLE = "mutable"

local visitStat

local function declare(state: any, localVariable: any, block: any?)
    localVariable.functionDepth = state.functionDepth
    localVariable.loopDepth = state.loopDepth
    localVariable.block = block
end

local function recordUse(state: any, localVariable: any)
    localVariable.lastUseStatement = state.currentStatement
    if localVariable.functionDepth < state.functionDepth then
        localVariable.nonLexicalUse = true
        localVariable.captured = true
    end
end

local function visitFunction(state: any, expr: any)
    local savedBlock = state.block
    local savedLoopDepth = state.loopDepth
    expr.functionDepth = state.functionDepth
    state.functionDepth += 1
    state.loopDepth = 0
    state.block = expr.body
    for _, parameter in ipairs(expr.params) do
        -- Arguments are never released early or debug-ranged like block locals, so they carry no block.
        parameter.functionDepth = state.functionDepth
        parameter.loopDepth = 0
    end
    for _, statement in ipairs(expr.body) do
        visitStat(state, statement)
    end
    state.block = savedBlock
    state.loopDepth = savedLoopDepth
    state.functionDepth -= 1
end

local function visitExpr(state: any, expr: any)
    if expr == nil then
        return
    end
    local kind = expr.kind
    if kind == "Function" then
        visitFunction(state, expr)
    elseif kind == "Group" or kind == "Unary" then
        visitExpr(state, expr.expr)
    elseif kind == "Binary" then
        visitExpr(state, expr.left)
        visitExpr(state, expr.right)
    elseif kind == "IfElse" then
        visitExpr(state, expr.condition)
        visitExpr(state, expr.thenExpr)
        visitExpr(state, expr.elseExpr)
    elseif kind == "Index" then
        visitExpr(state, expr.base)
        visitExpr(state, expr.key)
    elseif kind == "IndexName" then
        visitExpr(state, expr.base)
    elseif kind == "Call" then
        visitExpr(state, expr.callee)
        for _, argument in ipairs(expr.args) do
            visitExpr(state, argument)
        end
    elseif kind == "Table" then
        for _, item in ipairs(expr.items) do
            visitExpr(state, item.key)
            visitExpr(state, item.value)
        end
    elseif kind == "InterpString" then
        for _, value in ipairs(expr.expressions) do
            visitExpr(state, value)
        end
    elseif kind == "Local" then
        recordUse(state, expr.localVar)
    elseif kind == "Global" then
        if expr.name == "getfenv" then
            state.getfenvUsed = true
        elseif expr.name == "setfenv" then
            state.setfenvUsed = true
        end
    end
end

local function assignTarget(state: any, target: any)
    if target.kind == "Local" then
        local localVariable = target.localVar
        localVariable.written = true
        recordUse(state, localVariable)
    elseif target.kind == "Global" then
        state.globals[target.name] = WRITTEN
    else
        visitExpr(state, target)
    end
end

local function visitBlock(state: any, body: { any })
    local saved = state.block
    state.block = body
    for _, statement in ipairs(body) do
        visitStat(state, statement)
    end
    state.block = saved
end

function visitStat(state: any, statement: any)
    state.statementIndex += 1
    statement.statementIndex = state.statementIndex
    state.currentStatement = statement.statementIndex
    local kind = statement.kind
    if kind == "Local" then
        for index, localVariable in ipairs(statement.vars) do
            localVariable.init = statement.values[index]
            declare(state, localVariable, state.block)
        end
        for _, value in ipairs(statement.values) do
            visitExpr(state, value)
        end
    elseif kind == "LocalFunction" then
        statement.localVar.init = statement.func
        declare(state, statement.localVar, state.block)
        visitExpr(state, statement.func)
    elseif kind == "Assign" then
        for _, target in ipairs(statement.vars) do
            assignTarget(state, target)
        end
        for _, value in ipairs(statement.values) do
            visitExpr(state, value)
        end
    elseif kind == "CompoundAssign" then
        assignTarget(state, statement.var)
        visitExpr(state, statement.value)
    elseif kind == "FunctionStat" then
        assignTarget(state, statement.target)
        visitExpr(state, statement.func)
    elseif kind == "CallStat" then
        visitExpr(state, statement.expr)
    elseif kind == "Return" then
        for _, value in ipairs(statement.values or {}) do
            visitExpr(state, value)
        end
    elseif kind == "Do" then
        visitBlock(state, statement.body)
    elseif kind == "If" then
        visitExpr(state, statement.condition)
        visitBlock(state, statement.thenBody)
        if statement.elseBody ~= nil then
            visitStat(state, statement.elseBody)
        end
    elseif kind == "While" then
        visitExpr(state, statement.condition)
        state.loopDepth += 1
        visitBlock(state, statement.body)
        state.loopDepth -= 1
    elseif kind == "Repeat" then
        state.loopDepth += 1
        visitBlock(state, statement.body)
        state.loopDepth -= 1
        visitExpr(state, statement.condition)
    elseif kind == "For" then
        visitExpr(state, statement.from)
        visitExpr(state, statement.to)
        visitExpr(state, statement.step)
        state.loopDepth += 1
        declare(state, statement.var, nil)
        visitBlock(state, statement.body)
        state.loopDepth -= 1
    elseif kind == "ForIn" then
        for _, value in ipairs(statement.values) do
            visitExpr(state, value)
        end
        state.loopDepth += 1
        for _, localVariable in ipairs(statement.vars) do
            declare(state, localVariable, nil)
        end
        visitBlock(state, statement.body)
        state.loopDepth -= 1
    end
end

function analysis.run(tree: any): { globals: { [string]: string }, getfenvUsed: boolean, setfenvUsed: boolean }
    local state = {
        globals = { _G = MUTABLE },
        functionDepth = 0,
        loopDepth = 0,
        statementIndex = 0,
        currentStatement = 0,
        block = tree.body,
        getfenvUsed = false,
        setfenvUsed = false,
    }
    visitBlock(state, tree.body)
    return {
        globals = state.globals,
        getfenvUsed = state.getfenvUsed,
        setfenvUsed = state.setfenvUsed,
    }
end

return analysis
