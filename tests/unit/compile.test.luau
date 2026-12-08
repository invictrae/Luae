local process = require("@lune/process")

local Builder = require("../../src/compiler/builder")
local Luae = require("../../src")
local bytecode = require("../../src/bytecode")

local SOURCE = 'print("hello")'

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

local longComment, longCommentMessage = Luae.compile("--[[ hello ]]")
assert(longComment == nil, "a long comment compiled")
assert(longCommentMessage == "script:1: Long comments are not supported", tostring(longCommentMessage))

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
