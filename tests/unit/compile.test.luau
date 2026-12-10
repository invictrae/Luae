local process = require("@lune/process")

local Builder = require("../../src/compiler/builder")
local Luae = require("../../src")
local bytecode = require("../../src/bytecode")
local loader = require("../../src/vm/loader")
local lune = require("../../src/hosts/lune")

local SOURCE = 'print("hello")'

local function newState(debugLevel: number?): any
    local adapter = table.clone(lune)
    adapter.output = { write = function() end }
    return Luae.createState(adapter, { debugLevel = debugLevel })
end

local function loadModuleChunk(chunk: string): any
    local module, message = loader.load(chunk)
    assert(module ~= nil, tostring(message))
    return module
end

local function hex(moduleChunk: string): string
    return (moduleChunk:gsub(".", function(byte)
        return string.format("%02x", string.byte(byte))
    end))
end

local function runModuleChunk(moduleChunk: string): string
    local started, result = pcall(process.exec, "lune", {
        "run",
        "tests/unit/helpers/load-module-chunk.luau",
        hex(moduleChunk),
    })
    assert(started, "could not start lune: " .. tostring(result))
    assert(result.ok, string.format("module chunk failed with exit code %d:\n%s", result.code, result.stderr))
    return result.stdout
end

local moduleChunk = assert(Luae.compile(SOURCE))
assert(type(moduleChunk) == "string", "compile did not return a module chunk")
assert(moduleChunk:byte(1) == 14, "module chunk does not start with bytecode version 14")
assert(moduleChunk:byte(2) == 3, "module chunk does not use type version 3")
assert(Luae.compile(SOURCE) == moduleChunk, "compiling the same source twice is not deterministic")
assert(Luae.compile(SOURCE, { optimizationLevel = 1, debugLevel = 1 }) == moduleChunk, "defaults are not O1/g1")
assert(runModuleChunk(moduleChunk):gsub("%s+$", "") == "hello", "the module chunk did not print hello")

local debugZero = assert(Luae.compile(SOURCE, { debugLevel = 0 }))
assert(debugZero ~= moduleChunk, "debugLevel 0 produced the same module chunk as debugLevel 1")
assert(runModuleChunk(debugZero):gsub("%s+$", "") == "hello", "the debugLevel 0 module chunk did not print hello")

local optimizationZero = assert(Luae.compile(SOURCE, { optimizationLevel = 0 }))
assert(runModuleChunk(optimizationZero):gsub("%s+$", "") == "hello", "the O0 module chunk did not print hello")

local multipleArguments = assert(Luae.compile('print("hello", "world") -- trailing comment'))
assert(
    runModuleChunk(multipleArguments):gsub("%s+$", "") == "hello world",
    "the module chunk with two arguments did not print correctly"
)

local longComment = assert(Luae.compile("--[[ hello ]] print(1)"), "a long comment did not compile")
assert(runModuleChunk(longComment):gsub("%s+$", "") == "1", "the long comment chunk did not run")

local function rejects(name: string, value: any)
    local ok, message = pcall(Luae.compile, SOURCE, { [name] = value })
    assert(not ok, string.format("%s accepted %s", name, tostring(value)))
    assert(tostring(message):match("^luae:"), "the error is not a plain luae error: " .. tostring(message))
end

rejects("optimizationLevel", 3)
rejects("optimizationLevel", -1)
rejects("optimizationLevel", 1.5)
rejects("optimizationLevel", "1")
rejects("debugLevel", 3)

local missingClose, missingCloseMessage = Luae.compile('print("hello"')
assert(missingClose == nil, "unbalanced source compiled")
assert(missingCloseMessage == "script:1: Expected ')'", tostring(missingCloseMessage))

local incomplete, incompleteMessage = Luae.compile("hello world")
assert(incomplete == nil, "an incomplete statement compiled")
assert(
    incompleteMessage == "script:1: Incomplete statement: expected assignment or a function call",
    tostring(incompleteMessage)
)

