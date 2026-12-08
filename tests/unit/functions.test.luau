local Luae = require("../../src")
local lune = require("../../src/hosts/lune")

local function newAdapter(): (any, { string })
    local lines = {}
    local adapter = table.clone(lune)
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    return adapter, lines
end

local function scriptFor(source: string, capabilities: any?): any
    local adapter = newAdapter()
    local state = Luae.createState(adapter)
    local script, message = state:createScript(source, { chunkName = "=case", capabilities = capabilities })
    assert(script ~= nil, tostring(message))
    return script
end

local function expectOutput(source: string, expected: string, label: string?, capabilities: any?)
    local adapter, lines = newAdapter()
    local state = Luae.createState(adapter)
    local script, message = state:createScript(source, { chunkName = "=case", capabilities = capabilities })
    assert(script ~= nil, tostring(message))
    local ok, value = script:run()
    assert(ok == true, string.format("%s: %s", label or source, tostring(value)))
    local text = table.concat(lines)
    assert(text == expected, string.format("%s: expected %q, got %q", label or source, expected, text))
end

local function expectError(source: string, expected: string, label: string?, capabilities: any?)
    local adapter, lines = newAdapter()
    local state = Luae.createState(adapter)
    local script, message = state:createScript(source, { chunkName = "=case", capabilities = capabilities })
    if script == nil then
        assert(
            message == expected,
            string.format("%s: expected %q, got compile error %q", label or source, expected, tostring(message))
        )
        return
    end
    local ok, value = script:run()
    assert(ok == false, string.format("%s: expected an error, got %q", label or source, tostring(table.concat(lines))))
    assert(value == expected, string.format("%s: expected %q, got %q", label or source, expected, tostring(value)))
end

expectOutput("local function add(a, b) return a + b end\nprint(add(2, 3), add(-1, 1))", "5\t0\n", "direct calls")
expectOutput("local function f(a, b, c) print(a, b, c) end\nf(1, 2)", "1\t2\tnil\n", "missing arguments are nil")
expectOutput(
    "local log = {}\n"
        .. "local function mark(value) log[#log + 1] = value return value end\n"
        .. "local function join(a, b, c) print(a, b, c) end\n"
        .. 'join(mark("a"), mark("b"), mark("c"))\n'
        .. "print(log[1], log[2], log[3])",
    "a\tb\tc\na\tb\tc\n",
    "arguments evaluate left to right"
)

expectOutput(
    "local t = { value = 10 }\n"
        .. "function t:add(amount) self.value += amount return self end\n"
        .. "function t.get(self) return self.value end\n"
        .. "print(t:add(1):add(2):add(3).value, t:get(), t.value)",
    "16\t16\t16\n",
    "method chains"
)
expectOutput(
    "local function fact(n) if n == 0 then return 1 end return n * fact(n - 1) end\nprint(fact(6))",
    "720\n",
    "local function recursion"
)
expectOutput(
    "local even, odd\n"
        .. "function even(n) if n == 0 then return true end return odd(n - 1) end\n"
        .. "function odd(n) if n == 0 then return false end return even(n - 1) end\n"
        .. "print(even(10), odd(10), even(11), odd(11))",
    "true\tfalse\tfalse\ttrue\n",
    "mutual recursion"
)
expectOutput(
    "local function deep(n) if n > 0 then return deep(n - 1) else return 101 end end\nprint(deep(10000))",
    "101\n",
    "a deep tail-call chain"
)

expectOutput(
    "local fs = {}\nfor i = 1, 3 do fs[i] = function() return i end end\nprint(fs[1](), fs[2](), fs[3]())",
    "1\t2\t3\n",
    "a loop variable is captured per iteration"
)
expectOutput(
    "local a, b\n"
        .. "do local x = 10 a = function() x += 1 return x end b = function() return x end end\n"
        .. "print(a(), b(), a(), b())",
    "11\t11\t12\t12\n",
    "closures share one upvalue cell after the scope exits"
)
expectOutput(
    "local function outer() local x = 0 return function() return function() x += 1 return x end end end\n"
        .. "local inner = outer()()\nprint(inner(), inner())",
    "1\t2\n",
    "an upvalue passes through an intermediate closure"
)

do
    local script = scriptFor("local x = 0\nreturn function() x += 1 return x end")
    local ok, first, second = script:run()
    assert(ok == true and type(first) == "function", "the script did not return a closure")
    assert(first() == 1, "the returned closure did not capture its cell")
    assert(first() == 2, "the returned closure lost its cell")
    assert(second == nil, "unexpected extra results")
end

do
    local script = scriptFor("return function(a, b) return a + b end")
    local ok, value = script:run()
    assert(ok == true and type(value) == "function", "the script did not return a function")
    local sum = value(20, 22)
    assert(sum == 42, "the returned closure did not add its arguments")
end

expectOutput(
    "local function f(a, ...) return a, select('#', ...), ... end\nprint(f(1, 2, nil, 4))",
    "1\t3\t2\tnil\t4\n",
    "varargs materialise at the call"
)
expectOutput(
    "local function f(...) return select('#', ...), ... end\n" .. "print(f())\nprint(f(1))\nprint(f(1, nil, 3))",
    "0\n1\t1\n3\t1\tnil\t3\n",
    "varargs of every length"
)
expectOutput(
    "local function pass(...) return ... end\nprint(pass(1, 2, 3))",
    "1\t2\t3\n",
    "varargs propagate through a return"
)
expectOutput(
    "local function f(...)\n  local a, b = ...\n  return a, b\nend\nprint(f(1, 2))",
    "1\t2\n",
    "a fixed vararg read uses the frame's last register"
)
expectOutput(
    "local function f(...) return {...} end\nlocal t = f(1, 2, 3)\nprint(#t, t[1], t[2], t[3])",
    "3\t1\t2\t3\n",
    "varargs fill a constructor tail"
)
expectError(
    "local function bad() return ... end",
    "case:1: Cannot use '...' outside of a vararg function",
    "a non-vararg function reading varargs"
)

