local Builder = require("./builder")
local bytecode = require("../bytecode")

local codegen = {}

local OP = bytecode.OP

local ARITHMETIC = {
    add = OP.ADD,
    sub = OP.SUB,
    mul = OP.MUL,
    div = OP.DIV,
    idiv = OP.IDIV,
    mod = OP.MOD,
    pow = OP.POW,
}

local UNARY = {
    ["not"] = OP.NOT,
    minus = OP.MINUS,
    length = OP.LENGTH,
}

local function findContinueLine(statement: any): number?
    local kind = statement.kind
    if kind == "Continue" then
        return statement.line
    elseif kind == "Do" or kind == "While" or kind == "Repeat" or kind == "For" then
        for _, child in ipairs(statement.body) do
            local line = findContinueLine(child)
            if line ~= nil then
                return line
            end
        end
    elseif kind == "If" then
        for _, child in ipairs(statement.thenBody) do
            local line = findContinueLine(child)
            if line ~= nil then
                return line
            end
        end
        if statement.elseBody ~= nil then
            return findContinueLine(statement.elseBody)
        end
    end
    return nil
end

local function findLocalUse(expr: any, locals: { any: boolean }): any?
    local kind = expr.kind
    if kind == "Local" then
        if locals[expr.localVar] then
            return expr.localVar
        end
    elseif kind == "Group" or kind == "Unary" then
        return findLocalUse(expr.expr, locals)
    elseif kind == "Binary" then
        return findLocalUse(expr.left, locals) or findLocalUse(expr.right, locals)
    elseif kind == "IfElse" then
        return findLocalUse(expr.condition, locals)
            or findLocalUse(expr.thenExpr, locals)
            or findLocalUse(expr.elseExpr, locals)
    elseif kind == "Index" then
        return findLocalUse(expr.base, locals) or findLocalUse(expr.key, locals)
    elseif kind == "IndexName" then
        return findLocalUse(expr.base, locals)
    elseif kind == "Call" then
        local found = findLocalUse(expr.callee, locals)
        if found ~= nil then
            return found
        end
        for _, argument in ipairs(expr.args) do
            found = findLocalUse(argument, locals)
            if found ~= nil then
                return found
            end
        end
    end
    return nil
end

local Codegen = {}
Codegen.__index = Codegen

function Codegen.new(options: { debugLevel: number }): any
    return setmetatable({
        builder = Builder.new(),
        debugLevel = options.debugLevel,
        regTop = 0,
        maxRegTop = 0,
        variables = {},
        captured = {},
        loops = {},
    }, Codegen)
end

function Codegen:emitLine(node: any)
    self:setLine(node.line or 1)
end

function Codegen:setLine(line: number)
    if self.debugLevel >= 1 then
        self.builder:setDebugLine(line)
    end
end

function Codegen:alloc(count: number): number
    local reg = self.regTop
    self.regTop += count
    if self.regTop > 255 then
        error("luae: register limit exceeded", 0)
    end
    if self.regTop > self.maxRegTop then
        self.maxRegTop = self.regTop
    end
    return reg
end

function Codegen:closeLocals(offset: number)
    local first = nil
    for reg in pairs(self.captured) do
        if reg >= offset and (first == nil or reg < first) then
            first = reg
        end
    end
    if first == nil then
        return
    end
    self.builder:emitABC(OP.CLOSEUPVALS, first, 0, 0)
    for reg in pairs(self.captured) do
        if reg >= offset then
            self.captured[reg] = nil
        end
    end
end

function Codegen:compileBlock(body: { any })
    local mark = self.regTop
    for _, statement in ipairs(body) do
        self:compileStat(statement)
    end
    self:closeLocals(mark)
    self.regTop = mark
end

function Codegen:compileExprAuto(node: any): number
    if node.kind == "Local" then
        local reg = self.variables[node.localVar]
        if reg ~= nil then
            return reg
        end
    end
    local reg = self:alloc(1)
    self:compileExpr(node, reg)
    return reg
end

function Codegen:compileConcat(node: any, target: number)
    local mark = self.regTop
    local base = self:alloc(2)
    self:compileExpr(node.left, base)
    self:compileExpr(node.right, base + 1)
    self.builder:emitABC(OP.CONCAT, target, base, base + 1)
    self.regTop = mark
