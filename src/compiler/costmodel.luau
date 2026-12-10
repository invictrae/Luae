-- The packed compile cost model shared by O2 inlining and numeric-for unrolling.
local costmodel = {}

local LANES = 8
local SATURATED = 127

local function zeroModel(): { number }
    local model = table.create(LANES, 0)
    return model
end

local function literalMask(): { number }
    local mask = table.create(LANES, 255)
    return mask
end

local function clone(values: { number }): { number }
    return table.clone(values)
end

local function newCost(base: number?, constant: { number }?): any
    local cost = { model = zeroModel(), constant = table.create(LANES, 0) }
    if base ~= nil then
        cost.model[1] = math.min(base, SATURATED)
    end
    if constant ~= nil then
        cost.constant = clone(constant)
    end
    return cost
end

local function saturateAdd(left: number, right: number): number
    return math.min(SATURATED, left + right)
end

local function addModels(left: { number }, right: { number }): { number }
    local model = table.create(LANES)
    for lane = 1, LANES do
        model[lane] = saturateAdd(left[lane], right[lane])
    end
    return model
end

local function add(left: any, right: any): any
    return { model = addModels(left.model, right.model), constant = table.create(LANES, 0) }
end

local function addInto(left: any, right: any): any
    return add(left, right)
end

local function multiply(model: { number }, factor: number): any
    local result = table.create(LANES)
    local multiplier = math.min(factor, SATURATED)
    for lane = 1, LANES do
        result[lane] = math.min(SATURATED, model[lane] * multiplier)
    end
    return { model = result, constant = table.create(LANES, 0) }
end

local function fold(left: any, right: any): any
    local model = addModels(left.model, right.model)
    local constant = table.create(LANES)
    local allLiteral = true
    for lane = 1, LANES do
        constant[lane] = math.min(left.constant[lane], right.constant[lane])
        if constant[lane] == 0 then
            allLiteral = false
        end
    end
    if not allLiteral then
        for lane = 2, LANES do
            if constant[lane] ~= 0 then
                model[lane] = saturateAdd(model[lane], 1)
            end
        end
        model[1] = saturateAdd(model[1], 1)
    end
    return { model = model, constant = constant }
end

local function noModel(model: { number }): boolean
    for lane = 1, LANES do
        if model[lane] ~= 0 then
            return false
        end
    end
    return true
end

local function noMask(mask: { number }): boolean
    for lane = 1, LANES do
        if mask[lane] ~= 0 then
            return false
        end
    end
    return true
end

local function truth(constants: { [any]: any }, node: any): boolean?
    local constant = constants[node]
    if constant == nil then
        return nil
    end
    if constant.kind == "nil" then
        return false
    end
    if constant.kind == "boolean" then
        return constant.value
    end
    return true
end

-- A block terminates when one of its statements always does; loops are not visited.
function costmodel.alwaysTerminates(constants: { [any]: any }, node: any): boolean
    local kind = node.kind
    if kind == "Do" then
        for _, statement in ipairs(node.body) do
            if costmodel.alwaysTerminates(constants, statement) then
                return true
            end
        end
        return false
    end
    if kind == "Return" or kind == "Break" or kind == "Continue" then
        return true
    end
    if kind == "If" then
        local known = truth(constants, node.condition)
        if known == true then
            return costmodel.alwaysTerminates(constants, { kind = "Do", body = node.thenBody })
        end
        if known == false and node.elseBody ~= nil then
            return costmodel.alwaysTerminates(constants, node.elseBody)
        end
        if node.elseBody == nil then
            return false
        end
        local thenTerminates = costmodel.alwaysTerminates(constants, { kind = "Do", body = node.thenBody })
        return thenTerminates and costmodel.alwaysTerminates(constants, node.elseBody)
    end
    return false
end

local visitStat

local function visitBlock(context: any, body: { any })
    for _, statement in ipairs(body) do
        visitStat(context, statement)
        if costmodel.alwaysTerminates(context.constants, statement) then
            break
        end
    end
end