local unterminated, unterminatedMessage = Luae.compile('print("abc)')
assert(unterminated == nil, "an unterminated string compiled")
assert(unterminatedMessage == "script:1: Unterminated string", tostring(unterminatedMessage))

local malformedNumber, malformedNumberMessage = Luae.compile("print(0x)")
assert(malformedNumber == nil, "a malformed number compiled")
assert(malformedNumberMessage == "script:1: Malformed number", tostring(malformedNumberMessage))

local malformedEscape, malformedEscapeMessage = Luae.compile('print("\\xZ")')
assert(malformedEscape == nil, "a malformed escape compiled")
assert(
    malformedEscapeMessage == "script:1: String literal contains malformed escape sequence",
    tostring(malformedEscapeMessage)
)

local trailingReturn, trailingReturnMessage = Luae.compile("return 1 print(2)")
assert(trailingReturn == nil, "a statement after return compiled")
assert(trailingReturnMessage == "script:1: Expected end of file", tostring(trailingReturnMessage))

local twoStatements = assert(Luae.compile('print("one")\nprint("two")'))
assert(runModuleChunk(twoStatements):gsub("%s+$", "") == "one\ntwo", "two statements did not run under the host loader")

local controlFlow = assert(Luae.compile("local n = 0\nfor i = 1, 3 do n += i end\nprint(n)"))
assert(runModuleChunk(controlFlow):gsub("%s+$", "") == "6", "control flow did not run under the host loader")

local extraInitializer = assert(Luae.compile("local a = 1, 2\nprint(a)"))
assert(
    runModuleChunk(extraInitializer):gsub("%s+$", "") == "1",
    "extra local initializers did not run under the host loader"
)

local functions = assert(
    Luae.compile(
        "local function f(a, ...) return a, select('#', ...), ... end\n"
            .. "print(f(1, 2, 3))\n"
            .. "local t = { value = 10 }\n"
            .. "function t:add(x) return self.value + x end\n"
            .. "print(t:add(5))\n"
            .. "local fs = {}\n"
            .. "for i = 1, 3 do fs[i] = function() return i end end\n"
            .. "print(fs[1](), fs[2](), fs[3]())"
    )
)
assert(
    runModuleChunk(functions):gsub("%s+$", "") == "1 2 2 3\n15\n1 2 3",
    "functions, varargs and closures did not run under the host loader"
)

-- The pairs/ipairs fast prep forms load and run on the host's Luau VM too.
local loops = assert(
    Luae.compile(
        "local t = { 10, 20, 30 }\n"
            .. "local total = 0\n"
            .. "for i, v in ipairs(t) do total += i + v end\n"
            .. "for k, v in pairs(t) do total += 1 end\n"
            .. "for k in pairs(t) do total += 1 end\n"
            .. "print(total)"
    )
)
assert(runModuleChunk(loops):gsub("%s+$", "") == "72", "the fast loop forms did not run under the host loader")

local function builderRejects(action: () -> ())
    local ok, message = pcall(action)
    assert(not ok, "the builder accepted an out-of-range emission")
    assert(tostring(message):match("^luae:"), "the builder error is not a plain luae error: " .. tostring(message))
end

local builder = Builder.new()
builder:beginFunction(0, false)
builderRejects(function()
    builder:emitABC(bytecode.OP.LOADK, 256, 0, 0)
end)
builderRejects(function()
    builder:emitAD(bytecode.OP.LOADK, 0, 32768)
end)
builderRejects(function()
    builder:endFunction(256)
end)

