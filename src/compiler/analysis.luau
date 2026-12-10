-- Value tracking records which globals are written anywhere in the chunk, where each local is declared and last read,
-- whether a nested function captures it, and whether the chunk uses getfenv or setfenv.
local analysis = {}

local WRITTEN = "written"
local MUTABLE = "mutable"

local visitStat

local function declare(state, localVariable: any)
    localVariable.functionDepth = state.functionDepth
    localVariable.loopDepth = state.loopDepth
    localVariable.owner = state.owner
end

local function readLocal(state, localVariable: any, expr: any)
    localVariable.lastUsed = expr
    if localVariable.functionDepth < state.functionDepth then
        localVariable.nonLexicalUse = true
    end
end

local function visitFunction(state, expr: any)
    local savedOwner = state.owner
    local savedLoopDepth = state.loopDepth
    state.functionDepth += 1
    state.loopDepth = 0
    state.owner = expr.body
    for _, parameter in ipairs(expr.params) do
        declare(state, parameter)
    end
    for _, statement in ipairs(expr.body) do
        visitStat(state, statement)
    end
    state.owner = savedOwner
    state.loopDepth = savedLoopDepth
    state.functionDepth -= 1
end

local function visitExpr(state, expr: any)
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
        readLocal(state, expr.localVar, expr)
    elseif kind == "Global" then
        if expr.name == "getfenv" then
            state.getfenvUsed = true
        elseif expr.name == "setfenv" then
            state.setfenvUsed = true
        end
    end
end

local function assignTarget(state, target: any)
    if target.kind == "Local" then
        local localVariable = target.localVar
        localVariable.written = true
        readLocal(state, localVariable, target)
    elseif target.kind == "Global" then
        state.globals[target.name] = WRITTEN
    else
        visitExpr(state, target)
    end
end

local function visitBlock(state, body: { any })
    local saved = state.owner
    state.owner = body
    for _, statement in ipairs(body) do
        visitStat(state, statement)
    end
    state.owner = saved
end

function visitStat(state: any, statement: any)
    local kind = statement.kind
    if kind == "Local" then
        for index, localVariable in ipairs(statement.vars) do
            localVariable.init = statement.values[index]
            declare(state, localVariable)
        end
        for _, value in ipairs(statement.values) do
            visitExpr(state, value)
        end
    elseif kind == "LocalFunction" then
        statement.localVar.init = statement.func
        declare(state, statement.localVar)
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
        declare(state, statement.var)
        visitBlock(state, statement.body)
        state.loopDepth -= 1
    elseif kind == "ForIn" then
        for _, value in ipairs(statement.values) do
            visitExpr(state, value)
        end
        state.loopDepth += 1
        for _, localVariable in ipairs(statement.vars) do
            declare(state, localVariable)
        end
        visitBlock(state, statement.body)
        state.loopDepth -= 1
    end
end

function analysis.run(tree: any): any
    local state = {
        globals = { _G = MUTABLE },
        functionDepth = 0,
        loopDepth = 0,
        owner = tree.body,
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
