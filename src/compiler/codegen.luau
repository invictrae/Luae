local Builder = require("./builder")
local ast = require("./ast")

local codegen = {}

function codegen.compile(tree: ast.CallNode, options: { debugLevel: number }): string
    local builder = Builder.new()
    local functionId = builder:beginFunction(0, true)
    builder:setFunctionLine(tree.line)
    if options.debugLevel >= 1 then
        builder:setDebugLine(tree.line)
    end

    builder:emitABC(Builder.OP.PREPVARARGS, 0, 0, 0)

    local global = builder:addConstantString(tree.name)
    builder:emitABC(Builder.OP.GETGLOBAL, 0, 0, 0)
    builder:emitAux(global)

    for index, argument in ipairs(tree.args) do
        if options.debugLevel >= 1 then
            builder:setDebugLine(argument.line)
        end
        local constant = builder:addConstantString(argument.value)
        builder:emitAD(Builder.OP.LOADK, index, constant)
    end

    builder:emitABC(Builder.OP.CALL, 0, #tree.args + 1, 1)
    builder:emitABC(Builder.OP.RETURN, 0, 1, 0)
    builder:endFunction(#tree.args + 1)

    return builder:finalize(functionId)
end

return codegen
