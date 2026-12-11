local diagnostic = require("../../src/compiler/diagnostic")

local ok, value = pcall(diagnostic.raise, 3, "boom")
assert(not ok, "raise did not throw")
assert(type(value) == "table", "raise did not throw a table")
assert(tostring(value) == "luae: boom", "the debug prefix is wrong: " .. tostring(value))
assert(diagnostic.locate("script", value) == "script:3: boom", "the located message is wrong")

assert(diagnostic.locate("script", "plain") == nil, "a plain string was located")
assert(diagnostic.locate("script", { line = 3, message = "boom" }) == nil, "a foreign table was located")

print("diagnostic: ok")
