local Builder = require("./builder")
local analysis = require("./analysis")
local bytecode = require("../bytecode")
local constants = require("./constants")
local costmodel = require("./costmodel")
local registry = require("../stdlib/registry")
local shapes = require("./shapes")

local codegen = {}

local OP = bytecode.OP
local CAPTURE = bytecode.CAPTURE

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

local function encodeHashSize(hashSize: number): number
    if hashSize == 0 then
        return 0
    end
    local log = 0
    while 2 ^ log < hashSize do
        log += 1
    end
    return log + 1
end

local function findContinueLine(statement: any): number?
    local kind = statement.kind
    if kind == "Continue" then
        return statement.line
    elseif kind == "Do" then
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

local findLocalUseStat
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
    elseif kind == "Table" then
        for _, item in ipairs(expr.items) do
            local found = item.key ~= nil and findLocalUse(item.key, locals) or nil
            found = found or findLocalUse(item.value, locals)
            if found ~= nil then
                return found
            end
        end
    elseif kind == "InterpString" then
        for _, value in ipairs(expr.expressions) do
            local found = findLocalUse(value, locals)
            if found ~= nil then
                return found
            end
        end
    elseif kind == "Function" then
        for _, statement in ipairs(expr.body) do
            local found = findLocalUseStat(statement, locals)
            if found ~= nil then
                return found
            end
        end
    end
    return nil
end

function findLocalUseStat(statement: any, locals: { any: boolean }): any?
    local kind = statement.kind
    if kind == "Local" or kind == "Return" then
        for _, value in ipairs(statement.values or {}) do
            local found = findLocalUse(value, locals)
            if found ~= nil then
                return found
            end
        end
    elseif kind == "Assign" then
        for _, value in ipairs(statement.values or {}) do
            local found = findLocalUse(value, locals)
            if found ~= nil then
                return found
            end
        end
        for _, variable in ipairs(statement.vars) do
            local found = findLocalUse(variable, locals)
            if found ~= nil then
                return found
            end
        end
    elseif kind == "LocalFunction" then
        return findLocalUse(statement.func, locals)
    elseif kind == "FunctionStat" then
        return findLocalUse(statement.target, locals) or findLocalUse(statement.func, locals)
    elseif kind == "CompoundAssign" then
        return findLocalUse(statement.var, locals) or findLocalUse(statement.value, locals)
    elseif kind == "CallStat" then
        return findLocalUse(statement.expr, locals)
    elseif kind == "Do" then
        for _, child in ipairs(statement.body) do
            local found = findLocalUseStat(child, locals)
            if found ~= nil then
                return found
            end
        end
    elseif kind == "If" then
        local found = findLocalUse(statement.condition, locals)
        if found ~= nil then
            return found
        end
        for _, child in ipairs(statement.thenBody) do
            found = findLocalUseStat(child, locals)
            if found ~= nil then
                return found
            end
        end
        if statement.elseBody ~= nil then
            return findLocalUseStat(statement.elseBody, locals)
        end
    elseif kind == "While" then
        local found = findLocalUse(statement.condition, locals)
        if found ~= nil then
            return found
        end
        for _, child in ipairs(statement.body) do
            found = findLocalUseStat(child, locals)
            if found ~= nil then
                return found
            end
        end
    elseif kind == "Repeat" then
        for _, child in ipairs(statement.body) do
            local found = findLocalUseStat(child, locals)
            if found ~= nil then
                return found
            end
        end
        return findLocalUse(statement.condition, locals)
    elseif kind == "For" then
        local found = findLocalUse(statement.from, locals)
            or findLocalUse(statement.to, locals)
            or findLocalUse(statement.step, locals)
        if found ~= nil then
            return found
        end
        for _, child in ipairs(statement.body) do
            found = findLocalUseStat(child, locals)
            if found ~= nil then
                return found
            end
        end
    elseif kind == "ForIn" then
        for _, value in ipairs(statement.values) do
            local found = findLocalUse(value, locals)
            if found ~= nil then
                return found
            end
        end
        for _, child in ipairs(statement.body) do
            local found = findLocalUseStat(child, locals)
            if found ~= nil then
                return found
            end
        end
    end
    return nil
end

local collectFunctions

