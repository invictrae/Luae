-- Value tracking records which globals are written anywhere in the chunk and what initializer each local has.
local analysis = {}

local WRITTEN = "written"
local MUTABLE = "mutable"

local visitStat

local function visitExpr(expr: any, globals: { [string]: string })
    if expr == nil then
        return
    end
    local kind = expr.kind
    if kind == "Function" then
        for _, statement in ipairs(expr.body) do
            visitStat(statement, globals)
        end
    elseif kind == "Group" or kind == "Unary" then
        visitExpr(expr.expr, globals)
    elseif kind == "Binary" then
        visitExpr(expr.left, globals)
        visitExpr(expr.right, globals)
    elseif kind == "IfElse" then
        visitExpr(expr.condition, globals)
        visitExpr(expr.thenExpr, globals)
        visitExpr(expr.elseExpr, globals)
    elseif kind == "Index" then
        visitExpr(expr.base, globals)
        visitExpr(expr.key, globals)
    elseif kind == "IndexName" then
        visitExpr(expr.base, globals)
    elseif kind == "Call" then
        visitExpr(expr.callee, globals)
        for _, argument in ipairs(expr.args) do
            visitExpr(argument, globals)
        end
    elseif kind == "Table" then
        for _, item in ipairs(expr.items) do
            visitExpr(item.key, globals)
            visitExpr(item.value, globals)
        end
    elseif kind == "InterpString" then
        for _, value in ipairs(expr.expressions) do
            visitExpr(value, globals)
        end
    end
end

local function assignTarget(target: any, globals: { [string]: string })
    if target.kind == "Local" then
        target.localVar.written = true
    elseif target.kind == "Global" then
        globals[target.name] = WRITTEN
    else
        visitExpr(target, globals)
    end
end

local function visitBlock(body: { any }, globals: { [string]: string })
    for _, statement in ipairs(body) do
        visitStat(statement, globals)
    end
end

function visitStat(statement: any, globals: { [string]: string })
    local kind = statement.kind
    if kind == "Local" then
        for index, localVariable in ipairs(statement.vars) do
            localVariable.init = statement.values[index]
        end
        for _, value in ipairs(statement.values) do
            visitExpr(value, globals)
        end
    elseif kind == "LocalFunction" then
        statement.localVar.init = statement.func
        visitExpr(statement.func, globals)
    elseif kind == "Assign" then
        for _, target in ipairs(statement.vars) do
            assignTarget(target, globals)
        end
        for _, value in ipairs(statement.values) do
            visitExpr(value, globals)
        end
    elseif kind == "CompoundAssign" then
        assignTarget(statement.var, globals)
        visitExpr(statement.value, globals)
    elseif kind == "FunctionStat" then
        assignTarget(statement.target, globals)
        visitExpr(statement.func, globals)
    elseif kind == "CallStat" then
        visitExpr(statement.expr, globals)
    elseif kind == "Return" then
        for _, value in ipairs(statement.values or {}) do
            visitExpr(value, globals)
        end
    elseif kind == "Do" then
        visitBlock(statement.body, globals)
    elseif kind == "If" then
        visitExpr(statement.condition, globals)
        visitBlock(statement.thenBody, globals)
        if statement.elseBody ~= nil then
            visitStat(statement.elseBody, globals)
        end
    elseif kind == "While" then
        visitExpr(statement.condition, globals)
        visitBlock(statement.body, globals)
    elseif kind == "Repeat" then
        visitBlock(statement.body, globals)
        visitExpr(statement.condition, globals)
    elseif kind == "For" then
        visitExpr(statement.from, globals)
        visitExpr(statement.to, globals)
        visitExpr(statement.step, globals)
        visitBlock(statement.body, globals)
    elseif kind == "ForIn" then
        for _, value in ipairs(statement.values) do
            visitExpr(value, globals)
        end
        visitBlock(statement.body, globals)
    end
end

function analysis.run(tree: any): { [string]: string }
    local globals = { _G = MUTABLE }
    visitBlock(tree.body, globals)
    return globals
end

return analysis