-- Types, attributes and const are parsed and erased.
local typedSource = [==[
type Point = { x: number, y: number, [string]: any }
export type Result<T> = { ok: boolean, value: T }
type Callback<T..., R...> = (T...) -> R...
type function identityType<T>(value: T): T
    return value :: any
end
@checked
local function pick<T>(value: T, other: T?): T
    return if value ~= nil then value else other :: T
end
@native
local function scaled(value: number): number
    return value * 2
end
@[deprecated({ use = "pick" })]
@checked
local function legacy(value: number): number
    return value
end
@[checked, native]
local function listed(value: number): number
    return value
end
const scale: number = 2
local point: Point = { x = 1, y = 2 }
local f = pick<<number>>(4, 9)
local s = `value {f}` :: string
local t: { number } = { 1, 2, 3 }
local i: number = 0
for index: number = 1, 3 do i += index end
for key: string, value: number in { a = 1 } do i += value end
local function checked(a: number, ...: (string, number)): (number, string)
    return a * scale, "done"
end
local n, word = checked(5, "x", 1)
return f, s, t[2], i, n, word
]==]
local typedChunk = assert(Luae.compile(typedSource))
local typedModule = loadModuleChunk(typedChunk)
for _, proto in ipairs(typedModule.protos) do
    assert(proto.typeInfoSize == 0, "a typed chunk carried type info")
end
local typedState = newState()
local typedScript = assert(typedState:loadScript(typedChunk))
local typedResults = table.pack(typedScript:run())
assert(typedResults[1] == true, "the typed chunk failed: " .. tostring(typedResults[2]))
assert(
    table.concat(
        { typedResults[2], typedResults[3], typedResults[4], typedResults[5], typedResults[6], typedResults[7] },
        "|"
    ) == "4|value 4|2|7|10|done",
    "the typed chunk produced the wrong results"
)

local annotatedCode =
    loadModuleChunk(assert(Luae.compile("local x: number = 1\nlocal y = x :: number\nreturn y"))).protos[1].code