local function collectExpr(expr: any, out: { any })
    if expr == nil then
        return
    end
    local kind = expr.kind
    if kind == "Function" then
        for _, statement in ipairs(expr.body) do
            collectFunctions(statement, out)
        end
        out[#out + 1] = expr
    elseif kind == "Group" or kind == "Unary" then
        collectExpr(expr.expr, out)
    elseif kind == "Binary" then
        collectExpr(expr.left, out)
        collectExpr(expr.right, out)
    elseif kind == "IfElse" then
        collectExpr(expr.condition, out)
        collectExpr(expr.thenExpr, out)
        collectExpr(expr.elseExpr, out)
    elseif kind == "Index" then
        collectExpr(expr.base, out)
        collectExpr(expr.key, out)
    elseif kind == "IndexName" then
        collectExpr(expr.base, out)
    elseif kind == "Call" then
        collectExpr(expr.callee, out)
        for _, argument in ipairs(expr.args) do
            collectExpr(argument, out)
        end
    elseif kind == "Table" then
        for _, item in ipairs(expr.items) do
            collectExpr(item.key, out)
            collectExpr(item.value, out)
        end
    elseif kind == "InterpString" then
        for _, value in ipairs(expr.expressions) do
            collectExpr(value, out)
        end
    end
end

function collectFunctions(statement: any, out: { any })
    local kind = statement.kind
    if kind == "Local" or kind == "Return" then
        for _, value in ipairs(statement.values or {}) do
            collectExpr(value, out)
        end
    elseif kind == "Assign" then
        for _, value in ipairs(statement.values or {}) do
            collectExpr(value, out)
        end
        for _, variable in ipairs(statement.vars) do
            collectExpr(variable, out)
        end
    elseif kind == "LocalFunction" then
        collectExpr(statement.func, out)
    elseif kind == "FunctionStat" then
        collectExpr(statement.target, out)
        collectExpr(statement.func, out)
    elseif kind == "CompoundAssign" then
        collectExpr(statement.var, out)
        collectExpr(statement.value, out)
    elseif kind == "CallStat" then
        collectExpr(statement.expr, out)
    elseif kind == "Do" then
        for _, child in ipairs(statement.body) do
            collectFunctions(child, out)
        end
    elseif kind == "If" then
        collectExpr(statement.condition, out)
        for _, child in ipairs(statement.thenBody) do
            collectFunctions(child, out)
        end
        if statement.elseBody ~= nil then
            collectFunctions(statement.elseBody, out)
        end
    elseif kind == "While" then
        collectExpr(statement.condition, out)
        for _, child in ipairs(statement.body) do
            collectFunctions(child, out)
        end
    elseif kind == "Repeat" then
        for _, child in ipairs(statement.body) do
            collectFunctions(child, out)
        end
        collectExpr(statement.condition, out)
    elseif kind == "For" then
        collectExpr(statement.from, out)
        collectExpr(statement.to, out)
        collectExpr(statement.step, out)
        for _, child in ipairs(statement.body) do
            collectFunctions(child, out)
        end
    elseif kind == "ForIn" then
        for _, value in ipairs(statement.values) do
            collectExpr(value, out)
        end
        for _, child in ipairs(statement.body) do
            collectFunctions(child, out)
        end
    end
end

local MAX_LOCALS = 200
local MAX_UPVALUES = 200
local MAX_REGISTERS = 255

local function fail(line: number, message: string): never
    local detail = "luae: " .. message
    error(
        setmetatable({ line = line, message = message }, {
            __tostring = function()
                return detail
            end,
        }),
        0
    )
end

local Codegen = {}
Codegen.__index = Codegen

function Codegen.new(options: { debugLevel: number, optimizationLevel: number? }): any
    return setmetatable({
        builder = Builder.new(),
        debugLevel = options.debugLevel,
        optimizationLevel = options.optimizationLevel or 1,
        constants = {},
        constantState = nil,
        tableShapes = {},
        globals = {},
        getfenvUsed = false,
        setfenvUsed = false,
        line = 1,
        regTop = 0,
        maxRegTop = 0,
        activeLocals = 0,
        localStack = {},
        locals = {},
        freeLocalRegs = {},
        regUses = {},
        -- Live locals only: bindLocal and releaseLocal keep it in step with localStack.
        variables = {},
        loops = {},
        upvalues = {},
        upvalueList = {},
        functionInfo = {},
        inlineFrames = {},
    }, Codegen)
end

function Codegen:emitLine(node: any)
    self:setLine(node.line or 1)
end

function Codegen:setLine(line: number)
    self.line = line
    if self.debugLevel >= 1 then
        self.builder:setDebugLine(line)
    end
end

function Codegen:alloc(count: number): number
    local reg = self.regTop
    self.regTop += count
    if self.regTop > MAX_REGISTERS then
        fail(
            self.line,
            string.format(
                "Out of registers when trying to allocate %d registers: exceeded limit %d",
                count,
                MAX_REGISTERS
            )
        )
    end
    if self.regTop > self.maxRegTop then
        self.maxRegTop = self.regTop
    end
    return reg
end

function Codegen:bindLocal(localVariable: any, reg: number)
    self.activeLocals += 1
    if self.activeLocals > MAX_LOCALS then
        fail(
            localVariable.line,
            string.format(
                "Out of local registers when trying to allocate %s: exceeded limit %d",
                localVariable.name,
                MAX_LOCALS
            )
        )
    end
    local record = {
        localVariable = localVariable,
        reg = reg,
        allocated = true,
        captured = false,
        reused = false,
        startpc = self.builder:emitLabel(),
    }
    self.localStack[#self.localStack + 1] = record
    self.locals[localVariable] = record
    self.variables[localVariable] = reg
    self.regUses[reg] = (self.regUses[reg] or 0) + 1
end

-- Returns true when no other live local shares the register, so it can go on the free list.
function Codegen:releaseLocal(record: any): boolean
    record.allocated = false
    self.activeLocals -= 1
    self.variables[record.localVariable] = nil
    local uses = (self.regUses[record.reg] or 1) - 1
    self.regUses[record.reg] = uses
    return uses == 0
end

function Codegen:recordDebugLocal(record: any, endpc: number)
    if self.debugLevel >= 2 then
        self.builder:addDebugLocal(record.localVariable.name, record.reg, record.startpc, endpc)
    end
end

local function insertFreeLocal(list: { any }, record: any)
    local index = #list + 1
    while index > 1 and list[index - 1].reg > record.reg do
        list[index] = list[index - 1]
        index -= 1
    end
    list[index] = record
end

-- Extra initializers may have side effects, and only locals whose every read folds are safe to drop.
local function localsRedundant(statement: any): boolean
    if #statement.values > #statement.vars then
        return false
    end
    for _, localVariable in ipairs(statement.vars) do
        if localVariable.constantValue == nil then
            return false
        end
    end
    return true
end

-- Local registers are released once the last statement that mentions them is behind, and reused closest to the top first.
function Codegen:popStatLocals(block: any, statement: any, start: number)
    if self.optimizationLevel == 0 then
        return
    end
    local endpc = self.builder:emitLabel()
    for index = start + 1, #self.localStack do
        local record = self.localStack[index]
        if record.allocated and not record.reused and not record.captured then
            local localVariable = record.localVariable
            if localVariable.block == block and not localVariable.nonLexicalUse then
                local lastUse = localVariable.lastUseStatement
                if lastUse == nil or statement.statementIndex > lastUse then
                    if self:releaseLocal(record) then
                        insertFreeLocal(self.freeLocalRegs, record)
                        record.reused = true
                    else
                        self:recordDebugLocal(record, endpc)
                    end
                end
            end
        end
    end
end

function Codegen:tryReuseLocalReg(): number?
    local record = table.remove(self.freeLocalRegs)
    if record == nil then
        return nil
    end
    self:recordDebugLocal(record, self.builder:emitLabel())
    return record.reg
end

-- Records the ranges of every local declared after `start` and drops them from the stack.
function Codegen:popLocals(start: number)
    local endpc = self.builder:emitLabel()
    local stack = self.localStack
    for index = start + 1, #stack do
        local record = stack[index]
        if record.reused then
            -- A register that was never taken again still has its free entry waiting here.
            for freeIndex = 1, #self.freeLocalRegs do
                if self.freeLocalRegs[freeIndex] == record then
                    self:recordDebugLocal(record, endpc)
                    table.remove(self.freeLocalRegs, freeIndex)
                    break
                end
            end
            record.allocated = false
            record.reused = false
        elseif record.allocated then
            self:recordDebugLocal(record, endpc)
            self:releaseLocal(record)
        end
    end
    for index = #stack, start + 1, -1 do
        stack[index] = nil
    end
end

-- Closes captured locals declared at or after start; a reused register can sit below the block's opening register.
function Codegen:closeLocals(start: number)
    local first = nil
    for index = start + 1, #self.localStack do
        local record = self.localStack[index]
        if record.allocated and record.captured then
            if first == nil or record.reg < first then
                first = record.reg
            end
        end
    end
    if first == nil then
        return
    end
    -- Captured registers stay tracked: a repeat loop closes the same register before its back jump and again after the loop.
    self.builder:emitABC(OP.CLOSEUPVALS, first, 0, 0)
end

function Codegen:addUpvalue(localVariable: any): number
    local existing = self.upvalues[localVariable]
    if existing ~= nil then
        return existing
    end
    local index = #self.upvalueList
    if index >= MAX_UPVALUES then
        fail(
            localVariable.line,
            string.format(
                "Out of upvalue registers when trying to allocate %s: exceeded limit %d",
                localVariable.name,
                MAX_UPVALUES
            )
        )
    end
    self.upvalueList[index + 1] = localVariable
    self.upvalues[localVariable] = index
    return index
end

function Codegen:compileBlock(body: { any })
    local mark = self.regTop
    local localMark = #self.localStack
    for _, statement in ipairs(body) do
        self:popStatLocals(body, statement, localMark)
        self:compileStat(statement)
    end
    self:closeLocals(localMark)
    self:popLocals(localMark)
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
    local builder = self.builder
    local op = node.op
    local left = node.left
    local right = node.right

    -- Equality against a folded constant uses the dedicated jump, taking the constant from either side.
    local constant = nil
    if op == "eq" or op == "ne" then
        constant = self.constants[right]
        if constant == nil then
            constant = self.constants[left]
            if constant ~= nil then
                left, right = right, left
            end
        end
    end

    local leftReg = self:compileExprAuto(left)
    if constant ~= nil then
        local negated = (op == "eq") == negate
        local jumpOp
        local aux
        if constant.kind == "nil" then
            jumpOp = OP.JUMPXEQKNIL
            aux = 0
        elseif constant.kind == "boolean" then
            jumpOp = OP.JUMPXEQKB
            aux = if constant.value then 1 else 0
        elseif constant.kind == "number" then
            jumpOp = OP.JUMPXEQKN
            aux = builder:addConstantNumber(constant.value)
        else
            jumpOp = OP.JUMPXEQKS
            aux = builder:addConstantString(constant.value)
        end
        local label = builder:emitLabel()
        builder:emitAD(jumpOp, leftReg, 0)
        builder:emitAux(bytecode.encodeJumpEqualAux(aux, negated))
        self.regTop = mark
        return label
    end

    local jumpOp
    local swapped = false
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

    local rightReg = self:compileExprAuto(right)
    local label = builder:emitLabel()
    builder:emitAD(jumpOp, if swapped then rightReg else leftReg, 0)
    builder:emitAux(if swapped then leftReg else rightReg)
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

-- Upstream shares a closure only when every upvalue is immutable and either top-level or itself a shareable closure.
function Codegen:shouldShareClosure(node: any, seen: { any: boolean }?): boolean
    local info = self.functionInfo[node]
    if info == nil then
        return false
    end
    seen = seen or {}
    if seen[node] then
        return false
    end
    seen[node] = true
    local shareable = true
    for _, localVariable in ipairs(info.upvalues) do
        if localVariable.written then
            shareable = false
            break
        end
        if localVariable.functionDepth ~= 0 or localVariable.loopDepth ~= 0 then
            local init = localVariable.init
            if init == nil or init.kind ~= "Function" or (init ~= node and not self:shouldShareClosure(init, seen)) then
                shareable = false
                break
            end
        end
    end
    -- Only the current chain is guarded, so two sibling upvalues may pass through the same closure.
    seen[node] = nil
    return shareable
end

function Codegen:compileExprFunction(node: any, target: number)
    local info = self.functionInfo[node]
    if info == nil then
        fail(self.line, "function was not collected")
    end
    local mark = self.regTop
    local captures = {}
    for _, localVariable in ipairs(info.upvalues) do
        local reg = self.variables[localVariable]
        if reg ~= nil and localVariable.written then
            local record = self.locals[localVariable]
            if record ~= nil and record.allocated then
                record.captured = true
            end
            captures[#captures + 1] = { kind = CAPTURE.REF, data = reg }
        elseif reg ~= nil then
            captures[#captures + 1] = { kind = CAPTURE.VAL, data = reg }
        elseif localVariable.constantValue ~= nil then
            local temp = self:alloc(1)
            self:compileConstant(localVariable.constantValue, temp)
            captures[#captures + 1] = { kind = CAPTURE.VAL, data = temp }
        else
            captures[#captures + 1] = { kind = CAPTURE.UPVAL, data = self:addUpvalue(localVariable) }
        end
    end
    local child = self.builder:addChildFunction(info.protoId)
    local shared: number? = nil
    if self.optimizationLevel >= 1 and not self.setfenvUsed and self:shouldShareClosure(node) then
        local constant = self.builder:addConstantClosure(info.protoId)
        if constant < 32768 then
            shared = constant
        end
    end
    if shared ~= nil then
        self.builder:emitAD(OP.DUPCLOSURE, target, shared)
    else
        self.builder:emitAD(OP.NEWCLOSURE, target, child)
    end
    for _, capture in ipairs(captures) do
        self.builder:emitABC(OP.CAPTURE, capture.kind, capture.data, 0)
    end
    self.regTop = mark
end

function Codegen:compileInterpString(node: any, target: number)
    local parts = {}
    for index, text in ipairs(node.strings) do
        parts[index] = (text:gsub("%%", "%%%%"))
        if index <= #node.expressions then
            parts[index] ..= "%*"
        end
    end
    local formatString = table.concat(parts)
    local count = #node.expressions
    local mark = self.regTop
    local base = self:alloc(2 + count)
    self.regTop = base + 2
    self:emitLine(node)
    self.builder:emitAD(OP.LOADK, base, self.builder:addConstantString(formatString))
    self.builder:emitABC(OP.NAMECALL, base, base, 0)
    self.builder:emitAux(self.builder:addConstantString("format"))
    for index, expression in ipairs(node.expressions) do
        local slot = base + 1 + index
        self.regTop = slot + 1
        self:compileExpr(expression, slot)
    end
    self.regTop = base + 1 + count
    self:emitLine(node)
    self.builder:emitABC(OP.CALL, base, count + 2, 2)
    if target ~= base then
        self.builder:emitABC(OP.MOVE, target, base, 0)
    end
    self.regTop = mark
end

function Codegen:globalState(name: string): string
    return self.globals[name] or "default"
end

function Codegen:canImportGlobal(node: any): boolean
    -- The proxy is the only writable _G, so importing the root's _G would bypass the sandbox.
    return self.optimizationLevel >= 1 and node.name ~= "_G" and self:globalState(node.name) ~= "written"
end

function Codegen:importConstant(ids: { number }): (number?, number?)
    local count = #ids
    local iid = count * 2 ^ 30
    for index, id in ipairs(ids) do
        if id >= 1024 then
            return nil
        end
        iid += id * 2 ^ (20 - 10 * (index - 1))
    end
    local constant = self.builder:addImport(iid)
    if constant >= 32768 then
        return nil
    end
    return constant, iid
end

function Codegen:emitImport(target: number, names: { string }): boolean
    local ids = table.create(#names)
    for index, name in ipairs(names) do
        ids[index] = self.builder:addConstantString(name)
    end
    local constant, iid = self:importConstant(ids)
    if constant == nil then
        return false
    end
    self.builder:emitAD(OP.GETIMPORT, target, constant)
    self.builder:emitAux(iid)
    return true
end

function Codegen:tryImportGlobal(node: any, target: number): boolean
    if not self:canImportGlobal(node) then
        return false
    end
    return self:emitImport(target, { node.name })
end

function Codegen:tryImportChain(node: any, target: number): boolean
    if self.optimizationLevel < 1 then
        return false
    end
    local base = node.base
    local names
    if base.kind == "Global" then
        if self:globalState(base.name) ~= "default" then
            return false
        end
        names = { base.name, node.name }
    elseif base.kind == "IndexName" and base.base.kind == "Global" then
        if self:globalState(base.base.name) ~= "default" then
            return false
        end
        names = { base.base.name, base.name, node.name }
    else
        return false
    end
    return self:emitImport(target, names)
end

function Codegen:resolveGlobalName(expr: any): (string?, string?)
    if self.optimizationLevel < 1 then
        return nil, nil
    end
    local owner: string? = nil
    local method: string
    if expr.kind == "Local" then
        local localVariable = expr.localVar
        local init = if localVariable.written then nil else localVariable.init
        if init == nil then
            return nil, nil
        end
        return self:resolveGlobalName(init)
    elseif expr.kind == "Global" then
        if self:globalState(expr.name) ~= "default" then
            return nil, nil
        end
        method = expr.name
    elseif expr.kind == "IndexName" then
        local base = expr.base
        if base.kind == "Global" then
            owner = base.name
        elseif base.kind == "Local" then
            local localVariable = base.localVar
            local init = if localVariable.written then nil else localVariable.init
            if init == nil then
                return nil, nil
            end
            if init.kind == "Global" then
                owner = init.name
            elseif init.kind == "Binary" and init.op == "or" and init.left.kind == "Global" then
                owner = init.left.name
            else
                return nil, nil
            end
        else
            return nil, nil
        end
        if owner == nil or self:globalState(owner) ~= "default" then
            return nil, nil
        end
        method = expr.name
    else
        return nil, nil
    end
    return owner, method
end

function Codegen:builtinId(expr: any): number?
    local owner, method = self:resolveGlobalName(expr)
    if method == nil then
        return nil
    end
    return registry.fastcallId(owner, method)
end

-- The loop fast forms only trust a bare global (or a local aliasing one), never a library member.
function Codegen:isDefaultGlobal(expr: any, name: string): boolean
    local owner, method = self:resolveGlobalName(expr)
    return owner == nil and method == name
end

local function unwrapGroup(expression: any): any
    while expression.kind == "Group" do
        expression = expression.expr
    end
    return expression
end

function Codegen:isBuiltinCall(node: any): boolean
    return node.kind == "Call" and not node.selfCall and self:builtinId(node.callee) ~= nil
end

function Codegen:isRegCaptured(reg: number): boolean
    for _, record in ipairs(self.localStack) do
        if record.allocated and record.reg == reg then
            if record.captured or record.localVariable.captured then
                return true
            end
        end
    end
    return false
end

function Codegen:isExprMultRet(node: any): boolean
    if node.kind ~= "Call" then
        return node.kind == "Vararg"
    end
    if self.constants[node] ~= nil then
        return false
    end
    if self.optimizationLevel >= 2 and self:isBuiltinCall(node) then
        local owner, method = self:resolveGlobalName(node.callee)
        return registry.resultCount(owner, method) ~= 1
    end
    local func = self:resolveFunctionExpr(node.callee)
    local info = if func ~= nil then self.functionInfo[func] else nil
    if info ~= nil and info.returnsOne then
        return false
    end
    return true
end

function Codegen:analyzeReturns(func: any): any
    local result = { returnsOne = true, returnKind = "None", returnLocal = nil }
    local function visitStatements(statements: { any })
        for _, statement in ipairs(statements) do
            local kind = statement.kind
            if kind == "Return" then
                local values = statement.values or {}
                if #values == 1 and not self:isExprMultRet(values[1]) then
                    local value = unwrapGroup(values[1])
                    if value.kind == "Local" then
                        local localVariable = value.localVar
                        local ownDepth = (func.functionDepth or 0) + 1
                        local returnKind = if localVariable.functionDepth == ownDepth then "Local" else "Expression"
                        local returnLocal = localVariable
                        if returnKind == "Local" then
                            for _, parameter in ipairs(func.params) do
                                if parameter == localVariable then
                                    returnKind = "Parameter"
                                    break
                                end
                            end
                        else
                            returnLocal = nil
                        end
                        if result.returnKind == "None" then
                            result.returnKind = returnKind
                            result.returnLocal = returnLocal
                        elseif result.returnKind ~= returnKind or result.returnLocal ~= returnLocal then
                            result.returnKind = "Unknown"
                            result.returnLocal = nil
                        end
                    else
                        if result.returnKind == "None" then
                            result.returnKind = "Expression"
                        elseif result.returnKind ~= "Expression" then
                            result.returnKind = "Unknown"
                            result.returnLocal = nil
                        end
                    end
                else
                    result.returnsOne = false
                    result.returnKind = "Unknown"
                    result.returnLocal = nil
                end
            elseif kind == "Do" or kind == "While" or kind == "Repeat" or kind == "For" or kind == "ForIn" then
                visitStatements(statement.body)
            elseif kind == "If" then
                visitStatements(statement.thenBody)
                if statement.elseBody ~= nil then
                    visitStatements({ statement.elseBody })
                end
            end
        end
    end
    visitStatements(func.body)
    result.returnLocalCaptured = result.returnLocal ~= nil and result.returnLocal.captured == true
    return result
end

function Codegen:resolveFunctionExpr(expression: any): any?
    expression = unwrapGroup(expression)
    local kind = expression.kind
    if kind == "Function" then
        return expression
    elseif kind == "Local" then
        local localVariable = expression.localVar
        if localVariable.written or localVariable.init == nil then
            return nil
        end
        return self:resolveFunctionExpr(localVariable.init)
    elseif kind == "IndexName" then
        local base = unwrapGroup(expression.base)
        if base.kind ~= "Local" or self.constantState == nil then
            return nil
        end
        local localVariable = base.localVar
        if localVariable.written or localVariable.init == nil or not self.constantState.tableKinds[localVariable] then
            return nil
        end
        local tableNode = unwrapGroup(localVariable.init)
        if tableNode.kind ~= "Table" then
            return nil
        end
        local match = nil
        for _, item in ipairs(tableNode.items) do
            if item.itemKind == "record" or item.itemKind == "general" then
                local key = if item.key ~= nil then self.constants[item.key] else nil
                if key == nil then
                    match = nil
                elseif key.kind == "string" and key.value ~= "" and key.value == expression.name then
                    match = item.value
                end
            end
        end
        if match ~= nil then
            return self:resolveFunctionExpr(match)
        end
        return nil
    end
    return nil
end

function Codegen:constantNumber(expression: any): number?
    local constant = self.constants[expression]
    if constant ~= nil and constant.kind == "number" then
        return constant.value
    end
    return nil
end

function Codegen:literalConstant(expr: any): number?
    if expr.kind == "Number" then
        return self.builder:addConstantNumber(expr.value)
    end
    if expr.kind == "String" then
        return self.builder:addConstantString(expr.value)
    end
    return nil
end

local BIT32_EXTRACTK = 59

local function truncate(value: number): number
    return if value >= 0 then math.floor(value) else math.ceil(value)
end

local function literalNumber(expr: any): number?
    if expr.kind == "Number" then
        return expr.value
    end
    return nil
end

local function skipArgument(fast: any, index: number): boolean
    if fast == nil then
        return false
    end
    if fast.mode == "2K" then
        return index == 2
    end
    if fast.mode == "extractk" then
        return index == 2 or index == 3
    end
    return false
end

-- Upstream uses the generic mode when no specialized mode fits, including zero and many arguments.
function Codegen:planFastcall(node: any, count: number, multret: boolean): any?
    local id = self:builtinId(node.callee)
    if id == nil then
        return nil
    end
    local argumentCount = #node.args
    if id == registry.fastcallId(nil, "select") then
        if argumentCount == 2 and node.args[2].kind == "Vararg" and not multret and count == 1 then
            return { id = id, mode = "select" }
        end
        return nil
    end
    if id == registry.fastcallId("bit32", "extract") and argumentCount == 3 then
        local field = literalNumber(node.args[2])
        local width = literalNumber(node.args[3])
        if field ~= nil and width ~= nil then
            local fieldIndex = truncate(field)
            local widthIndex = truncate(width)
            if fieldIndex >= 0 and widthIndex > 0 and fieldIndex + widthIndex <= 32 then
                return {
                    id = BIT32_EXTRACTK,
                    mode = "extractk",
                    constant = self.builder:addConstantNumber(fieldIndex + (widthIndex - 1) * 32),
                    field = self.builder:addConstantNumber(node.args[2].value),
                    width = self.builder:addConstantNumber(node.args[3].value),
                }
            end
        end
    end
    local last = node.args[argumentCount]
    local simple = last == nil or (last.kind ~= "Call" and last.kind ~= "Vararg")
    local maximum = 2
    if argumentCount == 3 then
        for _, argument in ipairs(node.args) do
            if argument.kind == "Local" and self.variables[argument.localVar] ~= nil then
                maximum = 3
                break
            end
        end
    end
    if argumentCount >= 1 and argumentCount <= maximum and simple then
        if argumentCount == 2 then
            local constant = self:literalConstant(node.args[2])
            if constant ~= nil then
                return { id = id, mode = "2K", constant = constant }
            end
        end
        return { id = id, mode = argumentCount }
    end
    return { id = id, mode = "generic" }
end

function Codegen:planFastPcall(node: any): any?
    if #node.args < 1 or node.callee.kind ~= "Global" or not self:canImportGlobal(node.callee) then
        return nil
    end
    local name = node.callee.name
    if name == "pcall" then
        return { mode = "pcall", id = 0, explicit = #node.args }
    end
    if name == "xpcall" and #node.args >= 2 then
        return { mode = "pcall", id = 1, explicit = #node.args }
    end
    return nil
end

function Codegen:emitFastcall(fast: any, direct: { number }, argBase: number)
    local builder = self.builder
    local function slot(index: number): number
        return direct[index] or argBase + index - 1
    end
    if fast.mode == 1 or fast.mode == "select" then
        builder:emitABC(OP.FASTCALL1, fast.id, slot(1), 0)
    elseif fast.mode == 2 then
        builder:emitABC(OP.FASTCALL2, fast.id, slot(1), 0)
        builder:emitAux(slot(2))
    elseif fast.mode == "2K" or fast.mode == "extractk" then
        builder:emitABC(OP.FASTCALL2K, fast.id, slot(1), 0)
        builder:emitAux(fast.constant)
    elseif fast.mode == 3 then
        builder:emitABC(OP.FASTCALL3, fast.id, slot(1), 0)
        builder:emitAux(slot(2) + slot(3) * 256)
    elseif fast.mode == "pcall" then
        builder:emitABC(OP.FASTPCALL, fast.id, fast.explicit, 0)
    else
        builder:emitABC(OP.FASTCALL, fast.id, 0, 0)
    end
end

function Codegen:costModelInlinedCall(node: any, func: any): { number }
    local overrides = {}
    local args = node.args
    for index, param in ipairs(func.params) do
        local argument = args[index]
        if index + 1 == #args and #func.params > #args and argument ~= nil and self:isExprMultRet(argument) then
            break
        end
        if not param.written then
            if argument == nil then
                overrides[param] = { kind = "nil" }
            else
                local constant = self.constants[argument]
                if constant ~= nil and constant.kind ~= "table" then
                    overrides[param] = constant
                end
            end
        end
    end
    local region = constants.region(self.constantState, overrides)
    constants.analyzeBody(region, func.body)
    local model = costmodel.modelCost(func.body, func.params, region.values, function(call: any): boolean
        return self:isBuiltinCall(call)
    end)
    constants.closeRegion(region)
    return model
end

function Codegen:tryCompileInlinedCall(node: any, func: any, info: any, target: number, targetCount: number): boolean
    if self.regTop > 128 or info.stackSize > 32 then
        return false
    end
    if #self.inlineFrames >= 5 then
        return false
    end
    for _, frame in ipairs(self.inlineFrames) do
        if frame.func == func then
            return false
        end
    end

    local params = func.params
    local args = node.args
    local varc = {}
    local hasConstant = false
    for index = 1, math.min(#params, #args, 8) do
        local constant = self.constants[args[index]]
        if constant ~= nil and constant.kind ~= "table" then
            varc[index] = true
            hasConstant = true
        end
    end
    local last = args[#args]
    if #args ~= 0 and not self:isExprMultRet(last) then
        for index = #args + 1, math.min(#params, 8) do
            varc[index] = true
            hasConstant = true
        end
    end

    local model = info.costModel
    if hasConstant then
        model = self:costModelInlinedCall(node, func)
    end
    local inlinedCost = costmodel.computeCost(model, varc, math.min(#params, 8))
    local baselineCost = costmodel.computeCost(info.costModel, nil, 0) + 3
    local profit = if inlinedCost == 0 then 300 else math.min(300, math.floor(100 * baselineCost / inlinedCost))
    local threshold = math.floor(25 * profit / 100)
    local isIife = unwrapGroup(node.callee).kind == "Function"
    if inlinedCost > threshold and not isIife then
        return false
    end
    self:compileInlinedCall(node, func, target, targetCount)
    return true
end

function Codegen:compileInlinedCall(node: any, func: any, target: number, targetCount: number)
    local originalTarget = target
    local freshTarget = false
    for index = 0, targetCount - 1 do
        if self:isRegCaptured(target + index) then
            freshTarget = true
            break
        end
    end
    if freshTarget then
        target = self:alloc(targetCount)
    end

    local mark = self.regTop
    local oldLocals = #self.localStack
    local params = func.params
    local args = node.args
    local argInfos = {}
    local overrides = {}
    local index = 1
    while index <= #params do
        local param = params[index]
        local argument = args[index]
        if argument ~= nil and index == #args and #params > #args and self:isExprMultRet(argument) then
            local tail = #params - #args + 1
            local reg = self:alloc(tail)
            self:compileExprN(argument, reg, tail)
            self.regTop = reg + tail
            for offset = 0, tail - 1 do
                argInfos[#argInfos + 1] = { localVariable = params[index + offset], reg = reg + offset }
            end
            index = #params
        elseif argument == nil then
            if param.written then
                local reg = self:alloc(1)
                self.builder:emitABC(OP.LOADNIL, reg, 0, 0)
                argInfos[#argInfos + 1] = { localVariable = param, reg = reg }
            else
                overrides[param] = { kind = "nil" }
            end
        elseif param.written then
            local reg = self:alloc(1)
            self:compileExpr(argument, reg)
            argInfos[#argInfos + 1] = { localVariable = param, reg = reg }
        else
            local constant = self.constants[argument]
            if constant ~= nil and constant.kind ~= "table" then
                overrides[param] = constant
            else
                local reused = nil
                if argument.kind == "Local" and not argument.localVar.written then
                    reused = self.variables[argument.localVar]
                end
                if reused ~= nil then
                    argInfos[#argInfos + 1] = { localVariable = param, reg = reused }
                else
                    local reg = self:alloc(1)
                    self:compileExpr(argument, reg)
                    argInfos[#argInfos + 1] = { localVariable = param, reg = reg }
                end
            end
        end
        index += 1
    end
    for extra = #params + 1, #args do
        self:compileSideEffect(args[extra])
    end

    local savedConstants = self.constants
    local region = constants.region(self.constantState, overrides)
    constants.analyzeBody(region, func.body)
    self.constants = region.values
    for _, argInfo in ipairs(argInfos) do
        self:bindLocal(argInfo.localVariable, argInfo.reg)
    end

    local frame = {
        func = func,
        localOffset = oldLocals,
        target = target,
        targetCount = targetCount,
        returnJumps = {},
    }
    self.inlineFrames[#self.inlineFrames + 1] = frame

    local terminatesEarly = false
    for _, statement in ipairs(func.body) do
        self:popStatLocals(func.body, statement, oldLocals)
        self:compileStat(statement)
        if costmodel.alwaysTerminates(region.values, statement) then
            terminatesEarly = true
            break
        end
    end

    if not terminatesEarly then
        for offset = 0, targetCount - 1 do
            self.builder:emitABC(OP.LOADNIL, target + offset, 0, 0)
        end
        self:closeLocals(oldLocals)
    end

    self:popLocals(oldLocals)
    local returnLabel = self.builder:emitLabel()
    for _, jump in ipairs(frame.returnJumps) do
        self.builder:patchJump(jump, returnLabel)
    end
    self.inlineFrames[#self.inlineFrames] = nil

    self.constants = savedConstants
    constants.closeRegion(region)
    self.regTop = mark
    if freshTarget then
        for offset = 0, targetCount - 1 do
            self.builder:emitABC(OP.MOVE, originalTarget + offset, target + offset, 0)
        end
    end
end

function Codegen:compileCall(node: any, target: number, count: number, multret: boolean)
    if self.constants[node] ~= nil then
        return
    end
    local mark = self.regTop
    local methodCall = node.selfCall == true
    if self.optimizationLevel >= 2 and not multret and not methodCall then
        local func = self:resolveFunctionExpr(node.callee)
        local info = if func ~= nil then self.functionInfo[func] else nil
        if info ~= nil and info.canInline and self:tryCompileInlinedCall(node, func, info, target, count) then
            return
        end
    end
    local fast = nil
    if not methodCall then
        fast = self:planFastcall(node, count, multret) or self:planFastPcall(node)
    end
    local args = 1 + #node.args + (if methodCall then 1 else 0)
    local total = math.max(args, count)
    local base
    if multret then
        base = target
        self.regTop = base
        self:alloc(total)
    else
        base = self:alloc(total)
    end
    local argBase

    if methodCall then
        self.regTop = base + 2
        self:compileExpr(node.callee.base, base + 1)
        self:setLine(node.callee.indexLine)
        self.builder:emitABC(OP.NAMECALL, base, base + 1, 0)
        self.builder:emitAux(self.builder:addConstantString(node.callee.name))
        argBase = base + 2
    else
        self.regTop = base + 1
        self:compileExpr(node.callee, base)
        argBase = base + 1
    end

    local direct = {}
    if fast ~= nil and fast.mode ~= "generic" and fast.mode ~= "pcall" then
        for index, argument in ipairs(node.args) do
            if not skipArgument(fast, index) and argument.kind == "Local" then
                local reg = self.variables[argument.localVar]
                if reg ~= nil then
                    direct[index] = reg
                end
            end
        end
    end

    local multCall = false
    for index, argument in ipairs(node.args) do
        local slot = argBase + index - 1
        if direct[index] == nil and not skipArgument(fast, index) then
            if index == #node.args then
                if self.regTop <= slot then
                    self.regTop = slot + 1
                end
                multCall = self:compileExprN(argument, slot, 0)
            else
                self.regTop = slot + 1
                self:compileExpr(argument, slot)
            end
        end
    end
    self.regTop = argBase + #node.args

    if methodCall then
        self:setLine(node.callee.indexLine)
    else
        self:emitLine(node)
    end

    if fast ~= nil then
        if fast.mode == "pcall" then
            fast.explicit = #node.args - (if multCall then 1 else 0)
        end
        local fastLabel = self.builder:emitLabel()
        self:emitFastcall(fast, direct, argBase)
        if fast.mode == "2K" then
            self.builder:emitAD(OP.LOADK, argBase + 1, fast.constant)
        elseif fast.mode == "extractk" then
            self.builder:emitAD(OP.LOADK, argBase + 1, fast.field)
            self.builder:emitAD(OP.LOADK, argBase + 2, fast.width)
        end
        for index in ipairs(node.args) do
            local reg = direct[index]
            if reg ~= nil then
                local slot = argBase + index - 1
                if reg ~= slot then
                    self.builder:emitABC(OP.MOVE, slot, reg, 0)
                end
            end
        end
        self.builder:patchSkipC(fastLabel, self.builder:emitLabel())
    end

    local params = if multCall then 0 else argBase - base + #node.args
    self.builder:emitABC(OP.CALL, base, params, multret and 0 or count + 1)
    if not multret then
        for index = 1, count do
            self.builder:emitABC(OP.MOVE, target + index - 1, base + index - 1, 0)
        end
    end
    self.regTop = mark
end

function Codegen:constantTruth(node: any): boolean?
    local constant = self.constants[node]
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

function Codegen:constantIndex(expression: any): number
    local constant = self.constants[expression]
    if constant == nil then
        return -1
    end
    local builder = self.builder
    if constant.kind == "nil" then
        return builder:addConstantNil()
    elseif constant.kind == "boolean" then
        return builder:addConstantBoolean(constant.value)
    elseif constant.kind == "number" then
        return builder:addConstantNumber(constant.value)
    end
    return builder:addConstantString(constant.value)
end

function Codegen:compileTable(node: any, target: number)
    local builder = self.builder
    local items = node.items

    -- An empty literal carries the predicted shape of the assignments that fill it later.
    if #items == 0 then
        local shape = self.tableShapes[node] or { hashSize = 0, arraySize = 0 }
        builder:emitABC(OP.NEWTABLE, target, encodeHashSize(shape.hashSize), 0)
        builder:emitAux(shape.arraySize)
        return
    end

    local arrayCount = 0
    local hashCount = 0
    local recordCount = 0
    for _, item in ipairs(items) do
        if item.itemKind == "list" then
            arrayCount += 1
        else
            hashCount += 1
            if item.itemKind == "record" then
                recordCount += 1
            end
        end
    end

    -- Explicitly sequential numeric keys [1], [2], ... allocate as an array, matching insertion order.
    local indexCount = 0
    if arrayCount == 0 and hashCount > 0 then
        for _, item in ipairs(items) do
            local key = self.constants[item.key]
            if key ~= nil and key.kind == "number" and key.value == indexCount + 1 then
                indexCount += 1
            end
        end
        if hashCount == recordCount + indexCount then
            hashCount = recordCount
        else
            indexCount = 0
        end
    end

    -- All-record literals become a template constant that DUPTABLE clones.
    local templatePositions = nil
    local templateValues = nil
    if arrayCount == 0 and indexCount == 0 and hashCount == recordCount and recordCount >= 1 and recordCount <= 32 then
        local positions = {}
        local keys = {}
        local values = {}
        for _, item in ipairs(items) do
            local keyId = builder:addConstantString(item.key.value)
            local position = positions[keyId]
            -- A key first assigned a non-constant keeps its blank: every assignment is emitted for it.
            if position == nil or values[position] ~= -1 then
                local valueId = self:constantIndex(item.value)
                if position == nil then
                    positions[keyId] = #keys + 1
                    keys[#keys + 1] = keyId
                    values[#values + 1] = valueId
                else
                    values[position] = valueId
                end
            end
        end
        local hasConstants = false
        for _, value in ipairs(values) do
            if value >= 0 then
                hasConstants = true
                break
            end
        end
        local id = builder:addConstantTable({ keys = keys, constants = values, hasConstants = hasConstants })
        if id < 32768 then
            builder:emitAD(OP.DUPTABLE, target, id)
            templatePositions = positions
            templateValues = values
        else
            builder:emitABC(OP.NEWTABLE, target, encodeHashSize(recordCount), 0)
            builder:emitAux(0)
        end
    else
        local last = items[#items]
        local trailingVarargs = last.itemKind == "list" and last.value.kind == "Vararg"
        builder:emitABC(OP.NEWTABLE, target, encodeHashSize(hashCount), 0)
        builder:emitAux(arrayCount - (if trailingVarargs then 1 else 0) + indexCount)
    end

    local mark = self.regTop
    local chunkSize = math.min(16, arrayCount)
    local chunk = 0
    if chunkSize > 0 then
        chunk = self:alloc(chunkSize)
    end
    local current = 0
    local arrayIndex = 1

    local function flush(multret: boolean)
        if current == 0 then
            return
        end
        builder:emitABC(OP.SETLIST, target, chunk, if multret then 0 else current + 1)
        builder:emitAux(arrayIndex)
        if not multret then
            arrayIndex += current
        end
        current = 0
    end

    for index, item in ipairs(items) do
        if item.itemKind == "list" then
            local slot = chunk + current
            local isLast = index == #items
            if isLast then
                local valueMark = self.regTop
                self.regTop = slot + 1
                local expanded = self:compileExprN(item.value, slot, 0)
                self.regTop = valueMark
                current += 1
                flush(expanded)
            else
                self.regTop = slot + 1
                self:compileExpr(item.value, slot)
                current += 1
                if current == chunkSize then
                    flush(false)
                end
            end
        else
            flush(false)
            local valueMark = self.regTop
            if item.itemKind == "record" then
                local keyId = builder:addConstantString(item.key.value)
                local position = if templatePositions ~= nil then templatePositions[keyId] else nil
                -- The template already holds a constant value for this key, so it needs no assignment.
                if position == nil or templateValues[position] < 0 then
                    local value = self:compileExprAuto(item.value)
                    self:setLine(item.line)
                    builder:emitABC(OP.SETTABLEKS, value, target, 0)
                    builder:emitAux(keyId)
                end
            else
                local key = self:compileExprAuto(item.key)
                local value = self:compileExprAuto(item.value)
                self:setLine(item.line)
                local number = item.key.kind == "Number" and item.key.value or nil
                if number ~= nil and number >= 1 and number <= 256 and math.floor(number) == number then
                    builder:emitABC(OP.SETTABLEN, value, target, number - 1)
                else
                    builder:emitABC(OP.SETTABLE, value, target, key)
                end
            end
            self.regTop = valueMark
        end
    end

    self.regTop = mark
end
function Codegen:compileConstant(constant: any, target: number)
    local builder = self.builder
    local kind = constant.kind
    if kind == "nil" then
        builder:emitABC(OP.LOADNIL, target, 0, 0)
    elseif kind == "boolean" then
        builder:emitABC(OP.LOADB, target, if constant.value then 1 else 0, 0)
    elseif kind == "number" then
        local value = constant.value
        -- Negative zero needs the constant table so its sign survives the round trip.
        if
            value >= -32768
            and value <= 32767
            and math.floor(value) == value
            and not (value == 0 and 1 / value == -math.huge)
        then
            builder:emitAD(OP.LOADN, target, value)
        else
            builder:emitAD(OP.LOADK, target, builder:addConstantNumber(value))
        end
    elseif kind == "string" then
        builder:emitAD(OP.LOADK, target, builder:addConstantString(constant.value))
    else
        fail(self.line, "table constants have no direct value")
    end
end

function Codegen:compileExpr(node: any, target: number)
    self:emitLine(node)
    local kind = node.kind
    local builder = self.builder

    local constant = self.constants[node]
    if constant ~= nil then
        self:compileConstant(constant, target)
        return
    end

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
    elseif kind == "Vararg" then
        builder:emitABC(OP.GETVARARGS, target, 2, 0)
    elseif kind == "Local" then
        local reg = self.variables[node.localVar]
        if reg ~= nil then
            if reg ~= target then
                builder:emitABC(OP.MOVE, target, reg, 0)
            end
        else
            local index = self:addUpvalue(node.localVar)
            builder:emitABC(OP.GETUPVAL, target, index, 0)
        end
    elseif kind == "Global" then
        if not self:tryImportGlobal(node, target) then
            builder:emitABC(OP.GETGLOBAL, target, 0, 0)
            builder:emitAux(builder:addConstantString(node.name))
        end
    elseif kind == "IndexName" then
        if not self:tryImportChain(node, target) then
            local mark = self.regTop
            local base = self:compileExprAuto(node.base)
            self:setLine(node.indexLine)
            builder:emitABC(OP.GETTABLEKS, target, base, 0)
            builder:emitAux(builder:addConstantString(node.name))
            self.regTop = mark
        end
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
    elseif kind == "Function" then
        self:compileExprFunction(node, target)
    elseif kind == "Table" then
        self:compileTable(node, target)
    elseif kind == "InterpString" then
        self:compileInterpString(node, target)
    elseif kind == "Call" then
        self:compileCall(node, target, 1, false)
    else
        fail(self.line, "unsupported expression " .. tostring(kind))
    end
end

function Codegen:compileExprN(node: any, target: number, count: number): boolean
    local mark = self.regTop
    local multret = false
    local constant = self.constants[node]
    if constant ~= nil then
        self:compileConstant(constant, target)
        for index = 2, count do
            self.builder:emitABC(OP.LOADNIL, target + index - 1, 0, 0)
        end
        self.regTop = mark
        return false
    end
    if count == 0 then
        if node.kind == "Call" then
            if self.optimizationLevel >= 2 and not self:isExprMultRet(node) then
                self:compileCall(node, target, 1, false)
                self.regTop = mark
                return false
            end
            self.regTop = target
            self:compileCall(node, target, 0, true)
            multret = true
        elseif node.kind == "Vararg" then
            self.builder:emitABC(OP.GETVARARGS, target, 0, 0)
            multret = true
        else
            self:compileExpr(node, target)
        end
    elseif node.kind == "Call" then
        self:compileCall(node, target, count, false)
    elseif node.kind == "Vararg" then
        self.builder:emitABC(OP.GETVARARGS, target, count + 1, 0)
    else
        self:compileExpr(node, target)
        for index = 2, count do
            self.builder:emitABC(OP.LOADNIL, target + index - 1, 0, 0)
        end
    end
    self.regTop = mark
    return multret
end

function Codegen:compileExprList(base: number, count: number, values: { any })
    local outer = self.regTop
    local length = #values
    if length == count then
        for index = 1, length do
            self:compileExpr(values[index], base + index - 1)
        end
    elseif length > count then
        for index = 1, count do
            self:compileExpr(values[index], base + index - 1)
        end
        for index = count + 1, length do
            self:compileSideEffect(values[index])
        end
    elseif length > 0 then
        for index = 1, length - 1 do
            self:compileExpr(values[index], base + index - 1)
        end
        self:compileExprN(values[length], base + length - 1, count - (length - 1))
    else
        for index = 1, count do
            self.builder:emitABC(OP.LOADNIL, base + index - 1, 0, 0)
        end
    end
    self.regTop = outer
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
        local reg = self.variables[node.localVar]
        if reg ~= nil then
            return { kind = "local", reg = reg, line = node.line }
        end
        local index = self:addUpvalue(node.localVar)
        return { kind = "upvalue", index = index, line = node.line }
    elseif node.kind == "Global" then
        return { kind = "global", name = node.name, line = node.line }
    elseif node.kind == "IndexName" then
        -- Copying the base keeps the target table stable across the assignment list.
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
    fail(self.line, "unsupported assignment target " .. tostring(node.kind))
end

function Codegen:readValue(lvalue: any, target: number)
    local builder = self.builder
    self:setLine(lvalue.line)
    if lvalue.kind == "local" then
        if target ~= lvalue.reg then
            builder:emitABC(OP.MOVE, target, lvalue.reg, 0)
        end
    elseif lvalue.kind == "upvalue" then
        builder:emitABC(OP.GETUPVAL, target, lvalue.index, 0)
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
    elseif lvalue.kind == "upvalue" then
        builder:emitABC(OP.SETUPVAL, source, lvalue.index, 0)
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

function Codegen:tryCompileUnrolledFor(node: any): boolean
    if self.optimizationLevel < 2 then
        return false
    end
    local from = self:constantNumber(node.from)
    local to = self:constantNumber(node.to)
    local step = if node.step ~= nil then self:constantNumber(node.step) else 1
    if from == nil or to == nil or step == nil then
        return false
    end
    local tripCount = costmodel.getTripCount(from, to, step)
    if tripCount < 0 then
        return false
    end
    if tripCount == 0 then
        return true
    end
    if tripCount > 25 or node.var.written then
        return false
    end
    local model = costmodel.modelCost(node.body, { node.var }, self.constants, function(call: any): boolean
        return self:isBuiltinCall(call)
    end)
    local unrolledCost = costmodel.computeCost(model, { true }, 1) * tripCount
    local baselineCost = (costmodel.computeCost(model, nil, 0) + 1) * tripCount
    local profit = if unrolledCost == 0 then 300 else math.min(300, math.floor(100 * baselineCost / unrolledCost))
    local threshold = math.floor(25 * profit / 100)
    if unrolledCost > threshold then
        return false
    end
    self:compileUnrolledFor(node, tripCount, from, step)
    return true
end

function Codegen:compileUnrolledFor(node: any, tripCount: number, from: number, step: number)
    local oldLocals = #self.localStack
    local loop = {
        localOffset = oldLocals,
        localOffsetContinue = oldLocals,
        breakJumps = {},
        continueJumps = {},
    }
    self.loops[#self.loops + 1] = loop
    local savedConstants = self.constants
    for iteration = 0, tripCount - 1 do
        local value = if iteration == 0 then from else from + iteration * step
        local region = constants.region(self.constantState, { [node.var] = { kind = "number", value = value } })
        constants.analyzeBody(region, node.body)
        self.constants = region.values
        self:compileBlock(node.body)
        local continueLabel = self.builder:emitLabel()
        for _, jump in ipairs(loop.continueJumps) do
            self.builder:patchJump(jump, continueLabel)
        end
        loop.continueJumps = {}
        self.constants = savedConstants
        constants.closeRegion(region)
    end
    local endLabel = self.builder:emitLabel()
    for _, jump in ipairs(loop.breakJumps) do
        self.builder:patchJump(jump, endLabel)
    end
    self.loops[#self.loops] = nil
end

function Codegen:compileStat(node: any)
    self:emitLine(node)
    local kind = node.kind
    local builder = self.builder

    if kind == "Local" then
        -- A local whose every read folds to a constant needs no register and no debug range.
        if self.optimizationLevel >= 1 and localsRedundant(node) then
            return
        end
        local count = #node.vars
        if self.optimizationLevel >= 1 and count == 1 and #node.values == 1 then
            local value = node.values[1]
            local localVariable = node.vars[1]
            if value.kind == "Local" then
                local source = value.localVar
                local sourceReg = self.variables[source]
                if sourceReg ~= nil and not localVariable.written and not source.written then
                    self:bindLocal(localVariable, sourceReg)
                    return
                end
            end
            local reused = self:tryReuseLocalReg()
            if reused ~= nil then
                self:compileExpr(value, reused)
                self:bindLocal(localVariable, reused)
                return
            end
        end
        local regs = self:alloc(count)
        self:compileExprList(regs, count, node.values)
        for index, localVariable in ipairs(node.vars) do
            self:bindLocal(localVariable, regs + index - 1)
        end
    elseif kind == "LocalFunction" then
        local reg = if self.optimizationLevel >= 1 then self:tryReuseLocalReg() else nil
        if reg == nil then
            reg = self:alloc(1)
        end
        self:bindLocal(node.localVar, reg)
        self:compileExpr(node.func, reg)
        -- The local exists only once its closure has been built.
        self.locals[node.localVar].startpc = self.builder:emitLabel()
    elseif kind == "FunctionStat" then
        local mark = self.regTop
        local reg = self:alloc(1)
        self:compileExpr(node.func, reg)
        local lvalue = self:compileLValue(node.target)
        self:assignValue(lvalue, reg)
        self.regTop = mark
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
        self:compileCall(node.expr, 0, 0, false)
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
            localOffset = #self.localStack,
            localOffsetContinue = #self.localStack,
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
            localOffset = #self.localStack,
            localOffsetContinue = #self.localStack,
            breakJumps = {},
            continueJumps = {},
            isRepeat = true,
        }
        self.loops[#self.loops + 1] = loop
        local mark = self.regTop
        local localMark = #self.localStack
        local loopLabel = builder:emitLabel()
        for _, statement in ipairs(node.body) do
            self:popStatLocals(node.body, statement, localMark)
            self:compileStat(statement)
        end
        local continueLabel = builder:emitLabel()
        local endJumps = {}
        self:compileConditionValue(node.condition, nil, endJumps, true)
        self:closeLocals(localMark)
        local backLabel = builder:emitLabel()
        builder:emitAD(OP.JUMPBACK, 0, 0)
        local endLabel = builder:emitLabel()
        builder:patchJump(backLabel, loopLabel)
        self:closeLocals(localMark)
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
        self:popLocals(localMark)
        self.loops[#self.loops] = nil
    elseif kind == "For" then
        if self:tryCompileUnrolledFor(node) then
            return
        end
        local loop = {
            localOffset = #self.localStack,
            localOffsetContinue = #self.localStack,
            breakJumps = {},
            continueJumps = {},
        }
        self.loops[#self.loops + 1] = loop
        local mark = self.regTop
        local localMark = #self.localStack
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
        self:bindLocal(node.var, variableReg)
        self:compileBlock(node.body)
        self:closeLocals(loop.localOffset)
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
        self:popLocals(localMark)
        self.regTop = mark
        self.loops[#self.loops] = nil
    elseif kind == "ForIn" then
        local loop = {
            localOffset = #self.localStack,
            localOffsetContinue = #self.localStack,
            breakJumps = {},
            continueJumps = {},
        }
        self.loops[#self.loops + 1] = loop
        local mark = self.regTop
        local localMark = #self.localStack
        local regs = self:alloc(3)
        self:compileExprList(regs, 3, node.values)
        self:alloc(math.max(#node.vars, 2))
        for index, localVariable in ipairs(node.vars) do
            self:bindLocal(localVariable, regs + 3 + index - 1)
        end
        local skipOp = OP.FORGPREP
        if self.optimizationLevel >= 1 and #node.vars <= 2 then
            local values = node.values
            if #values == 1 and values[1].kind == "Call" then
                if self:isDefaultGlobal(values[1].callee, "ipairs") then
                    skipOp = OP.FORGPREP_INEXT
                elseif self:isDefaultGlobal(values[1].callee, "pairs") then
                    skipOp = OP.FORGPREP_NEXT
                end
            elseif #values == 2 and not self.getfenvUsed and not self.setfenvUsed then
                if self:isDefaultGlobal(values[1], "next") then
                    skipOp = OP.FORGPREP_NEXT
                end
            end
        end
        local prepLabel = builder:emitLabel()
        builder:emitAD(skipOp, regs, 0)
        local loopLabel = builder:emitLabel()
        self:compileBlock(node.body)
        self:closeLocals(loop.localOffset)
        local continueLabel = builder:emitLabel()
        local backLabel = builder:emitLabel()
        builder:emitAD(OP.FORGLOOP, regs, 0)
        builder:emitAux((if skipOp == OP.FORGPREP_INEXT then bytecode.FORGLOOP_IPAIRS_BIT else 0) + #node.vars)
        local endLabel = builder:emitLabel()
        builder:patchJump(prepLabel, backLabel)
        builder:patchJump(backLabel, loopLabel)
        for _, jump in ipairs(loop.breakJumps) do
            builder:patchJump(jump, endLabel)
        end
        for _, jump in ipairs(loop.continueJumps) do
            builder:patchJump(jump, continueLabel)
        end
        self:popLocals(localMark)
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
            loop.localOffsetContinue = #self.localStack
            loop.continueOffset = true
        end
        self:closeLocals(loop.localOffsetContinue)
        local label = builder:emitLabel()
        builder:emitAD(OP.JUMP, 0, 0)
        loop.continueJumps[#loop.continueJumps + 1] = label
    elseif kind == "Return" then
        local values = node.values or {}
        local mark = self.regTop
        local frame = self.inlineFrames[#self.inlineFrames]
        if frame ~= nil then
            self:compileExprList(frame.target, frame.targetCount, values)
            self:closeLocals(frame.localOffset)
            local label = builder:emitLabel()
            builder:emitAD(OP.JUMP, 0, 0)
            frame.returnJumps[#frame.returnJumps + 1] = label
            self.regTop = mark
            return
        end
        if #values == 0 then
            self:closeLocals(0)
            builder:emitABC(OP.RETURN, 0, 1, 0)
        else
            local regs = self:alloc(#values)
            for index = 1, #values - 1 do
                self:compileExpr(values[index], regs + index - 1)
            end
            local multret = self:compileExprN(values[#values], regs + #values - 1, 0)
            self:closeLocals(0)
            self:emitLine(node)
            builder:emitABC(OP.RETURN, regs, if multret then 0 else #values + 1, 0)
        end
        self.regTop = mark
    else
        fail(self.line, "unsupported statement " .. tostring(kind))
    end
end

function Codegen:saveState(): any
    return {
        line = self.line,
        regTop = self.regTop,
        maxRegTop = self.maxRegTop,
        activeLocals = self.activeLocals,
        localStack = self.localStack,
        locals = self.locals,
        freeLocalRegs = self.freeLocalRegs,
        regUses = self.regUses,
        variables = self.variables,
        loops = self.loops,
        upvalues = self.upvalues,
        upvalueList = self.upvalueList,
        inlineFrames = self.inlineFrames,
    }
end

function Codegen:restoreState(state: any)
    self.line = state.line
    self.regTop = state.regTop
    self.maxRegTop = state.maxRegTop
    self.activeLocals = state.activeLocals
    self.localStack = state.localStack
    self.locals = state.locals
    self.freeLocalRegs = state.freeLocalRegs
    self.regUses = state.regUses
    self.variables = state.variables
    self.loops = state.loops
    self.upvalues = state.upvalues
    self.upvalueList = state.upvalueList
    self.inlineFrames = state.inlineFrames
end

function Codegen:resetFunctionState()
    self.regTop = 0
    self.maxRegTop = 0
    self.activeLocals = 0
    self.localStack = {}
    self.locals = {}
    self.freeLocalRegs = {}
    self.regUses = {}
    self.variables = {}
    self.loops = {}
    self.upvalues = {}
    self.upvalueList = {}
    self.inlineFrames = {}
end

function Codegen:compileFunction(node: any)
    local saved = self:saveState()
    self:resetFunctionState()
    local protoId = self.builder:beginFunction(#node.params, node.vararg)
    self.builder:setFunctionLine(node.line)
    if self.debugLevel >= 1 and node.debugName ~= nil then
        self.builder:setDebugFunctionName(node.debugName)
    end
    self:emitLine(node)
    if node.vararg then
        self.builder:emitABC(OP.PREPVARARGS, #node.params, 0, 0)
    end
    if #node.params > 0 then
        local args = self:alloc(#node.params)
        for index, localVariable in ipairs(node.params) do
            self:bindLocal(localVariable, args + index - 1)
        end
    end
    for _, statement in ipairs(node.body) do
        self:popStatLocals(node.body, statement, 0)
        self:compileStat(statement)
    end
    self:closeLocals(0)
    self:emitLine(node)
    self.builder:emitABC(OP.RETURN, 0, 1, 0)
    self:popLocals(0)
    local upvalues = self.upvalueList
    if self.debugLevel >= 2 then
        for _, localVariable in ipairs(upvalues) do
            self.builder:addDebugUpvalue(localVariable.name)
        end
    end
    local stackSize = math.max(self.maxRegTop, 1)
    self.builder:endFunction(stackSize, #upvalues)
    self:restoreState(saved)
    local canInline = self.optimizationLevel >= 2
        and not node.vararg
        and not node.method
        and not self.getfenvUsed
        and not self.setfenvUsed
    local info = {
        protoId = protoId,
        upvalues = upvalues,
        stackSize = stackSize,
        canInline = canInline,
    }
    if canInline then
        info.costModel = costmodel.modelCost(node.body, node.params, self.constants, function(call: any): boolean
            return self:isBuiltinCall(call)
        end)
        if costmodel.alwaysTerminates(self.constants, { kind = "Do", body = node.body }) then
            local returns = self:analyzeReturns(node)
            info.returnsOne = returns.returnsOne
            info.returnKind = returns.returnKind
            info.returnLocal = returns.returnLocal
            info.returnLocalCaptured = returns.returnLocalCaptured
        end
    end
    self.functionInfo[node] = info
end

function Codegen:compileChunk(tree: any): string
    local functions = {}
    for _, statement in ipairs(tree.body) do
        collectFunctions(statement, functions)
    end
    for _, node in ipairs(functions) do
        self:compileFunction(node)
    end

    local saved = self:saveState()
    self:resetFunctionState()
    local builder = self.builder
    local main = builder:beginFunction(0, true)
    builder:setFunctionLine(tree.line or 1)
    self:emitLine(tree)
    builder:emitABC(OP.PREPVARARGS, 0, 0, 0)
    for _, statement in ipairs(tree.body) do
        self:popStatLocals(tree.body, statement, 0)
        self:compileStat(statement)
    end
    self:closeLocals(0)
    self:emitLine(tree)
    builder:emitABC(OP.RETURN, 0, 1, 0)
    self:popLocals(0)
    builder:endFunction(math.max(self.maxRegTop, 1), 0)
    self:restoreState(saved)
    return builder:finalize(main)
end

function codegen.compile(tree: any, options: { debugLevel: number, optimizationLevel: number? }): string
    local instance = Codegen.new(options)
    local tracked = analysis.run(tree)
    instance.globals = tracked.globals
    instance.getfenvUsed = tracked.getfenvUsed
    instance.setfenvUsed = tracked.setfenvUsed
    if instance.optimizationLevel >= 1 then
        instance.constantState = constants.run(tree, {
            optimizationLevel = instance.optimizationLevel,
            getfenvUsed = instance.getfenvUsed,
            setfenvUsed = instance.setfenvUsed,
            globals = instance.globals,
        })
        instance.constants = instance.constantState.values
        instance.tableShapes = shapes.run(tree)
    end
    return instance:compileChunk(tree)
end

return codegen