local function modelExpr(context: any, node: any): any
    if context.constants[node] ~= nil then
        return { model = zeroModel(), constant = literalMask() }
    end
    local kind = node.kind
    if kind == "Group" then
        return modelExpr(context, node.expr)
    elseif kind == "Nil" or kind == "Boolean" or kind == "Number" or kind == "String" then
        return { model = zeroModel(), constant = literalMask() }
    elseif kind == "Local" then
        local mask = context.vars[node.localVar]
        if mask == nil then
            mask = table.create(LANES, 0)
        end
        return { model = zeroModel(), constant = clone(mask) }
    elseif kind == "Global" then
        return newCost(1)
    elseif kind == "Vararg" then
        return newCost(3)
    elseif kind == "Call" then
        local builtin = context.builtin(node)
        local short = builtin and #node.args <= 3
        local cost = newCost(if builtin then 2 else 3)
        if not builtin then
            cost = addInto(cost, modelExpr(context, node.callee))
        end
        for _, argument in ipairs(node.args) do
            local argumentCost = modelExpr(context, argument)
            if noModel(argumentCost.model) and not short then
                cost = addInto(cost, newCost(1))
            else
                cost = addInto(cost, argumentCost)
            end
        end
        return cost
    elseif kind == "IndexName" then
        return addInto(modelExpr(context, node.base), newCost(1))
    elseif kind == "Index" then
        return addInto(addInto(modelExpr(context, node.base), modelExpr(context, node.key)), newCost(1))
    elseif kind == "Function" then
        return newCost(10)
    elseif kind == "Table" then
        local cost = newCost(10)
        for _, item in ipairs(node.items) do
            if item.key ~= nil then
                cost = addInto(cost, modelExpr(context, item.key))
            end
            cost = addInto(cost, modelExpr(context, item.value))
            cost = addInto(cost, newCost(1))
        end
        return cost
    elseif kind == "Unary" then
        return fold(modelExpr(context, node.expr), newCost(0, literalMask()))
    elseif kind == "Binary" then
        return fold(modelExpr(context, node.left), modelExpr(context, node.right))
    elseif kind == "IfElse" then
        local condition = modelExpr(context, node.condition)
        local cost = addInto(condition, modelExpr(context, node.thenExpr))
        cost = addInto(cost, modelExpr(context, node.elseExpr))
        return addInto(cost, newCost(2))
    elseif kind == "InterpString" then
        local cost = newCost(3)
        for _, expression in ipairs(node.expressions) do
            cost = addInto(cost, modelExpr(context, expression))
        end
        return cost
    end
    return newCost(0)
end

local function loop(context: any, body: { any }, iterationCost: any, factor: number)
    local before = context.result
    context.result = newCost(0)
    visitBlock(context, body)
    context.result = add(before, multiply(addInto(context.result, iterationCost), factor))
end

local function assignMask(context: any, node: any)
    if node.kind == "Local" and context.vars[node.localVar] ~= nil then
        context.vars[node.localVar] = table.create(LANES, 0)
    end
end

