local Luae = require("../../src")
local bytecode = require("../../src/bytecode")
local loader = require("../../src/vm/loader")
local lune = require("../../src/hosts/lune")

local function newState(options: any?): any
    local adapter = table.clone(lune)
    adapter.output = { write = function() end }
    return Luae.createState(adapter, options)
end

local function run(source: string, options: any?): (any, string?)
    local state = newState(options)
    local script, message = state:createScript(source, { chunkName = "=case" })
    if script == nil then
        return nil, message
    end
    local results = table.pack(script:run())
    if results[1] ~= true then
        return nil, tostring(results[2])
    end
    return table.pack(table.unpack(results, 2, results.n))
end

-- Decodes one proto while skipping aux words, so an aux byte is never read as an opcode.
local function instructions(proto: any): { any }
    local list = {}
    local pc = 1
    local code = proto.code
    while pc <= #code do
        local word = code[pc]
        local op = word % 256
        local descriptor = bytecode.describe(op)
        assert(descriptor ~= nil and descriptor.implemented, "unknown or unimplemented opcode " .. tostring(op))
        list[#list + 1] = {
            name = descriptor.name,
            a = math.floor(word / 256) % 256,
            b = math.floor(word / 65536) % 256,
            c = math.floor(word / 16777216) % 256,
            d = bytecode.decodeD(word),
            aux = if descriptor.aux then code[pc + 1] else nil,
        }
        pc += if descriptor.aux then 2 else 1
    end
    return list
end

local function compileProto(source: string, options: any?): any
    local blob = assert(Luae.compile(source, options), "compilation failed")
    return assert(loader.load(blob, {})).protos[1]
end

local function countOps(source: string, name: string, options: any?): number
    local count = 0
    for _, instruction in ipairs(instructions(compileProto(source, options))) do
        if instruction.name == name then
            count += 1
        end
    end
    return count
end

local function findOp(source: string, name: string, options: any?): any?
    for _, instruction in ipairs(instructions(compileProto(source, options))) do
        if instruction.name == name then
            return instruction
        end
    end
    return nil
end

-- O1 is the default, O0 stays the plain baseline, and the hot comment overrides the option with the last one winning.
assert(countOps("return print", "GETIMPORT") == 1, "the default level is not O1")
assert(countOps("return print", "GETIMPORT", { optimizationLevel = 0 }) == 0, "O0 emitted GETIMPORT")
assert(countOps("return print", "GETGLOBAL", { optimizationLevel = 0 }) == 1, "O0 lost GETGLOBAL")
assert(
    countOps("--!optimize 2\nreturn print", "GETIMPORT", { optimizationLevel = 0 }) == 1,
    "a header did not raise the level"
)
assert(countOps("--!optimize 0\nreturn print", "GETIMPORT") == 0, "a header did not lower the level")
assert(countOps("--!optimize 1\nreturn print", "GETIMPORT", { optimizationLevel = 0 }) == 1, "a header did not set O1")
assert(countOps("--!optimize 2\n--!optimize 0\nreturn print", "GETIMPORT") == 0, "the last header did not win")
assert(
    countOps("--!optimize 9\nreturn print", "GETIMPORT", { optimizationLevel = 0 }) == 1,
    "an out-of-range header was not clamped to O2"
)
assert(countOps("print(1)\n--!optimize 0\nreturn print", "GETIMPORT") >= 1, "a non-header comment overrode the level")
assert(countOps("return math.abs(-1)", "FASTCALL1", { optimizationLevel = 0 }) == 0, "O0 emitted a FASTCALL")
assert(countOps("return pcall(print)", "FASTPCALL", { optimizationLevel = 0 }) == 0, "O0 emitted FASTPCALL")

-- Imports cover bare globals and up to three names, and never a global written anywhere in the chunk.
do
    local instruction = findOp("return math.pi", "GETIMPORT")
    assert(instruction ~= nil and math.floor(instruction.aux / 2 ^ 30) == 2, "an index chain was not imported")
end
do
    local instruction = findOp("return math.huge.pi", "GETIMPORT")
    assert(instruction ~= nil and math.floor(instruction.aux / 2 ^ 30) == 3, "a three-name chain was not imported")