end

function Codegen:compileCompareJump(node: any, negate: boolean): number
    local mark = self.regTop
    local jumpOp
    local swapped = false
    local op = node.op
    if op == "eq" then
        jumpOp = if negate then OP.JUMPIFNOTEQ else OP.JUMPIFEQ
    elseif op == "ne" then
        jumpOp = if negate then OP.JUMPIFEQ else OP.JUMPIFNOTEQ
    elseif op == "lt" then
        jumpOp = if negate then OP.JUMPIFNOTLT else OP.JUMPIFLT
    elseif op == "gt" then
        jumpOp = if negate then OP.JUMPIFNOTLT else OP.JUMPIFLT
        swapped = true
    elseif op == "le" then
        jumpOp = if negate then OP.JUMPIFNOTLE else OP.JUMPIFLE
    else
        jumpOp = if negate then OP.JUMPIFNOTLE else OP.JUMPIFLE
        swapped = true
    end

    local left = self:compileExprAuto(node.left)
    local right = self:compileExprAuto(node.right)
    local label = self.builder:emitLabel()
    self.builder:emitAD(jumpOp, if swapped then right else left, 0)
    self.builder:emitAux(if swapped then left else right)
    self.regTop = mark
    return label
end

function Codegen:compileComparisonValue(node: any, target: number)
    local jump = self:compileCompareJump(node, false)
    self.builder:emitABC(OP.LOADB, target, 0, 1)
    local thenLabel = self.builder:emitLabel()
    self.builder:emitABC(OP.LOADB, target, 1, 0)
    self.builder:patchJump(jump, thenLabel)
end

function Codegen:compileAndOr(node: any, target: number)
    local mark = self.regTop
    local reg = self:alloc(1)
    local jumps = {}
    self:compileConditionValue(node.left, reg, jumps, node.op == "or")
    self:compileExpr(node.right, reg)
    local label = self.builder:emitLabel()
    for _, jump in ipairs(jumps) do
        self.builder:patchJump(jump, label)
    end
    if target ~= reg then
        self.builder:emitABC(OP.MOVE, target, reg, 0)
    end
    self.regTop = mark
end

function Codegen:compileIfElse(node: any, target: number)
    local truth = self:constantTruth(node.condition)
    if truth ~= nil then
        self:compileExpr(if truth then node.thenExpr else node.elseExpr, target)
        return
    end
    local elseJumps = {}
    self:compileConditionValue(node.condition, nil, elseJumps, false)
    self:compileExpr(node.thenExpr, target)
    local thenLabel = self.builder:emitLabel()
    self.builder:emitAD(OP.JUMP, 0, 0)
    local elseLabel = self.builder:emitLabel()
    self:compileExpr(node.elseExpr, target)
    local endLabel = self.builder:emitLabel()
    for _, jump in ipairs(elseJumps) do
        self.builder:patchJump(jump, elseLabel)
    end
    self.builder:patchJump(thenLabel, endLabel)
end