do
    local script = scriptFor("return select('#', ...), ...")
    local ok, count, first, second = script:run(1, nil, 3)
    assert(ok == true, tostring(count))
    assert(count == 3, "the main chunk vararg count is wrong: " .. tostring(count))
    assert(first == 1 and second == nil, "the main chunk varargs are wrong")
    local ok2, third = script:run()
    assert(ok2 == true and third == 0, "a main chunk call without arguments is wrong")

    local fixed = scriptFor("local a, b = ...\nreturn a, b")
    local ok3, a, b = fixed:run(7, 8)
    assert(ok3 == true and a == 7 and b == 8, "a fixed read of main chunk varargs is wrong")
end

expectOutput(
    "local function f() return 1, 2, 3 end\n"
        .. "local a = f()\n"
        .. "local b, c = f()\n"
        .. "local d, e = 10, f()\n"
        .. "print(a, b, c, d, e)",
    "1\t1\t2\t10\t1\n",
    "multiple returns truncate in assignment"
)
expectOutput(
    "local function f() return 1, 2, 3 end\n"
        .. "local a, b = 0, f()\n"
        .. "print(a, b)\n"
        .. "local c, d, e = f(), 10\n"
        .. "print(c, d, e)",
    "0\t1\n1\t10\tnil\n",
    "multiple returns propagate through assignment lists"
)
expectOutput(
    "local function f() return 1, 2, 3 end\n"
        .. "print(f())\n"
        .. "print(10, f())\n"
        .. "print(10, (f()))\n"
        .. "print((f()))",
    "1\t2\t3\n10\t1\t2\t3\n10\t1\n1\n",
    "call arguments adjust results"
)
expectOutput(
    "local function f() return 1, 2, 3 end\n"
        .. "local a = {f()}\n"
        .. "local b = {0, f()}\n"
        .. "local c = {[1] = 9, f()}\n"
        .. "print(#a, a[1], a[2], a[3])\n"
        .. "print(#b, b[1], b[2], b[3], b[4])\n"
        .. "print(c[1], c[2], c[3], c[4])",
    "3\t1\t2\t3\n4\t0\t1\t2\t3\n1\t2\t3\tnil\n",
    "a constructor tail expands multiple returns"
)
expectOutput(
    'local t = {}\nt[(function() return "k" end)()] = 1\nprint(t.k)',
    "1\n",
    "a function expression in an assignment target"
)
expectError(
    "repeat\n"
        .. "  local n = 1\n"
        .. "  if n == 1 then continue end\n"
        .. "  local y = 2\n"
        .. "until (function() return y end)() == 2",
    "case:5: Local y used in the repeat..until condition is undefined because continue statement on line 3 jumps over it",
    "a closure in the repeat condition still reads the declared local"
)
expectOutput(
    "local function f() return 1, 2 end\n"
        .. "local function g(a, b, c, d) print(a, b, c, d) end\n"
        .. "g(0, f())\n"
        .. "g(f(), 9)",
    "0\t1\t2\tnil\n1\t9\tnil\tnil\n",
    "argument lists expand the last call only"
)

expectOutput(
    "local out = {}\n"
        .. "local i = 0\n"
        .. "while i < 6 do\n"
        .. "  i += 1\n"
        .. "  local x = i\n"
        .. "  if i == 2 then continue end\n"
        .. "  if i == 5 then break end\n"
        .. "  out[i] = function() return x end\n"
        .. "end\n"
        .. "print(out[1](), out[3](), out[4](), out[2])",
    "1\t3\t4\tnil\n",
    "continue and break close captured locals"
)
expectOutput(
    "local function make() local value = 7 return function() return value end end\nprint(make()())",
    "7\n",
    "return closes captured locals"
)
expectOutput(
    "local function make(x) return function(y) x += y return x end end\n"
        .. "local add = make(10)\nprint(add(1), add(2))",
    "11\t13\n",
    "a captured parameter keeps its cell"
)

expectOutput(
    'print(select(3, "a", "b", "c"), select(-1, "a", "b", "c"))\n'
        .. 'print(select("3.5", 10, 20, 30, 40), select(-3, 10, 20, 30))\n'
        .. 'print(select("#"), select("#", 1, nil, 3), select("#x", 1))',
    "c\tc\n30\t10\t20\t30\n0\t3\t1\n",
    "select forms"
)
expectError("print(select(0))", "case:1: invalid argument #1 to 'select' (index out of range)", "select zero index")
expectError(
    'print(select("x"))',
    "case:1: invalid argument #1 to 'select' (number expected, got string)",
    "select non-number"
)

expectError(
    "local t = {}\nt:missing()",
    "case:2: attempt to call missing method 'missing' of table",
    "a missing method"
)
expectError("local t = { value = 42 }\nt:value()", "case:2: attempt to call a number value", "a non-function method")
expectError("local x = 1\nx()", "case:2: attempt to call a number value", "a non-function call")

do
    local calls = {}
    local capabilities = {
        record = function(value: string)
            calls[#calls + 1] = value
        end,
    }
    expectOutput(
        'record("one")\nlocal function f() record("two") end\nf()\nrecord("three")',
        "",
        "capabilities are callable",
        capabilities
    )
    assert(#calls == 3 and calls[1] == "one" and calls[2] == "two" and calls[3] == "three", "call order changed")
end

print("functions: ok")