end
assert(countOps("math = {}\nreturn math.pi", "GETIMPORT") == 0, "a written global was imported")
assert(countOps("local function f() math = {} end\nreturn math.pi", "GETIMPORT") == 0, "a nested write was ignored")
do
    assert(countOps("_G.foo = 1\nreturn _G.foo", "GETIMPORT") == 0, "a chain rooted at _G was imported")
    assert(countOps("_G.foo = 1\nreturn _G.foo", "GETTABLEKS") == 1, "the _G chain lost its GETTABLEKS")
end
assert(countOps("return _G", "GETIMPORT") == 0, "_G was imported instead of read from the proxy")
assert(countOps("return _G", "GETGLOBAL") == 1, "_G lost its GETGLOBAL")
assert(countOps("return math.pi", "GETTABLEKS", { optimizationLevel = 0 }) == 1, "O0 lost GETTABLEKS")

-- Resolution belongs to one load, so the same blob resolved against two roots holds two values.
do
    local blob = assert(Luae.compile("return marker"))
    local first = assert(loader.load(blob, { marker = 1 }))
    local second = assert(loader.load(blob, { marker = 2 }))
    local importIndex = nil
    for _, instruction in ipairs(instructions(first.protos[1])) do
        if instruction.name == "GETIMPORT" then
            importIndex = instruction.d + 1
        end
    end
    assert(importIndex ~= nil, "the blob has no import")
    assert(first.protos[1].constants[importIndex] == 1, "the first load resolved the wrong value")
    assert(second.protos[1].constants[importIndex] == 2, "the second load reused the first resolution")
    assert(first.protos[1] ~= second.protos[1], "a load shared its Proto")
end

-- Each FASTCALL form appears for a matching call and disappears at O0.
assert(findOp("return math.abs(-1)", "FASTCALL1") ~= nil, "one argument did not use FASTCALL1")
do
    local instruction = findOp("local b = 2\nreturn math.max(1, b)", "FASTCALL2")
    assert(instruction ~= nil, "two register arguments did not use FASTCALL2")
    assert(instruction.aux ~= nil, "FASTCALL2 lost its second argument register")
end
do
    local instruction = findOp("return math.max(1, 2)", "FASTCALL2K")
    assert(instruction ~= nil, "a constant second argument did not use FASTCALL2K")
    assert(instruction.aux ~= nil, "FASTCALL2K lost its constant")
end
assert(findOp("local a = 1\nreturn math.max(a, 2, 3)", "FASTCALL3") ~= nil, "three arguments did not use FASTCALL3")
do
    local instruction = findOp("return math.max(1, 2, 3, 4)", "FASTCALL")
    assert(instruction ~= nil, "four arguments did not use the generic FASTCALL")
    assert(instruction.a == 18, "the generic FASTCALL carries the wrong builtin id")
end
assert(findOp("return pcall(print)", "FASTPCALL") ~= nil, "pcall did not use FASTPCALL")
assert(findOp("return xpcall(print, print)", "FASTPCALL") ~= nil, "xpcall did not use FASTPCALL")
assert(findOp("local m = math\nreturn m.abs(-1)", "FASTCALL1") ~= nil, "a local library alias was not fast-called")
assert(
    findOp("local m = math or {}\nreturn m.abs(-1)", "FASTCALL1") ~= nil,
    "a conditional library alias was not fast-called"
)
assert(
    findOp("local m = math\nm = {}\nreturn m.abs(-1)", "FASTCALL1") == nil,
    "a written library alias was fast-called"
)
assert(findOp("local f = math.abs\nreturn f(-1)", "FASTCALL1") ~= nil, "a local function alias was not fast-called")
assert(
    findOp("local t = { pcall = print }\nreturn t.pcall(1)", "FASTPCALL") == nil,
    "a member named pcall used FASTPCALL"
)
do
    local instruction =
        findOp("local function f(...)\nlocal n = select('#', ...)\nreturn n\nend\nreturn f(1, 2)", "FASTCALL1")
    assert(instruction ~= nil and instruction.a == 57, "select vararg did not use FASTCALL1")
end
do
    local instruction = findOp("return bit32.extract(7, 1, 2)", "FASTCALL2K")
    assert(instruction ~= nil and instruction.a == 59, "bit32.extract did not use the EXTRACTK form")
