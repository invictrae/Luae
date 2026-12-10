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

local function runBoth(source: string): (any, any)
    return assert(run(source, { optimizationLevel = 0 })), assert(run(source, { optimizationLevel = 1 }))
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

local function compileModule(source: string, options: any?): any
    local blob = assert(Luae.compile(source, options), "compilation failed")
    return assert(loader.load(blob, {}))
end

local function compileProto(source: string, options: any?): any
    return compileModule(source, options).protos[1]
end

local function compileMain(source: string, options: any?): any
    local module = compileModule(source, options)
    return module.protos[module.main + 1]
end

local function findIn(proto: any, name: string): any?
    for _, instruction in ipairs(instructions(proto)) do
        if instruction.name == name then
            return instruction
        end
    end
    return nil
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
    return findIn(compileProto(source, options), name)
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
assert(findOp("local a = ...\nreturn math.max(a, 2, 3)", "FASTCALL3") ~= nil, "three arguments did not use FASTCALL3")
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

-- Constant folding emits the folded value directly, and O0 keeps the plain expression.
do
    local instruction = findOp("local x = 1 + 2\nreturn x", "LOADN")
    assert(instruction ~= nil and instruction.d == 3, "an arithmetic constant was not folded")
    assert(countOps("local x = 1 + 2\nreturn x", "ADD") == 0, "a folded addition kept its ADD")
    assert(countOps("local x = 1 + 2\nreturn x", "ADD", { optimizationLevel = 0 }) == 1, "O0 folded an addition")
end
do
    local proto = compileProto('local x = "ab" .. "cd"\nreturn x')
    local folded = nil
    local concats = 0
    for _, instruction in ipairs(instructions(proto)) do
        if instruction.name == "CONCAT" then
            concats += 1
        elseif instruction.name == "LOADK" and proto.constants[instruction.d + 1] == "abcd" then
            folded = true
        end
    end
    assert(folded and concats == 0, "a string concatenation was not folded")
end
do
    local under = ('local a = "%s"\nlocal b = "%s"\nreturn a .. b'):format(("x"):rep(2048), ("y"):rep(2048))
    local over = ('local a = "%s"\nlocal b = "%s"\nreturn a .. b'):format(("x"):rep(2049), ("y"):rep(2048))
    assert(countOps(under, "CONCAT") == 0, "a concatenation at the string limit was not folded")
    assert(countOps(over, "CONCAT") == 1, "a concatenation over the string limit was folded")
end
assert(countOps("return not nil", "NOT") == 0, "a constant not was not folded")
assert(countOps("return not nil", "NOT", { optimizationLevel = 0 }) == 1, "O0 folded a constant not")
assert(countOps("local a = 2\nlocal b = 3\nreturn a * b", "MUL") == 0, "constant locals were not propagated")
assert(countOps("if 1 < 2 then\nreturn 1\nend", "JUMPIF") == 0, "a constant condition kept its jump")
assert(countOps("local x = if 1 then 2 else 3\nreturn x", "JUMPIF") == 0, "a constant if-else expression kept its jump")

-- Environment-dependent values never fold: a getfenv or setfenv use cannot turn a library member into a constant.
do
    local source = "local p = math.pi\nlocal j = getfenv\nreturn p, j"
    -- One import for math.pi and one for getfenv; a folded math.pi would leave a bare LOADK.
    assert(countOps(source, "GETIMPORT") == 2, "math.pi folded across a getfenv use")
end
do
    local source = "local p = math.pi\nlocal j = setfenv\nlocal x = 1 + 2\nreturn p, j, x"
    assert(findOp(source, "LOADN") ~= nil and findOp(source, "LOADN").d == 3, "setfenv blocked literal folding")
    assert(countOps(source, "GETIMPORT") == 2, "math.pi folded across a setfenv use")
end