visitStat = function(context: any, statement: any)
    local kind = statement.kind
    if kind == "Local" then
        for index, value in ipairs(statement.values) do
            local valueCost = modelExpr(context, value)
            if index <= #statement.vars and not noMask(valueCost.constant) then
                context.vars[statement.vars[index]] = clone(valueCost.constant)
            end
            context.result = add(context.result, valueCost)
        end
    elseif kind == "LocalFunction" then
        context.result = add(context.result, modelExpr(context, statement.func))
    elseif kind == "Assign" then
        for _, variable in ipairs(statement.vars) do
            assignMask(context, variable)
        end
        local count = math.max(#statement.vars, #statement.values)
        for index = 1, count do
            local cost = newCost(0)
            if index <= #statement.vars then
                cost = addInto(cost, modelExpr(context, statement.vars[index]))
            end
            if index <= #statement.values then
                cost = addInto(cost, modelExpr(context, statement.values[index]))
            end
            if noModel(cost.model) then
                cost = newCost(1)
            end
            context.result = add(context.result, cost)
        end
    elseif kind == "CompoundAssign" then
        assignMask(context, statement.var)
        context.result = add(context.result, newCost(if statement.var.kind == "Local" then 1 else 2))
        context.result = add(context.result, modelExpr(context, statement.var))
        context.result = add(context.result, modelExpr(context, statement.value))
    elseif kind == "FunctionStat" then
        context.result = add(context.result, modelExpr(context, statement.target))
        context.result = add(context.result, modelExpr(context, statement.func))
    elseif kind == "CallStat" then
        context.result = add(context.result, modelExpr(context, statement.expr))
    elseif kind == "Do" then
        visitBlock(context, statement.body)
    elseif kind == "If" then
        local known = truth(context.constants, statement.condition)
        if known == false then
            if statement.elseBody ~= nil then
                visitStat(context, statement.elseBody)
            end
            return
        end
        if known == true then
            visitBlock(context, statement.thenBody)
            return
        end
        context.result = add(
            context.result,
            newCost(1 + if statement.elseBody ~= nil and statement.elseBody.kind ~= "If" then 1 else 0)
        )
        context.result = add(context.result, modelExpr(context, statement.condition))
        visitBlock(context, statement.thenBody)
        if statement.elseBody ~= nil then
            visitStat(context, statement.elseBody)
        end
    elseif kind == "While" or kind == "Repeat" then
        local condition = modelExpr(context, statement.condition)
        loop(context, statement.body, condition, 3)
    elseif kind == "For" then
        context.result = add(context.result, modelExpr(context, statement.from))
        context.result = add(context.result, modelExpr(context, statement.to))
        if statement.step ~= nil then
            context.result = add(context.result, modelExpr(context, statement.step))
        end
        local from = context.constants[statement.from]
        local to = context.constants[statement.to]
        local step = if statement.step ~= nil then context.constants[statement.step] else { kind = "number", value = 1 }
        local tripCount = -1
        if
            from ~= nil
            and from.kind == "number"
            and to ~= nil
            and to.kind == "number"
            and step ~= nil
            and step.kind == "number"
        then
            tripCount = costmodel.getTripCount(from.value, to.value, step.value)
        end
        loop(context, statement.body, newCost(1), if tripCount < 0 then 3 else tripCount)
    elseif kind == "ForIn" then
        for _, value in ipairs(statement.values) do
            context.result = add(context.result, modelExpr(context, value))
        end
        loop(context, statement.body, newCost(1), 3)
    elseif kind == "Break" or kind == "Continue" then
        context.result = add(context.result, newCost(1))
    elseif kind == "Return" then
        for _, value in ipairs(statement.values or {}) do
            context.result = add(context.result, modelExpr(context, value))
        end
    end
end

function costmodel.modelCost(body: { any }, vars: { any }, constants: { [any]: any }, builtin: (any) -> boolean): any
    local context = {
        constants = constants,
        builtin = builtin,
        vars = {},
        result = newCost(0),
    }
    for index, localVariable in ipairs(vars) do
        if index <= 7 then
            local mask = table.create(LANES, 0)
            mask[index + 1] = 255
            context.vars[localVariable] = mask
        end
    end
    visitBlock(context, body)
    return clone(context.result.model)
end

function costmodel.computeCost(model: { number }, varsConst: { boolean }?, count: number): number
    local cost = model[1]
    if cost == SATURATED then
        return cost
    end
    if varsConst == nil then
        return cost
    end
    for index = 0, math.min(count, 7) - 1 do
        if varsConst[index + 1] then
            cost -= model[index + 2]
        end
    end
    return cost
end

function costmodel.getTripCount(from: number, to: number, step: number): number
    local function integer(value: number): number?
        if value >= -32767 and value <= 32767 and value % 1 == 0 then
            return value
        end
        return nil
    end
    local fromInt = integer(from)
    local toInt = integer(to)
    local stepInt = integer(step)
    if fromInt == nil or toInt == nil or stepInt == nil or stepInt == 0 then
        return -1
    end
    if (stepInt < 0 and toInt > fromInt) or (stepInt > 0 and toInt < fromInt) then
        return 0
    end
    return math.floor((toInt - fromInt) / stepInt) + 1
end

return costmodel
