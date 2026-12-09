local errors = require("../../src/errors")

local function pin(actual: string, expected: string, label: string)
    assert(actual == expected, string.format("%s: expected %q, got %q", label, expected, actual))
end

-- short source formatting
pin(errors.shortSource("=case"), "case", "equals source")
pin(errors.shortSource("=" .. string.rep("n", 300)), string.rep("n", 255), "long equals source")
pin(errors.shortSource("@dir/file.luau"), "dir/file.luau", "path source")
pin(errors.shortSource("@" .. string.rep("p", 300)), "..." .. string.rep("p", 252), "long path source")
pin(errors.shortSource("source text\nmore text"), '[string "source text..."]', "source text with a newline")
pin(errors.shortSource("\nmore text"), '[string "..."]', "source text starting with a newline")
pin(errors.shortSource(string.rep("s", 241)), '[string "' .. string.rep("s", 241) .. '"]', "source text at the limit")
pin(errors.shortSource(string.rep("s", 300)), '[string "' .. string.rep("s", 241) .. '..."]', "long source text")

-- truncating the body
pin(errors.truncate(string.rep("a", 511)), string.rep("a", 511), "exact body")
pin(errors.truncate(string.rep("a", 600)), string.rep("a", 511), "long body")
pin(errors.located("case", 3, "boom"), "case:3: boom", "located body")

-- runtime error messages
pin(
    errors.arithmetic("add", "nil", "number"),
    "attempt to perform arithmetic (add) on nil and number",
    "mixed arithmetic"
)
pin(
    errors.arithmetic("add", "string", "string"),
    "attempt to perform arithmetic (add) on string",
    "same-type arithmetic"
)
pin(errors.negate("boolean"), "attempt to perform arithmetic (unm) on boolean", "unary minus")
pin(errors.compare("nil", "<", "number"), "attempt to compare nil < number", "less than")
pin(errors.compare("string", "<=", "number"), "attempt to compare string <= number", "less or equal")
pin(errors.index("table", "foo"), "attempt to index table with 'foo'", "short string key")
pin(errors.index("table", string.rep("k", 65)), "attempt to index table with string", "long string key")
pin(errors.index("userdata", 1), "attempt to index userdata with number", "number key")
pin(errors.call("nil"), "attempt to call a nil value", "call error")
pin(errors.missingMethod("foo", "table"), "attempt to call missing method 'foo' of table", "missing method")
pin(errors.length("number"), "attempt to get length of a number value", "length error")
pin(errors.concatenate("table", "string"), "attempt to concatenate table with string", "concatenate error")
pin(
    errors.forValue("initial value", "string"),
    "invalid 'for' initial value (number expected, got string)",
    "for initial"
)
pin(errors.forValue("limit", "string"), "invalid 'for' limit (number expected, got string)", "for limit")
pin(errors.forValue("step", "string"), "invalid 'for' step (number expected, got string)", "for step")
pin(errors.tableIndexNil(), "table index is nil", "nil key")
pin(errors.tableIndexNaN(), "table index is NaN", "NaN key")
pin(errors.readonlyTable(), "attempt to modify a readonly table", "readonly table")
pin(errors.cannotChangeEnvironment(), "'setfenv' cannot change environment of given object", "setfenv target")
pin(errors.stackOverflow(), "stack overflow", "stack overflow")
pin(errors.errorInErrorHandling(), "error in error handling", "error in error handling")

-- library error messages
pin(errors.missingArgument(1), "missing argument #1", "missing argument")
pin(
    errors.missingArgumentExpected(1, "select", "number"),
    "missing argument #1 to 'select' (number expected)",
    "expected argument"
)
pin(
    errors.invalidArgument(1, "select", "index out of range"),
    "invalid argument #1 to 'select' (index out of range)",
    "argument detail"
)
pin(
    errors.invalidArgumentType(2, "xpcall", "function", "boolean"),
    "invalid argument #2 to 'xpcall' (function expected, got boolean)",
    "argument type"
)
pin(errors.assertionFailed(), "assertion failed!", "assertion failed")

-- host traceback formatting
local function frame(source: string, line: number, name: string?): any
    return { source = source, line = line, name = name }
end

pin(
    errors.hostTraceback({
        frame("case", 4, nil),
        frame("case", 3, "outer"),
        frame("case", 1, "inner"),
        frame("[C]", -1, "error"),
    }),
    "[C] function error\ncase:1 function inner\ncase:3 function outer\ncase:4\n",
    "traceback frames"
)
pin(
    errors.hostTraceback({ frame("case", 0, nil), frame("[C]", -1, nil) }),
    "[C]\ncase\n",
    "traceback without lines or names"
)

local compacted = { frame("case", 1, nil) }
for index = 2, 26 do
    compacted[index] = frame("case", 1, "f")
end
compacted[27] = frame("[C]", -1, "error")
local compactedExpected = "[C] function error\n"
    .. string.rep("case:1 function f\n", 9)
    .. "... (+7 frames)\n"
    .. string.rep("case:1 function f\n", 9)
    .. "case:1\n"
pin(errors.hostTraceback(compacted), compactedExpected, "compacted traceback")

local longFrames = table.create(30)
for index = 1, 30 do
    longFrames[index] = frame(string.rep("x", 255), 1, nil)
end
local longTraceback = errors.hostTraceback(longFrames)
assert(#longTraceback == 4095, "the traceback budget is " .. tostring(#longTraceback))

print("errors: ok")