-- Record-only table literals become templates that DUPTABLE clones.
assert(countOps("return { a = 1, b = 's' }", "DUPTABLE") == 1, "a record table did not use a template")
assert(countOps("return { a = 1, b = 's' }", "SETTABLEKS") == 0, "a prefilled template still assigned its keys")
assert(countOps("return { a = f() }", "SETTABLEKS") == 1, "a blank template slot lost its assignment")
assert(countOps("return { 1, 2, a = 3 }", "DUPTABLE") == 0, "a mixed table used a template")
assert(countOps("return { [1] = 1, [2] = 2 }", "DUPTABLE") == 0, "an indexed table used a template")
do
    local fields = {}
    for index = 1, 33 do
        fields[index] = "k" .. index .. " = " .. index
    end
    local source = "return { " .. table.concat(fields, ", ") .. " }"
    assert(countOps(source, "DUPTABLE") == 0, "a template over 32 entries was emitted")
end
do
    local proto = compileProto(
        "local a = { x = 1, y = 2 }\nlocal b = { x = 1, y = 2 }\nlocal c = { x = 3, y = 2 }\nreturn a, b, c"
    )
    local ids = {}
    for _, instruction in ipairs(instructions(proto)) do
        if instruction.name == "DUPTABLE" then
            ids[#ids + 1] = instruction.d
        end
    end
    assert(#ids == 3, "the three templates were not all emitted")
    assert(ids[1] == ids[2], "identical templates did not dedupe")
    assert(ids[1] ~= ids[3], "templates with different values deduped")
end
-- A duplicate key keeps the position of its first appearance and the value of its first non-constant.
do
    local proto = compileProto("return { x = 1, y = f(), x = 2 }")
    local template = nil
    for _, instruction in ipairs(instructions(proto)) do
        if instruction.name == "DUPTABLE" then
            template = proto.constants[instruction.d + 1]
        end
    end
    assert(template ~= nil, "the duplicate-key table did not use a template")
    local order = {}
    for key, value in pairs(template) do
        order[#order + 1] = key .. "=" .. tostring(value)
    end
    table.sort(order)
    assert(table.concat(order, ",") == "x=2,y=0", "the template serialised the wrong entries")
end

-- A shape's dedupe key must not collide with a different shape that serialises to the same ids.
do
    local source = [[
local f = function() return 1 end
local a = { x = f(), y = f() }
local b = { x = "y" }
local count = 0
for _ in pairs(b) do count += 1 end
return a.x, a.y, b.x, b.y, count
]]
    local zero, one = runBoth(source)
    for index = 1, 5 do
        assert(zero[index] == one[index], "two shapes shared one template at index " .. index)
    end
end

-- A clone is a fresh table, so mutating one literal never reaches the shared template.
do
    local results = assert(run(
        [[
local function make() return { x = 1 } end
local first = make()
local second = make()
first.x = 2
return second.x
]],
        { optimizationLevel = 1 }
    ))
    assert(results[1] == 1, "a template clone shared its table between executions")
end

-- Predicted shapes feed NEWTABLE: array bounds and hash fields are hints only.
do
    local instruction = findOp("local t = {}\nfor i = 1, 4 do t[i] = i end\nreturn t", "NEWTABLE")
    assert(instruction ~= nil and instruction.aux == 4, "the array shape hint is wrong")
end
do
    local instruction = findOp("local t = {}\nt.x = 1\nt.y = 2\nreturn t", "NEWTABLE")
    assert(instruction ~= nil and instruction.b == 2, "the hash shape hint is wrong")
end
do
    local instruction = findOp("local t = setmetatable({}, {})\nt[1] = 1\nreturn t", "NEWTABLE")
    assert(instruction ~= nil and instruction.aux == 1, "a setmetatable hint was not predicted")
end
do
    local instruction = findOp("local t = {}\nt[1] = 1\nt[3] = 3\nreturn t", "NEWTABLE")
    assert(instruction ~= nil and instruction.aux == 1, "a gap in the keys stopped the array prediction")
end
do
    local instruction = findOp("local t = {}\nt[2] = 2\nreturn t", "NEWTABLE")
    assert(instruction ~= nil and instruction.aux == 0, "a non-sequential key was treated as an array")
end

-- Equality against a folded constant uses the dedicated jump, with the negation flag and kind it needs.
local function jumpKindOps(source: string): { string }
    local names = {}
    for _, instruction in ipairs(instructions(compileProto(source))) do
        if instruction.name:sub(1, 8) == "JUMPXEQK" then
            names[#names + 1] = instruction.name
        end
    end
    return names
end
assert(
    countOps("local x = ...\nif x == 1 then end", "JUMPIFEQ")
            + countOps("local x = ...\nif x == 1 then end", "JUMPIFNOTEQ")
        == 0,
    "a numeric constant kept the generic jump"
)
assert(jumpKindOps("local x = ...\nif x == 1 then end")[1] == "JUMPXEQKN", "a number did not use JUMPXEQKN")
assert(jumpKindOps("local x = ...\nif x == 's' then end")[1] == "JUMPXEQKS", "a string did not use JUMPXEQKS")
assert(jumpKindOps("local x = ...\nif x == true then end")[1] == "JUMPXEQKB", "a boolean did not use JUMPXEQKB")
assert(jumpKindOps("local x = ...\nif x == nil then end")[1] == "JUMPXEQKNIL", "nil did not use JUMPXEQKNIL")
assert(jumpKindOps("local x = ...\nif 1 == x then end")[1] == "JUMPXEQKN", "a left-hand constant missed the jump")
assert(countOps("local x = ...\nif x == 1 + 1 then end", "JUMPXEQKN") == 1, "a folded right side missed the jump")
assert(
    countOps("local x = ...\nlocal t = {}\nif x == t.a then end", "JUMPIFNOTEQ") == 1,
    "an unknown right side lost the generic jump"
)
do
    local equality = findOp("local x = ...\nif x == 1 then end", "JUMPXEQKN")
    local inequality = findOp("local x = ...\nif x ~= 1 then end", "JUMPXEQKN")
    assert(equality ~= nil and equality.aux ~= nil, "the equality jump lost its aux")
    assert(inequality ~= nil and inequality.aux ~= nil, "the inequality jump lost its aux")
    assert(select(2, bytecode.decodeJumpEqualAux(equality.aux)) == true, "an equality jump lost its flag")
    assert(select(2, bytecode.decodeJumpEqualAux(inequality.aux)) == false, "an inequality jump gained a flag")
end

-- The jump keeps the generic comparison semantics, including NaN and negative zero.
do
    local source = [[
local nan = 0/0
local zero = 0
local negative = -0.0
local x = ...
return x == nil, x == true, x == 1, x ~= 1, x == "s", 1 == x, nan == nan, zero == negative, negative == zero
]]
    local zeroResults = assert(run(source, { optimizationLevel = 0 }))
    local oneResults = assert(run(source, { optimizationLevel = 1 }))
    for index = 1, 9 do
        assert(zeroResults[index] == oneResults[index], "a comparison differs at index " .. index)
    end
    assert(oneResults[1] == true and oneResults[2] == false, "the nil and boolean comparisons are wrong")
    assert(oneResults[3] == false and oneResults[4] == true, "the numeric comparisons are wrong")
    assert(oneResults[5] == false and oneResults[6] == false, "the string comparison is wrong")
    assert(oneResults[7] == false, "NaN matched NaN")
    assert(oneResults[8] == true and oneResults[9] == true, "negative zero did not match zero")
end

-- Templates and folds change no values or first error lines.
do
    local source = [[
local t = { a = 1, b = "s", c = true }
local out = {}
for key in pairs(t) do out[#out + 1] = key end
table.sort(out)
return t.a, t.b, t.c, table.concat(out, ","), "a" .. "b", 1 + 2, not nil
]]
    local zero, one = runBoth(source)
    for index = 1, zero.n do
        assert(zero[index] == one[index], "O0 and O1 disagree at index " .. index)
    end
    local pairSource = [[
local t = { a = 1, b = 2, c = 3, d = 4 }
local out = {}
for key in pairs(t) do out[#out + 1] = key end
return table.concat(out, ",")
]]
    assert(
        assert(run(pairSource, { optimizationLevel = 0 }))[1] == assert(run(pairSource, { optimizationLevel = 1 }))[1],
        "a template materialised in a different key order"
    )
    local errorSource = "local t = { a = 1 }\nreturn t.a.b"
    local zeroError = select(2, run(errorSource, { optimizationLevel = 0 }))
    local oneError = select(2, run(errorSource, { optimizationLevel = 1 }))
    assert(zeroError ~= nil and oneError ~= nil, "the erroring script succeeded")
    assert(zeroError == oneError, "first error lines differ:\n" .. tostring(zeroError) .. "\n" .. tostring(oneError))
end

-- Compiling the same source twice at O1 is byte-identical.
local twiceSource = [[
local m = math
math_replacement = nil
local total = m.max(1, 2, 3)
local template = { a = 1, b = "s", c = true }
local values = {}
for i = 1, 4 do values[i] = template.a + i end
return total, math.pi, pcall(function() return m.abs(-1) end), print, template, values, 1 + 2, "a" .. "b"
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
    local zero, one = runBoth(source)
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
    local zero, one = runBoth(source)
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

-- Locals: constant locals are redundant, live ones reuse registers, and debug ranges stay valid.
local function mainOp(source: string, name: string): any?
    return findIn(compileMain(source), name)
end

do
    local proto = compileMain("local x = 1\nreturn x", { debugLevel = 2 })
    assert(#(proto.debugLocals or {}) == 0, "a redundant local kept its debug entry")
    local baseline = compileMain("local x = 1\nreturn x", { debugLevel = 2, optimizationLevel = 0 })
    assert(#(baseline.debugLocals or {}) == 1, "O0 dropped a local")
end
do
    local proto = compileMain("local a = ...\nlocal b = a\nreturn b", { debugLevel = 2 })
    local registers = {}
    for _, entry in ipairs(proto.debugLocals or {}) do
        registers[entry.name] = entry.reg
    end
    assert(registers.a ~= nil and registers.a == registers.b, "a 1-1 local declaration did not reuse its register")
    for _, entry in ipairs(proto.debugLocals or {}) do
        assert(entry.startpc <= entry.endpc and entry.endpc <= #proto.code, "a reused local range is out of bounds")
    end
end
do
    -- Each local dies before the next declaration, so 300 of them fit in a handful of registers.
    local lines = { "local total = 0" }
    for index = 1, 300 do
        lines[#lines + 1] = "local a" .. index .. " = ..."
        lines[#lines + 1] = "total += a" .. index .. " or " .. index
    end
    lines[#lines + 1] = "return total"
    local source = table.concat(lines, "\n")
    local proto = compileMain(source)
    assert(proto.maxStack <= 8, "sequential locals kept their registers")
    assert(assert(run(source, { optimizationLevel = 1 }))[1] == 45150, "reused registers changed a value")
end
do
    -- Extra initializers are side effects, so the declaration may not be dropped.
    local results = assert(
        run("local calls = 0\nlocal function bump() calls += 1 return 2 end\nlocal a = 1, bump()\nreturn a, calls")
    )
    assert(results[1] == 1 and results[2] == 1, "a redundant-local check dropped an initializer")
    assert(assert(run("local x = 1\nx = 2\nreturn x"))[1] == 2, "a written local was eliminated")
end

-- Closures: identical immutable closures share, capture order stays first-use order, and looping captures stay distinct.
do
    local source = "local function make()\nreturn function() return 1 end\nend\nreturn make() == make()"
    assert(assert(run(source, { optimizationLevel = 0 }))[1] == false, "O0 shared closures")
    assert(assert(run(source, { optimizationLevel = 1 }))[1] == true, "identical closures were not shared")
    assert(mainOp(source, "DUPCLOSURE") ~= nil, "a shareable closure did not use DUPCLOSURE")
end
do
    local source = [[
local t = setmetatable({}, {})
local function make() return function() return t end end
local first, second = make(), make()
return first == second, first() == t
]]
    local zero, one = runBoth(source)
    assert(zero[1] == false and one[1] == true, "an immutable table capture did not share")
    assert(one[2] == true, "the shared closure lost its captured value")
end
do
    local source =
        "local s = setfenv\nlocal function make() return function() return 1 end end\nreturn make() == make()"
    assert(assert(run(source, { optimizationLevel = 1 }))[1] == false, "setfenv did not disable closure sharing")
end
do
    local source = [[
local fs = {}
for i = 1, 3 do fs[i] = function() return i end end
return fs[1] == fs[2], fs[1](), fs[2](), fs[3]()
]]
    local zero, one = runBoth(source)
    for index = 1, 4 do
        assert(zero[index] == one[index], "a loop capture differs at index " .. index)
    end
    assert(one[1] == false and one[2] == 1 and one[3] == 2 and one[4] == 3, "a per-iteration capture was wrong")
end
do
    -- The recursive local function captures itself by value, so its target must hold the closure before the capture.
    local source = "local function fact(n)\nif n <= 1 then return 1 end\nreturn n * fact(n - 1)\nend\nreturn fact(5)"
    assert(assert(run(source, { optimizationLevel = 0 }))[1] == 120, "recursion failed at O0")
    assert(assert(run(source, { optimizationLevel = 1 }))[1] == 120, "recursion failed at O1")
end
do
    -- Two sibling upvalues may pass through the same nested function without blocking each other's sharing check.
    local source = [[
local function make()
    local function leaf() return 1 end
    local a = function() return leaf end
    local b = function() return leaf end
    return function() return a, b end
end
return make() == make()
]]
    assert(assert(run(source, { optimizationLevel = 0 }))[1] == false, "O0 shared a diamond closure")
    assert(assert(run(source, { optimizationLevel = 1 }))[1] == true, "a diamond closure was not shared")
end
do
    -- A shared closure keeps its parent's upvalue cell, so a write after the inner closure was built is visible.
    local source = [[
local w
local function f(x)
    return function(y)
        return function(z) return w + x + y + z end
    end
end
local g = f(10)
w = 1.345
return g(20)(30), 60 + w
]]
    local zero, one = runBoth(source)
    assert(zero[1] == zero[2], "the multi-level capture failed at O0")
    assert(one[1] == one[2], "the multi-level capture lost a later write")
end
do
    -- A captured local can reuse a register freed before the loop, and the loop must still close it every iteration.
    local source = [[
local dead = ...
local fs = {}
for i = 1, 3 do
    local n = 0
    fs[i] = function() n += 1 return n end
    n = i
end
return fs[1](), fs[2](), fs[3]()
]]
    local zero, one = runBoth(source)
    for index = 1, 3 do
        assert(zero[index] == one[index], "a per-iteration cell leaked at index " .. index)
    end
    assert(one[1] == 2 and one[2] == 3 and one[3] == 4, "a per-iteration cell closed with the wrong value")
end
do
    -- Arguments are never released early, so their debug range covers the whole function.
    local module = compileModule(
        "local function outer(a)\n    local b = a + 1\n    return b\nend\nreturn outer(1)",
        { debugLevel = 2 }
    )
    local outer = nil
    for _, candidate in ipairs(module.protos) do
        if candidate.debugName == "outer" then
            outer = candidate
        end
    end
    assert(outer ~= nil, "the outer proto is missing")
    for _, entry in ipairs(outer.debugLocals or {}) do
        if entry.name == "a" then
            assert(entry.endpc == #outer.code, "an argument range ended before its function did")
        end
    end
end
do
    -- Statements on one line still release their locals before the next statement.
    local proto = compileMain("local a = ... print(a) local b = ... print(b)", { debugLevel = 2 })
    local registers = {}
    for _, entry in ipairs(proto.debugLocals or {}) do
        registers[entry.name] = entry.reg
    end
    assert(registers.a ~= nil and registers.a == registers.b, "same-line statements kept both locals in registers")
end

-- Iteration: pairs/ipairs take the fast prep forms only when the builtin is provably the default global.
do
    local prep = mainOp("local t = {}\nfor i, v in ipairs(t) do end", "FORGPREP_INEXT")
    assert(prep ~= nil, "ipairs did not use FORGPREP_INEXT")
    local loop = mainOp("local t = {}\nfor i, v in ipairs(t) do end", "FORGLOOP")
    assert(loop ~= nil and loop.aux >= 2 ^ 31, "the ipairs loop lost its aux flag")
end
assert(mainOp("local t = {}\nfor k, v in pairs(t) do end", "FORGPREP_NEXT") ~= nil, "pairs did not use FORGPREP_NEXT")
assert(
    mainOp("local t = {}\nfor k in pairs(t) do end", "FORGPREP_NEXT") ~= nil,
    "a one-variable pairs loop used no fast prep"
)
assert(
    mainOp("local t = {}\nfor k, v, z in pairs(t) do end", "FORGPREP") ~= nil,
    "a three-variable loop used a fast prep"
)
assert(
    mainOp("local ipairs = function(t) return next, t end\nlocal t = {}\nfor i, v in ipairs(t) do end", "FORGPREP")
        ~= nil,
    "a shadowed ipairs used a fast prep"
)
assert(
    mainOp("pairs = nil\nlocal t = {}\nfor k in pairs(t) do end", "FORGPREP") ~= nil,
    "a written pairs used a fast prep"
)
assert(mainOp("local t = {}\nfor k, v in next, t do end", "FORGPREP_NEXT") ~= nil, "the next form used no fast prep")
assert(
    mainOp("local j = getfenv\nlocal t = {}\nfor k, v in next, t do end", "FORGPREP") ~= nil,
    "getfenv did not disable the next form"
)
do
    local source = [[
local t = { a = 1, b = 2, c = 3 }
for k in pairs(t) do t[k] = nil end
local cleared = next(t) == nil
local u = { 10, 20, 30 }
local seen = {}
for i, v in ipairs(u) do
    seen[#seen + 1] = i .. ":" .. v
    if i == 1 then u[2] = 99 end
end
return cleared, table.concat(seen, ",")
]]
    local zero, one = runBoth(source)
    assert(zero[1] == true and one[1] == true, "clearing entries during pairs failed")
    assert(zero[2] == one[2], "iteration differs: " .. tostring(zero[2]) .. " vs " .. tostring(one[2]))
end
do
    -- A capability keeps the environment safe, so the fast prep must still verify the generator it was handed.
    local empty = function()
        return function() end
    end
    for _, name in ipairs({ "pairs", "ipairs" }) do
        local state = newState()
        local script = assert(
            state:createScript(
                "local t = { a = 1 }\nlocal count = 0\nfor k in " .. name .. "(t) do count += 1 end\nreturn count",
                { chunkName = "=case", capabilities = { [name] = empty } }
            )
        )
        local results = table.pack(script:run())
        assert(results[1] == true and results[2] == 0, "a capability-shadowed " .. name .. " was fast-iterated")
    end
end

-- Local and closure rewrites leave tracebacks on the same lines.
do
    local source = [[
local function level3() error("boom") end
local function level2() level3() end
local function level1() level2() end
local ok, trace = xpcall(level1, function(value) return debug.traceback(tostring(value), 2) end)
return tostring(ok), trace
]]
    local zero, one = runBoth(source)
    assert(zero[1] == "false", "the traceback script succeeded")
    assert(zero[2] == one[2], "tracebacks differ:\n" .. tostring(zero[2]) .. "\n" .. tostring(one[2]))
end

-- Locals, closures and loops still compile twice to the same bytes.
do
    local source = [[
local t = { 1, 2, 3 }
local total = 0
for i, v in ipairs(t) do total += v + i end
for k in pairs(t) do total += 0 end
local function make(value) return function() return value end end
local f = make(total)
return f(), make(2)(), total
]]
    assert(Luae.compile(source) == Luae.compile(source), "two O1 compilations differ")
end

-- O2 folds builtin calls with constant arguments and the math constants, and stops at the fenv guard.
local O2 = { optimizationLevel = 2 }
local function mainOpAt(source: string, name: string, level: number): any?
    return findIn(compileMain(source, { optimizationLevel = level }), name)
end
local function countMainAt(source: string, name: string, level: number): number
    local count = 0
    for _, instruction in ipairs(instructions(compileMain(source, { optimizationLevel = level }))) do
        if instruction.name == name then
            count += 1
        end
    end
    return count
end

assert(countMainAt("return math.abs(-2)", "FASTCALL1", 2) == 0, "O2 did not fold a foldable builtin")
assert(countMainAt("return math.abs(-2)", "FASTCALL1", 1) == 1, "O1 folded a builtin call")
do
    local instruction = mainOpAt("return math.abs(-2)", "LOADN", 2)
    assert(instruction ~= nil and instruction.d == 2, "the folded builtin value is wrong")
end
assert(countMainAt("return math.max(1, 2, 3)", "FASTCALL3", 2) == 0, "a variadic math fold kept its call")
assert(countMainAt("return bit32.band(7, 3)", "FASTCALL2K", 2) == 0, "a bit32 fold kept its call")
assert(countMainAt("return string.sub('abcd', 2, 3)", "FASTCALL3", 2) == 0, "a string fold kept its call")
assert(countMainAt("return type(1)", "FASTCALL1", 2) == 0, "type did not fold")
assert(countMainAt("return math.frexp(1)", "FASTCALL1", 2) == 1, "a non-foldable builtin was folded")
assert(countMainAt("return math.pi", "GETIMPORT", 2) == 0, "a math constant was not folded")
assert(countMainAt("return math.round(0.49999999999999994)", "FASTCALL1", 2) == 0, "round did not fold")
do
    local results = assert(run("return math.round(0.49999999999999994), math.round(-0.5), 1 / math.round(-0.0)", O2))
    assert(results[1] == 0 and results[2] == -1 and results[3] == -math.huge, "the folded round differs")
end
do
    local source = "local g = getfenv\nreturn math.pi, math.abs(-2)"
    assert(countMainAt(source, "GETIMPORT", 2) == 3, "a fenv use did not disable builtin folding")
end
assert(countMainAt("local m = math\nm.abs = print\nreturn m.abs(-2)", "FASTCALL1", 2) == 0, "a written alias folded")

-- O2 inlines non-vararg, non-method calls, keeps extra arguments' effects, and compiles in order.
assert(countMainAt("local function f(a) return a + 1 end return f(2)", "CALL", 2) == 0, "O2 did not inline a call")
assert(countMainAt("local function f(a) return a + 1 end return f(2)", "CALL", 1) == 1, "O1 inlined a call")
assert(countMainAt("return (function() return 1 end)()", "CALL", 2) == 0, "an IIFE was not inlined")
assert(
    countMainAt("local t = { f = function() return 7 end }\nreturn t.f()", "CALL", 2) == 0,
    "a constant-table callee was not inlined"
)
assert(
    countMainAt("local function f(...) return ... end\nreturn f(1)", "CALL", 2) == 1,
    "a vararg function was inlined"
)
do
    local source = [[
local log = {}
local function mark(value) log[#log + 1] = value return value end
local function one(a) return a end
return one(mark("a"), mark("b"), mark("c")), table.concat(log, "")
]]
    local results = assert(run(source, O2))
    assert(results[1] == "a" and results[2] == "abc", "extra arguments were not evaluated in order")
end
do
    local source = "local function f(a, b) return a, b end\nlocal x, y = f(1, 2)\nreturn x, y"
    local results = assert(run(source, O2))
    assert(results[1] == 1 and results[2] == 2, "an inlined multiple return lost a value")
end
do
    local source = "local function f(a) return a end\nreturn f(1, 2)"
    assert(assert(run(source, O2))[1] == 1, "missing parameters changed the result")
end
do
    local source = "local function f(a) return 9 end\nreturn f(...)"
    assert(assert(run(source, O2))[1] == 9, "a vararg argument changed the result")
end
do
    local source = [[
local function inner()
    error("boom")
end
local function outer()
    inner()
end
local ok, trace = xpcall(outer, function(value) return debug.traceback(tostring(value), 1) end)
return trace
]]
    local o1 = assert(run(source, { optimizationLevel = 1 }))
    local o2 = assert(run(source, O2))
    assert(o1[1]:find("function inner", 1, true) ~= nil, "O1 lost the callee frame")
    assert(o2[1]:find("function inner", 1, true) == nil, "O2 kept an inlined callee frame")
    assert(o2[1]:find("case:2", 1, true) ~= nil, "the inlined body lost its callee line")
end
do
    local source = "local function fact(n) if n <= 1 then return 1 end return n * fact(n - 1) end return fact(5)"
    assert(assert(run(source, O2))[1] == 120, "recursive inlining changed a result")
end

-- O2 unrolls constant numeric loops within the cap, and rejects a written variable.
assert(
    mainOpAt("local total = 0\nfor i = 1, 3 do total += i end\nreturn total", "FORNPREP", 2) == nil,
    "a small constant loop was not unrolled"
)
assert(
    mainOpAt("local total = 0\nfor i = 1, 3 do total += i end\nreturn total", "FORNPREP", 1) ~= nil,
    "O1 unrolled a loop"
)
assert(
    mainOpAt("for i = 1, 26 do local x = i end\nreturn 1", "FORNPREP", 2) ~= nil,
    "a loop over the trip cap was unrolled"
)
assert(
    mainOpAt("for i = 1, 3 do i = 2 end\nreturn 1", "FORNPREP", 2) ~= nil,
    "a loop with a written variable was unrolled"
)
do
    local results = assert(run("for i = 2, 1 do error('boom') end\nreturn 1", O2))
    assert(results[1] == 1, "a zero-trip loop compiled its body")
end
do
    local source = [[
local total = 0
for i = 1, 5 do
    if i == 3 then continue end
    if i == 5 then break end
    total = total * 10 + i
end
return total
]]
    assert(assert(run(source, O2))[1] == 124, "unrolled break or continue changed the result")
end
do
    local source = [[
local fs = {}
for i = 1, 3 do fs[i] = function() return i end end
return fs[1](), fs[2](), fs[3]()
]]
    local results = assert(run(source, O2))
    assert(results[1] == 1 and results[2] == 2 and results[3] == 3, "an unrolled loop capture was shared")
end
do
    local source = "local out\nfor i = -0.0, -0.0 do out = 1 / i end\nreturn out"
    assert(assert(run(source, O2))[1] == -math.huge, "unrolling lost negative zero")
end
do
    local source = "local total = 0\nfor i = 3, 1, -1 do total = total * 10 + i end\nreturn total"
    assert(assert(run(source, O2))[1] == 321, "a negative-step loop changed its values")
end

-- A function without a terminating return stays multret, so a tail call to it does not become one nil.
do
    local source = [[
local function empty() end
local function tail() return empty() end
return select("#", tail())
]]
    assert(assert(run(source, { optimizationLevel = 1 }))[1] == 0, "O1 changed the empty return count")
    assert(assert(run(source, O2))[1] == 0, "O2 turned an empty return into one value")
end
do
    local source = "return math.log(9.9, 2)"
    local one = assert(run(source, { optimizationLevel = 1 }))
    local two = assert(run(source, O2))
    assert(one[1] == two[1], "the base-two log fold differs from the runtime")
end
assert(countMainAt("return math.max(5)", "FASTCALL1", 2) == 0, "single-argument max did not fold")
assert(countMainAt("return math.min(5)", "FASTCALL1", 2) == 0, "single-argument min did not fold")

-- The O2 lane keeps O1 values and first error lines for the same source, and compiles twice to the same bytes.
do
    local source = [[
local function add(a, b) return a + b end
local function bump(value) return value + 1 end
local total = 0
for i = 1, 4 do total = add(total, bump(i)) end
local ok, message = pcall(function() return add(total, nil) end)
return total, tostring(ok), message
]]
    local one = assert(run(source, { optimizationLevel = 1 }))
    local two = assert(run(source, O2))
    for index = 1, one.n do
        assert(one[index] == two[index], "O1 and O2 disagree at index " .. index)
    end
end
do
    local source = [[
local function f(a, b)
    local out = 0
    for i = 1, 3 do out += a * i + b end
    return out
end
return f(2, 3)
]]
    assert(Luae.compile(source, O2) == Luae.compile(source, O2), "two O2 compilations differ")
end

print("optimizer: ok")