local plainCode = loadModuleChunk(assert(Luae.compile("local x = 1\nlocal y = x\nreturn y"))).protos[1].code
assert(#annotatedCode == #plainCode, "type annotations emitted runtime code")
local erased =
    loadModuleChunk(assert(Luae.compile("type function f(x: number): number\n    return x + 1\nend\nreturn 1")))
assert(erased.protos[1].code[1] % 256 == bytecode.OP.PREPVARARGS, "a type function emitted a proto")

local function rejectsConstruct(source: string, name: string)
    local chunk, message = Luae.compile(source)
    assert(chunk == nil, name .. " compiled")
    assert(message:find(name, 1, true) ~= nil, name .. " was not named in: " .. tostring(message))
end

rejectsConstruct("export local x = 1", "Export-by-value")
rejectsConstruct("export function f() end", "Export-by-value")
rejectsConstruct("@noinline\nlocal function f() end", "@noinline")
rejectsConstruct("class C\nend", "classes")
rejectsConstruct("local class C\nend", "classes")
rejectsConstruct("const class C\nend", "classes")
rejectsConstruct("if local x = 1 then end", "if local")
rejectsConstruct("if const x = 1 then end", "if const")
rejectsConstruct("while local x = 1 do end", "while local")
rejectsConstruct("while const x = 1 do end", "while const")
rejectsConstruct("declare function f() end", "Declaration syntax")
rejectsConstruct("const a, b = 1", "Missing initializer")
rejectsConstruct("const a", "Missing initializer")

local chainedCast, chainedCastMessage = Luae.compile("local x = 1 :: number :: any")
assert(chainedCast == nil and chainedCastMessage:find("Expected", 1, true) ~= nil, "chained casts compiled")
local newlineCall, newlineCallMessage = Luae.compile('local f = print\nf\n("x")')
assert(newlineCall == nil and newlineCallMessage:find("Ambiguous syntax", 1, true) ~= nil, "a newline call compiled")

-- Debug levels: g0 omits everything, g1 adds lines and names, g2 adds locals and upvalues.
local debugSource = [[
local top = 1
local function outer(a)
    local b = a + top
    return function(c) return b + c + top end
end
return outer(2)(3)
]]
local debugZeroModule = loadModuleChunk(assert(Luae.compile(debugSource, { debugLevel = 0 })))
for _, proto in ipairs(debugZeroModule.protos) do
    assert(proto.lines == nil, "g0 emitted line info")
    assert(proto.debugName == nil, "g0 emitted a debug name")
    assert(proto.debugLocals == nil and proto.debugUpvalues == nil, "g0 emitted debug tables")
end
local debugOneModule = loadModuleChunk(assert(Luae.compile(debugSource, { debugLevel = 1 })))
for _, proto in ipairs(debugOneModule.protos) do
    assert(proto.lines ~= nil, "g1 omitted line info")
    assert(proto.debugLocals == nil and proto.debugUpvalues == nil, "g1 emitted debug tables")
end
assert(debugOneModule.protos[2].debugName == "outer", "g1 did not emit the function debug name")
assert(debugOneModule.protos[1].linedefined == 4, "g1 emitted the wrong defined line")
assert(debugOneModule.protos[2].linedefined == 2, "g1 emitted the wrong defined line")
assert(debugOneModule.protos[3].linedefined == 1, "g1 emitted the wrong defined line")
local debugTwoModule = loadModuleChunk(assert(Luae.compile(debugSource, { debugLevel = 2 })))
local outerProto = debugTwoModule.protos[2]
local outerLocals = {}
for _, entry in ipairs(outerProto.debugLocals or {}) do
    outerLocals[entry.name] = true
end
assert(outerLocals.a and outerLocals.b, "g2 omitted local names")
assert(debugTwoModule.protos[1].debugUpvalues[1] == "b", "g2 omitted upvalue names")
local mainLocals = {}
for _, entry in ipairs(debugTwoModule.protos[3].debugLocals or {}) do
    mainLocals[entry.name] = true
end
-- `top` is a redundant local at O1: every read folds, so upstream records no debug entry for it.
assert(mainLocals.outer and not mainLocals.top, "g2 recorded the wrong main locals")
for _, proto in ipairs(debugTwoModule.protos) do
    for _, entry in ipairs(proto.debugLocals or {}) do
        assert(entry.startpc <= entry.endpc and entry.endpc <= #proto.code, "a debug local range is out of bounds")
    end
end

-- A forward jump beyond 16 bits expands through the trampoline and remaps debug pcs.
do
    local jumpBuilder = Builder.new()
    local functionId = jumpBuilder:beginFunction(0, false)
    jumpBuilder:setFunctionLine(1)
    jumpBuilder:setDebugLine(1)
    local jumpLabel = jumpBuilder:emitLabel()
    jumpBuilder:emitAD(bytecode.OP.JUMP, 0, 0)
    jumpBuilder:emitABC(bytecode.OP.LOADB, 0, 1, 0)
    for _ = 1, 40000 do
        jumpBuilder:emitABC(bytecode.OP.MOVE, 0, 0, 0)
    end
    jumpBuilder:patchJump(jumpLabel, jumpBuilder:emitLabel())
    jumpBuilder:emitABC(bytecode.OP.RETURN, 0, 2, 0)
    jumpBuilder:addDebugLocal("x", 0, 1, jumpBuilder:emitLabel())
    jumpBuilder:endFunction(1)
    local jumpChunk = jumpBuilder:finalize(functionId)
    local jumpModule = loadModuleChunk(jumpChunk)
    local jumpProto = jumpModule.protos[1]
    local trampolines = 0
    for _, word in ipairs(jumpProto.code) do
        if word % 256 == bytecode.OP.JUMPX then
            trampolines += 1
        end
    end
    assert(trampolines == 1, "the long jump did not use a JUMPX trampoline")
    assert(jumpProto.debugLocals[1].startpc == 3, "the long jump did not remap a debug start")
    assert(jumpProto.debugLocals[1].endpc == #jumpProto.code, "the long jump did not remap a debug end")
    local jumpScript = assert(newState():loadScript(jumpChunk))
    local jumpResults = table.pack(jumpScript:run())
    assert(jumpResults[1] == true and jumpResults[2] == nil, "the long jump did not run correctly")
end

-- A jump that fits 16 bits is repatched after another jump expands the code.
do
    local jumpBuilder = Builder.new()
    local functionId = jumpBuilder:beginFunction(0, false)
    jumpBuilder:setFunctionLine(1)
    jumpBuilder:setDebugLine(1)
    local shortLabel = jumpBuilder:emitLabel()
    jumpBuilder:emitAD(bytecode.OP.JUMP, 0, 0)
    local longLabel = jumpBuilder:emitLabel()
    jumpBuilder:emitAD(bytecode.OP.JUMP, 0, 0)
    for _ = 1, 40000 do
        jumpBuilder:emitABC(bytecode.OP.MOVE, 0, 0, 0)
    end
    jumpBuilder:emitABC(bytecode.OP.LOADB, 0, 1, 0)
    jumpBuilder:emitABC(bytecode.OP.LOADB, 0, 1, 0)
    local shortTarget = jumpBuilder:emitLabel()
    jumpBuilder:emitABC(bytecode.OP.RETURN, 0, 2, 0)
    local longTarget = jumpBuilder:emitLabel()
    jumpBuilder:emitABC(bytecode.OP.RETURN, 0, 1, 0)
    jumpBuilder:patchJump(shortLabel, shortTarget)
    jumpBuilder:patchJump(longLabel, longTarget)
    jumpBuilder:endFunction(1)
    local jumpChunk = jumpBuilder:finalize(functionId)
    local jumpScript = assert(newState():loadScript(jumpChunk))
    local jumpResults = table.pack(jumpScript:run())
    assert(jumpResults[1] == true and jumpResults[2] == nil, "the short jump was not repatched after expansion")
end

-- A backward jump beyond 16 bits also expands and loads.
do
    local jumpBuilder = Builder.new()
    local functionId = jumpBuilder:beginFunction(0, false)
    jumpBuilder:setFunctionLine(1)
    jumpBuilder:setDebugLine(1)
    jumpBuilder:emitABC(bytecode.OP.LOADB, 0, 1, 0)
    local target = jumpBuilder:emitLabel()
    for _ = 1, 40000 do
        jumpBuilder:emitABC(bytecode.OP.MOVE, 0, 0, 0)
    end
    local jumpLabel = jumpBuilder:emitLabel()
    jumpBuilder:emitAD(bytecode.OP.JUMPIFNOT, 0, 0)
    jumpBuilder:patchJump(jumpLabel, target)
    jumpBuilder:emitABC(bytecode.OP.RETURN, 0, 2, 0)
    jumpBuilder:endFunction(1)
    local jumpChunk = jumpBuilder:finalize(functionId)
    local backwardModule = loadModuleChunk(jumpChunk)
    assert(
        backwardModule.protos[1].code[#backwardModule.protos[1].code] % 256 == bytecode.OP.RETURN,
        "the backward jump chunk does not end with RETURN"
    )
    local jumpScript = assert(newState():loadScript(jumpChunk))
    local jumpResults = table.pack(jumpScript:run())
    assert(jumpResults[1] == true and jumpResults[2] == true, "the backward long jump did not run correctly")
end

-- A jump beyond 24 bits fails compilation instead of producing an unloadable chunk.
do
    local jumpBuilder = Builder.new()
    jumpBuilder:beginFunction(0, false)
    jumpBuilder:setFunctionLine(1)
    jumpBuilder:setDebugLine(1)
    jumpBuilder:emitAD(bytecode.OP.JUMP, 0, 0)
    for _ = 1, 8388610 do
        jumpBuilder:emitABC(bytecode.OP.MOVE, 0, 0, 0)
    end
    local target = jumpBuilder:emitLabel()
    local ok, message = pcall(function()
        jumpBuilder:patchJump(0, target)
    end)
    assert(not ok, "a jump beyond 24 bits was accepted")
    assert(tostring(message):find("Exceeded jump distance", 1, true) ~= nil, "the long jump error is wrong")
end

-- Exhaustion failures carry the failing source location and never emit a chunk.
local function exhaustion(name: string, source: string, expectedLine: number, expectedText: string)
    local chunk, message = Luae.compile(source, { debugLevel = 2 })
    assert(chunk == nil, name .. " exhaustion compiled")
    local prefix = string.format("script:%d: ", expectedLine)
    assert(message:sub(1, #prefix) == prefix, name .. " error has no location: " .. tostring(message))
    assert(message:find(expectedText, 1, true) ~= nil, name .. " error is wrong: " .. tostring(message))
end

local registerArguments = {}
for index = 1, 255 do
    registerArguments[index] = "1"
end
exhaustion(
    "register",
    "local function f() end f(" .. table.concat(registerArguments, ",") .. ")",
    1,
    "exceeded limit 255"
)

local manyLocals = {}
local manyReads = {}
for index = 1, 201 do
    -- A vararg initializer is not a constant, so no local is eliminated before the limit is reached.
    manyLocals[index] = "local a" .. index .. " = ..."
    manyReads[index] = "a" .. index
end
manyLocals[#manyLocals + 1] = "print(" .. table.concat(manyReads, ",") .. ")"
exhaustion("local debug table", table.concat(manyLocals, "\n"), 201, "exceeded limit 200")

local upvalueOuterLocals = {}
local innerReads = { "local s = 0" }
for index = 1, 200 do
    -- Empty tables keep the reads live: a foldable initializer would drop them from the upvalue list.
    upvalueOuterLocals[index] = "local a" .. index .. " = {}"
    innerReads[#innerReads + 1] = "s += a" .. index
end
innerReads[#innerReads + 1] = "s += b1 + b2"
innerReads[#innerReads + 1] = "return s"
local upvalueSource = table.concat(upvalueOuterLocals, "\n")
    .. "\nlocal function mid()\nlocal b1 = {} local b2 = {}\nlocal function inner()\n"
    .. table.concat(innerReads, "\n")
    .. "\nend return inner end return mid"
exhaustion("upvalue", upvalueSource, 202, "exceeded limit 200")

do
    local protoBuilder = Builder.new()
    local ids = {}
    for index = 1, 32769 do
        ids[index] = protoBuilder:beginFunction(0, false)
        protoBuilder:setFunctionLine(1)
        protoBuilder:emitABC(bytecode.OP.RETURN, 0, 1, 0)
        protoBuilder:endFunction(1)
    end
    protoBuilder:beginFunction(0, false)
    protoBuilder:setFunctionLine(1)
    local ok, message
    for index = 1, 32769 do
        ok, message = pcall(function()
            protoBuilder:addChildFunction(ids[index])
        end)
        if not ok then
            break
        end
    end
    assert(not ok, "the proto limit was not enforced")
    assert(tostring(message):find("child proto count", 1, true) ~= nil, "the proto limit error is wrong")
end

do
    local constantBuilder = Builder.new()
    constantBuilder:beginFunction(0, false)
    constantBuilder:setFunctionLine(1)
    constantBuilder:setDebugLine(7)
    -- The guard is what matters; the real table is unreachable within a test.
    constantBuilder.current.constants = setmetatable({}, {
        __len = function()
            return bytecode.MAX_CONSTANT
        end,
    })
    local ok, message = pcall(function()
        constantBuilder:addConstantString("x")
    end)
    assert(not ok, "the constant limit was not enforced")
    assert(message.line == 7, "the constant limit error has no location")
    assert(tostring(message):find("constant table", 1, true) ~= nil, "the constant limit error is wrong")
end

-- Emitted chunks carry no feedback, type info, inlinable cost or feedback opcodes.
for _, proto in ipairs(loadModuleChunk(assert(Luae.compile(typedSource))).protos) do
    assert(proto.typeInfoSize == 0, "a chunk carried type info")
    assert(proto.feedbackCount == 0, "a chunk carried feedback slots")
    assert(proto.flags % 16 < 8, "a chunk carried an inlinable cost")
    for _, word in ipairs(proto.code) do
        local op = word % 256
        assert(op ~= bytecode.OP.CALLFB and op ~= bytecode.OP.CMPPROTO, "a chunk carried a feedback opcode")
    end
end