end

-- Compiling the same source twice at O1 is byte-identical.
local twiceSource = [[
local m = math
math_replacement = nil
local total = m.max(1, 2, 3)
return total, math.pi, pcall(function() return m.abs(-1) end), print
]]
assert(Luae.compile(twiceSource) == Luae.compile(twiceSource), "two O1 compilations differ")

-- O0 and O1 agree on values and on the first error line for every fast path.
do
    local source = [[
local m = math
local boom = { pcall(error, "boom") }
local bad = { pcall(function() return m.abs({}) end) }
local t = { pcall = m.abs }
local function count(...)
    local n = select("#", ...)
    return n
end
local function pick(...)
    local first = select(2, ...)
    return first
end
local values = {
    m.abs(-1),
    m.max(1, 2),
    m.max(1, 2, 3, 4),
    m.floor(2.5),
    string.sub("abcd", 2),
    bit32.band(7, 3),
    select("#", 1, 2),
    t.pcall(-1),
    count(1, 2, 3),
    pick(1, 2, 3),
    bit32.extract(7, 1, 2),
    tostring(boom[1]),
    tostring(boom[2]),
    tostring(bad[1]),
    type(1),
    tostring(12),
    rawlen({ 1, 2 }),
}
return table.concat(values, "|")
]]
    local zero = assert(run(source, { optimizationLevel = 0 }))
    local one = assert(run(source, { optimizationLevel = 1 }))
    assert(zero[1] == one[1], "O0 and O1 disagree: " .. tostring(zero[1]) .. " vs " .. tostring(one[1]))

    local errorSource = "local m = math\nreturn m.abs({})"
    local zeroError = select(2, run(errorSource, { optimizationLevel = 0 }))
    local oneError = select(2, run(errorSource, { optimizationLevel = 1 }))
    assert(zeroError ~= nil and oneError ~= nil, "the erroring script succeeded")
    assert(zeroError == oneError, "first error lines differ:\n" .. tostring(zeroError) .. "\n" .. tostring(oneError))

    local indexSource = "return missing.field"
    local zeroIndex = select(2, run(indexSource, { optimizationLevel = 0 }))
    local oneIndex = select(2, run(indexSource, { optimizationLevel = 1 }))
    assert(zeroIndex ~= nil and oneIndex ~= nil, "the indexing script succeeded")
    assert(zeroIndex == oneIndex, "index error lines differ:\n" .. tostring(zeroIndex) .. "\n" .. tostring(oneIndex))
end

-- An environment made unsafe by setfenv takes the fallback path for GETIMPORT and FASTCALL.
do
    local source = [[
setfenv(1, {
    math = { pi = 42, abs = function() return 99 end, max = function(a, b) return a + b end },
    pcall = function(f) return "custom", f() end,
})
local n = -1
local status, value = pcall(function() return 5 end)
return math.pi, math.abs(-1), math.max(1, 2), math.abs(n), status, value
]]
    local zero = assert(run(source, { optimizationLevel = 0 }))
    local one = assert(run(source, { optimizationLevel = 1 }))
    assert(zero[1] == 42 and one[1] == 42, "GETIMPORT did not fall back on an unsafe environment")
    assert(zero[2] == 99 and one[2] == 99, "FASTCALL1 did not fall back on an unsafe environment")
    assert(zero[3] == 3 and one[3] == 3, "FASTCALL2K did not fall back on an unsafe environment")
    assert(zero[4] == 99 and one[4] == 99, "FASTCALL1 lost its fallback argument move")
    assert(zero[5] == "custom" and one[5] == "custom", "FASTPCALL did not fall back on an unsafe environment")
    assert(zero[6] == 5 and one[6] == 5, "FASTPCALL lost its fallback arguments")
end

-- A capability shadows the root, so an import may not bypass it.
do
    local state = newState()
    local script = assert(state:createScript("return math.pi", {
        chunkName = "=case",
        capabilities = { math = { pi = 7 } },
    }))
    local results = table.pack(script:run())
    assert(results[1] == true and results[2] == 7, "a capability did not shadow the root")
end

print("optimizer: ok")
