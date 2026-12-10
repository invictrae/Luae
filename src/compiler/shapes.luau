-- Table shape prediction for initially empty tables that are filled by later assignments.
local shapes = {}

local MAX_LOOP_BOUND = 16

local function tableHint(expression: any): any?
    if expression.kind == "Table" then
        return expression
    end
    if expression.kind == "Call" and not expression.selfCall and #expression.args == 2 then
        local callee = expression.callee
        if callee.kind == "Global" and callee.name == "setmetatable" and expression.args[1].kind == "Table" then
            return expression.args[1]
        end
    end
    return nil
end

local visitExpr
local visitStat

local function shapeOf(state: any, table: any): any
    local shape = state.shapes[table]
    if shape == nil then
        shape = { hashSize = 0, arraySize = 0 }
        state.shapes[table] = shape
    end
    return shape
end

local function assignFieldName(state: any, expression: any, name: string)
    if expression.kind ~= "Local" then
        return
    end
    local table = state.tables[expression.localVar]
    if table == nil then
        return
    end
    local fields = state.fields[table]
    if fields == nil then
        fields = {}
        state.fields[table] = fields
    end
    if not fields[name] then
        fields[name] = true
        shapeOf(state, table).hashSize += 1
    end
end

local function assignField(state: any, expression: any, index: any)
    if expression.kind ~= "Local" then
        return
    end
    local table = state.tables[expression.localVar]
    if table == nil then
        return
    end
    local shape = shapeOf(state, table)
    if index.kind == "Number" then
        if index.value == shape.arraySize + 1 then
            shape.arraySize += 1
        end
    elseif index.kind == "Local" then
        local bound = state.loops[index.localVar]
        if bound ~= nil and shape.arraySize == 0 then
            shape.arraySize = bound
        end
    end
end

local function assign(state: any, variable: any)
    if variable.kind == "IndexName" then
        assignFieldName(state, variable.base, variable.name)
    elseif variable.kind == "Index" then
        assignField(state, variable.base, variable.key)
    end
end

function visitExpr(state: any, expression: any)
    local kind = expression.kind
    if kind == "Function" then
        for _, statement in ipairs(expression.body) do
            visitStat(state, statement)
        end
    elseif kind == "Group" or kind == "Unary" then
        visitExpr(state, expression.expr)
    elseif kind == "Binary" then
        visitExpr(state, expression.left)
        visitExpr(state, expression.right)
    elseif kind == "IfElse" then
        visitExpr(state, expression.condition)
        visitExpr(state, expression.thenExpr)
        visitExpr(state, expression.elseExpr)
    elseif kind == "Index" then
        visitExpr(state, expression.base)
        visitExpr(state, expression.key)
    elseif kind == "IndexName" then
        visitExpr(state, expression.base)
    elseif kind == "Call" then
        visitExpr(state, expression.callee)
        for _, argument in ipairs(expression.args) do
            visitExpr(state, argument)
        end
    elseif kind == "Table" then
        for _, item in ipairs(expression.items) do
            if item.key ~= nil then
                visitExpr(state, item.key)
            end
            visitExpr(state, item.value)
        end
    elseif kind == "InterpString" then
        for _, value in ipairs(expression.expressions) do
            visitExpr(state, value)
        end
    end
end

function visitStat(state: any, statement: any)
    local kind = statement.kind
    if kind == "Local" then
        if #statement.vars == 1 and #statement.values == 1 then
            local hint = tableHint(statement.values[1])
            if hint ~= nil and #hint.items == 0 then
                state.tables[statement.vars[1]] = hint
            end
        end
        for _, value in ipairs(statement.values) do
            visitExpr(state, value)
        end
    elseif kind == "LocalFunction" then
        visitExpr(state, statement.func)
    elseif kind == "Assign" then
        for _, target in ipairs(statement.vars) do
            assign(state, target)
        end
        for _, value in ipairs(statement.values) do
            visitExpr(state, value)
        end
    elseif kind == "CompoundAssign" then
        -- Upstream predicts no field or index for a compound assignment, only visits its operands.
        visitExpr(state, statement.var)
        visitExpr(state, statement.value)
    elseif kind == "FunctionStat" then
        assign(state, statement.target)
        visitExpr(state, statement.func)
    elseif kind == "CallStat" then
        visitExpr(state, statement.expr)
    elseif kind == "Do" then
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
    elseif kind == "If" then
        visitExpr(state, statement.condition)
        for _, child in ipairs(statement.thenBody) do
            visitStat(state, child)
        end
        if statement.elseBody ~= nil then
            visitStat(state, statement.elseBody)
        end
    elseif kind == "While" then
        visitExpr(state, statement.condition)
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
    elseif kind == "Repeat" then
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
        visitExpr(state, statement.condition)
    elseif kind == "For" then
        local from = statement.from
        local to = statement.to
        if
            from.kind == "Number"
            and to.kind == "Number"
            and from.value == 1
            and to.value >= 1
            and to.value <= MAX_LOOP_BOUND
            and statement.step == nil
        then
            state.loops[statement.var] = math.floor(to.value)
        end
        visitExpr(state, from)
        visitExpr(state, to)
        if statement.step ~= nil then
            visitExpr(state, statement.step)
        end
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
    elseif kind == "ForIn" then
        for _, value in ipairs(statement.values) do
            visitExpr(state, value)
        end
        for _, child in ipairs(statement.body) do
            visitStat(state, child)
        end
    elseif kind == "Return" then
        for _, value in ipairs(statement.values or {}) do
            visitExpr(state, value)
        end
    end
end

function shapes.run(tree: any): { [any]: any }
    local state = { shapes = {}, tables = {}, fields = {}, loops = {} }
    for _, statement in ipairs(tree.body) do
        visitStat(state, statement)
    end
    return state.shapes
end

return shapes