function Codegen:compileCall(node: any, target: number, targetCount: number)
    local mark = self.regTop
    local base = self:alloc(1 + #node.args)
    self.regTop = base + 1
    self:compileExpr(node.callee, base)
    for index, argument in ipairs(node.args) do
        self.regTop = base + 1 + index
        self:compileExpr(argument, base + index)
    end
    self.regTop = base + 1 + #node.args
    self:emitLine(node)
    self.builder:emitABC(OP.CALL, base, #node.args + 1, targetCount + 1)
    for index = 1, targetCount do
        self.builder:emitABC(OP.MOVE, target + index - 1, base + index - 1, 0)
    end
    self.regTop = mark
end

function Codegen:constantTruth(node: any): boolean?
    local kind = node.kind
    if kind == "Nil" then
        return false
    elseif kind == "Boolean" then
        return node.value
    elseif kind == "Number" or kind == "String" then
        return true
    elseif kind == "Group" then
        return self:constantTruth(node.expr)
    end
    return nil
end

function Codegen:compileConditionValue(node: any, target: number?, jumps: { number }, onlyTruth: boolean)
    local truth = self:constantTruth(node)
    if truth ~= nil then
        if truth == onlyTruth then
            if target ~= nil then
                self:compileExpr(node, target)
            end
            local label = self.builder:emitLabel()
            self.builder:emitAD(OP.JUMP, 0, 0)
            jumps[#jumps + 1] = label
        end
        return
    end

    local kind = node.kind
    if kind == "Group" then
        self:compileConditionValue(node.expr, target, jumps, onlyTruth)
        return
    elseif kind == "Unary" and node.op == "not" and target == nil then
        self:compileConditionValue(node.expr, target, jumps, not onlyTruth)
        return
    elseif kind == "Binary" and (node.op == "and" or node.op == "or") then
        local and_ = node.op == "and"
        if onlyTruth == and_ then
            local elseJumps = {}
            self:compileConditionValue(node.left, nil, elseJumps, not onlyTruth)
            self:compileConditionValue(node.right, target, jumps, onlyTruth)
            local label = self.builder:emitLabel()
            for _, jump in ipairs(elseJumps) do
                self.builder:patchJump(jump, label)
            end
        else
            self:compileConditionValue(node.left, target, jumps, onlyTruth)
            self:compileConditionValue(node.right, target, jumps, onlyTruth)
        end
        return
    elseif
        kind == "Binary"
        and (
            node.op == "eq"
            or node.op == "ne"
            or node.op == "lt"
            or node.op == "le"
            or node.op == "gt"
            or node.op == "ge"
        )
    then
        if target ~= nil then
            self.builder:emitABC(OP.LOADB, target, if onlyTruth then 1 else 0, 0)
        end
        jumps[#jumps + 1] = self:compileCompareJump(node, not onlyTruth)
        return
    end

    local mark = self.regTop
    local reg
    if target ~= nil then
        reg = target
        self:compileExpr(node, reg)
    else
        reg = self:compileExprAuto(node)
    end
    local label = self.builder:emitLabel()
    self.builder:emitAD(if onlyTruth then OP.JUMPIF else OP.JUMPIFNOT, reg, 0)
    jumps[#jumps + 1] = label
    self.regTop = mark
end

function Codegen:compileExpr(node: any, target: number)
    self:emitLine(node)
    local kind = node.kind
    local builder = self.builder

    if kind == "Group" then
        self:compileExpr(node.expr, target)
    elseif kind == "Nil" then
        builder:emitABC(OP.LOADNIL, target, 0, 0)
    elseif kind == "Boolean" then
        builder:emitABC(OP.LOADB, target, if node.value then 1 else 0, 0)
    elseif kind == "Number" then
        builder:emitAD(OP.LOADK, target, builder:addConstantNumber(node.value))
    elseif kind == "String" then
        builder:emitAD(OP.LOADK, target, builder:addConstantString(node.value))
    elseif kind == "Local" then
        local reg = self.variables[node.localVar]
        if reg == nil then
            error("luae: unbound local " .. node.localVar.name, 0)
        end
        if reg ~= target then
            builder:emitABC(OP.MOVE, target, reg, 0)
        end
    elseif kind == "Global" then
        builder:emitABC(OP.GETGLOBAL, target, 0, 0)
        builder:emitAux(builder:addConstantString(node.name))
    elseif kind == "IndexName" then
        local mark = self.regTop
        local base = self:compileExprAuto(node.base)
        self:setLine(node.indexLine)
        builder:emitABC(OP.GETTABLEKS, target, base, 0)
        builder:emitAux(builder:addConstantString(node.name))
        self.regTop = mark
    elseif kind == "Index" then
        local mark = self.regTop
        local base = self:compileExprAuto(node.base)
        local key = self:compileExprAuto(node.key)
        builder:emitABC(OP.GETTABLE, target, base, key)
        self.regTop = mark
    elseif kind == "Unary" then
        local mark = self.regTop
        local operand = self:compileExprAuto(node.expr)
        builder:emitABC(UNARY[node.op], target, operand, 0)
        self.regTop = mark
    elseif kind == "Binary" then
        if node.op == "and" or node.op == "or" then
            self:compileAndOr(node, target)
        elseif node.op == "concat" then
            self:compileConcat(node, target)
        elseif ARITHMETIC[node.op] ~= nil then
            local mark = self.regTop
            local left = self:compileExprAuto(node.left)
            local right = self:compileExprAuto(node.right)
            builder:emitABC(ARITHMETIC[node.op], target, left, right)
            self.regTop = mark
        else
            self:compileComparisonValue(node, target)
        end
    elseif kind == "IfElse" then
        self:compileIfElse(node, target)
    elseif kind == "Call" then
        self:compileCall(node, target, 1)
    else
        error("luae: unsupported expression " .. tostring(kind), 0)
    end
end

function Codegen:compileExprList(base: number, count: number, values: { any })
    local filled = math.min(#values, count)
    for index = 1, filled do
        self:compileExpr(values[index], base + index - 1)
    end
    for index = filled + 1, #values do
        self:compileSideEffect(values[index])
    end
    for index = #values + 1, count do
        self.builder:emitABC(OP.LOADNIL, base + index - 1, 0, 0)
    end
end

function Codegen:compileSideEffect(node: any)
    local mark = self.regTop
    local reg = self:alloc(1)
    self:compileExpr(node, reg)
    self.regTop = mark
end

function Codegen:compileLValue(node: any): any
    self:emitLine(node)
    if node.kind == "Local" then
        return { kind = "local", reg = self.variables[node.localVar], line = node.line }
    elseif node.kind == "Global" then
        return { kind = "global", name = node.name, line = node.line }
    elseif node.kind == "IndexName" then
        -- copy the base so the target table doesn't change across the assignment list
        local base = self:alloc(1)
        self:compileExpr(node.base, base)
        return { kind = "indexName", base = base, name = node.name, line = node.base.line }
    elseif node.kind == "Index" then
        local base = self:alloc(1)
        self:compileExpr(node.base, base)
        local key = self:alloc(1)
        self:compileExpr(node.key, key)
        return { kind = "index", base = base, index = key, line = node.key.line }
    end
    error("luae: unsupported assignment target " .. tostring(node.kind), 0)
end

function Codegen:readValue(lvalue: any, target: number)
    local builder = self.builder
    self:setLine(lvalue.line)
    if lvalue.kind == "local" then
        if target ~= lvalue.reg then
            builder:emitABC(OP.MOVE, target, lvalue.reg, 0)
        end
    elseif lvalue.kind == "global" then
        builder:emitABC(OP.GETGLOBAL, target, 0, 0)
        builder:emitAux(builder:addConstantString(lvalue.name))
    elseif lvalue.kind == "indexName" then
        builder:emitABC(OP.GETTABLEKS, target, lvalue.base, 0)
        builder:emitAux(builder:addConstantString(lvalue.name))
    else
        builder:emitABC(OP.GETTABLE, target, lvalue.base, lvalue.index)
    end
end

function Codegen:assignValue(lvalue: any, source: number)
    local builder = self.builder
    self:setLine(lvalue.line)
    if lvalue.kind == "local" then
        if source ~= lvalue.reg then
            builder:emitABC(OP.MOVE, lvalue.reg, source, 0)
        end
    elseif lvalue.kind == "global" then
        builder:emitABC(OP.SETGLOBAL, source, 0, 0)
        builder:emitAux(builder:addConstantString(lvalue.name))
    elseif lvalue.kind == "indexName" then
        builder:emitABC(OP.SETTABLEKS, source, lvalue.base, 0)
        builder:emitAux(builder:addConstantString(lvalue.name))
    else
        builder:emitABC(OP.SETTABLE, source, lvalue.base, lvalue.index)
    end
end

function Codegen:validateContinueUntil(node: any)
    local first: any = nil
    for index, statement in ipairs(node.body) do
        local line = findContinueLine(statement)
        if line ~= nil then
            first = { index = index, line = line }
            break
        end
    end
    if first == nil then
        return
    end
    local after: { any: boolean } = {}
    for index = first.index + 1, #node.body do
        local statement = node.body[index]
        if statement.kind == "Local" then
            for _, localVariable in ipairs(statement.vars) do
                after[localVariable] = true
            end
        end
    end
    local used = findLocalUse(node.condition, after)
    if used ~= nil then
        error({
            line = node.condition.line,
            message = string.format(
                "Local %s used in the repeat..until condition is undefined because continue statement on line %d jumps over it",
                used.name,
                first.line
            ),
        }, 0)
    end
end

function Codegen:compileStat(node: any)
    self:emitLine(node)
    local kind = node.kind
    local builder = self.builder

    if kind == "Local" then
        local count = #node.vars
        local regs = self:alloc(count)
        self:compileExprList(regs, count, node.values)
        for index, localVariable in ipairs(node.vars) do
            self.variables[localVariable] = regs + index - 1
        end
    elseif kind == "Assign" then
        local mark = self.regTop
        local lvalues = {}
        for index, variable in ipairs(node.vars) do
            lvalues[index] = self:compileLValue(variable)
        end
        local regs = self:alloc(#node.vars)
        self:compileExprList(regs, #node.vars, node.values)
        for index, lvalue in ipairs(lvalues) do
            self:assignValue(lvalue, regs + index - 1)
        end
        self.regTop = mark
    elseif kind == "CompoundAssign" then
        local mark = self.regTop
        local lvalue = self:compileLValue(node.var)
        local target
        if lvalue.kind == "local" then
            target = lvalue.reg
        else
            target = self:alloc(1)
            self:readValue(lvalue, target)
        end
        local valueMark = self.regTop
        if node.op == "concat" then
            local base = self:alloc(2)
            self.builder:emitABC(OP.MOVE, base, target, 0)
            self:compileExpr(node.value, base + 1)
            self.builder:emitABC(OP.CONCAT, target, base, base + 1)
        else
            local value = self:compileExprAuto(node.value)
            self.builder:emitABC(ARITHMETIC[node.op], target, target, value)
        end
        self.regTop = valueMark
        if lvalue.kind ~= "local" then
            self:assignValue(lvalue, target)
        end
        self.regTop = mark
    elseif kind == "CallStat" then
        self:compileCall(node.expr, 0, 0)
    elseif kind == "Do" then
        self:compileBlock(node.body)
    elseif kind == "If" then
        local elseJumps = {}
        self:compileConditionValue(node.condition, nil, elseJumps, false)
        self:compileBlock(node.thenBody)
        if node.elseBody ~= nil then
            local thenLabel = builder:emitLabel()
            builder:emitAD(OP.JUMP, 0, 0)
            local elseLabel = builder:emitLabel()
            self:compileStat(node.elseBody)
            local endLabel = builder:emitLabel()
            for _, jump in ipairs(elseJumps) do
                builder:patchJump(jump, elseLabel)
            end
            builder:patchJump(thenLabel, endLabel)
        else
            local endLabel = builder:emitLabel()
            for _, jump in ipairs(elseJumps) do
                builder:patchJump(jump, endLabel)
            end
        end
    elseif kind == "While" then
        local loop = {
            localOffset = self.regTop,
            localOffsetContinue = self.regTop,
            breakJumps = {},
            continueJumps = {},
        }
        self.loops[#self.loops + 1] = loop
        local loopLabel = builder:emitLabel()
        local elseJumps = {}
        self:compileConditionValue(node.condition, nil, elseJumps, false)
        self:compileBlock(node.body)
        local continueLabel = builder:emitLabel()
        local backLabel = builder:emitLabel()
        builder:emitAD(OP.JUMPBACK, 0, 0)
        local endLabel = builder:emitLabel()
        builder:patchJump(backLabel, loopLabel)
        for _, jump in ipairs(elseJumps) do
            builder:patchJump(jump, endLabel)
        end
        for _, jump in ipairs(loop.breakJumps) do
            builder:patchJump(jump, endLabel)
        end
        for _, jump in ipairs(loop.continueJumps) do
            builder:patchJump(jump, continueLabel)
        end
        self.loops[#self.loops] = nil
    elseif kind == "Repeat" then
        self:validateContinueUntil(node)
        local loop = {
            localOffset = self.regTop,
            localOffsetContinue = self.regTop,
            breakJumps = {},
            continueJumps = {},
            isRepeat = true,
        }
        self.loops[#self.loops + 1] = loop
        local mark = self.regTop
        local loopLabel = builder:emitLabel()
        for _, statement in ipairs(node.body) do
            self:compileStat(statement)
        end
        local continueLabel = builder:emitLabel()
        local endJumps = {}
        self:compileConditionValue(node.condition, nil, endJumps, true)
        self:closeLocals(mark)
        local backLabel = builder:emitLabel()
        builder:emitAD(OP.JUMPBACK, 0, 0)
        local endLabel = builder:emitLabel()
        builder:patchJump(backLabel, loopLabel)
        self:closeLocals(mark)
        self.regTop = mark
        for _, jump in ipairs(endJumps) do
            builder:patchJump(jump, endLabel)
        end
        for _, jump in ipairs(loop.breakJumps) do
            builder:patchJump(jump, endLabel)
        end
        for _, jump in ipairs(loop.continueJumps) do
            builder:patchJump(jump, continueLabel)
        end
        self.loops[#self.loops] = nil
    elseif kind == "For" then
        local loop = {
            localOffset = self.regTop,
            localOffsetContinue = self.regTop,
            breakJumps = {},
            continueJumps = {},
        }
        self.loops[#self.loops + 1] = loop
        local mark = self.regTop
        local regs = self:alloc(3)
        self:compileExpr(node.from, regs + 2)
        self:compileExpr(node.to, regs)
        if node.step ~= nil then
            self:compileExpr(node.step, regs + 1)
        else
            builder:emitABC(OP.LOADN, regs + 1, 1, 0)
        end
        local prepLabel = builder:emitLabel()
        builder:emitAD(OP.FORNPREP, regs, 0)
        local loopLabel = builder:emitLabel()
        local variableReg = self:alloc(1)
        builder:emitABC(OP.MOVE, variableReg, regs + 2, 0)
        self.variables[node.var] = variableReg
        self:compileBlock(node.body)
        local continueLabel = builder:emitLabel()
        local backLabel = builder:emitLabel()
        builder:emitAD(OP.FORNLOOP, regs, 0)
        local endLabel = builder:emitLabel()
        builder:patchJump(prepLabel, endLabel)
        builder:patchJump(backLabel, loopLabel)
        for _, jump in ipairs(loop.breakJumps) do
            builder:patchJump(jump, endLabel)
        end
        for _, jump in ipairs(loop.continueJumps) do
            builder:patchJump(jump, continueLabel)
        end
        self.regTop = mark
        self.loops[#self.loops] = nil
    elseif kind == "Break" then
        local loop = self.loops[#self.loops]
        self:closeLocals(loop.localOffset)
        local label = builder:emitLabel()
        builder:emitAD(OP.JUMP, 0, 0)
        loop.breakJumps[#loop.breakJumps + 1] = label
    elseif kind == "Continue" then
        local loop = self.loops[#self.loops]
        if loop.isRepeat and loop.continueOffset == nil then
            loop.localOffsetContinue = self.regTop
            loop.continueOffset = true
        end
        self:closeLocals(loop.localOffsetContinue)
        local label = builder:emitLabel()
        builder:emitAD(OP.JUMP, 0, 0)
        loop.continueJumps[#loop.continueJumps + 1] = label
    elseif kind == "Return" then
        local values = node.values or {}
        local mark = self.regTop
        local regs = self:alloc(math.max(#values, 1))
        for index, value in ipairs(values) do
            self:compileExpr(value, regs + index - 1)
        end
        self:emitLine(node)
        builder:emitABC(OP.RETURN, regs, #values + 1, 0)
        self:closeLocals(0)
        self.regTop = mark
    else
        error("luae: unsupported statement " .. tostring(kind), 0)
    end
end

function Codegen:compileChunk(tree: any): string
    local builder = self.builder
    local main = builder:beginFunction(0, true)
    builder:setFunctionLine(tree.line or 1)
    self:emitLine(tree)
    builder:emitABC(OP.PREPVARARGS, 0, 0, 0)
    for _, statement in ipairs(tree.body) do
        self:compileStat(statement)
    end
    builder:emitABC(OP.RETURN, 0, 1, 0)
    builder:endFunction(math.max(self.maxRegTop, 1))
    return builder:finalize(main)
end

function codegen.compile(tree: any, options: { debugLevel: number }): string
    return Codegen.new(options):compileChunk(tree)
end

return codegen
