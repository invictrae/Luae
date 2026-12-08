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

local function newCapabilities(): (any, () -> (number, number, any))
    local calls = 0
    local indexes = 0
    local data = { 10, 20 }
    local object = { x = 1 }
    local frozen = table.freeze({ x = 1 })
    local capabilities = {
        data = data,
        object = object,
        frozen = frozen,
        bump = function()
            calls += 1
        end,
        hit = function(): number
            calls += 1
            return calls
        end,
        limit = function(): number
            calls += 1
            return 3
        end,
        nextIndex = function(): number
            indexes += 1
            return indexes
        end,
        stepValue = function(): number
            calls += 1
            return 1
        end,
    }
    return capabilities, function(): (number, number, any)
        return calls, indexes, data
    end
end

local function run(source: string, capabilities: any?): (string?, string?, string?)
    local adapter, lines = newAdapter()
    local state = Luae.createState(adapter)
    local script, message = state:createScript(source, { chunkName = "=case", capabilities = capabilities })
    if script == nil then
        return nil, message, nil
    end
    local ok, value, traceback = script:run()
    if not ok then
        return nil, value, traceback
    end
    return table.concat(lines), nil, nil
end

local function expect(source: string, expected: string, label: string?, capabilities: any?)
    local text, message = run(source, capabilities)
    assert(text ~= nil, string.format("%s: %s", label or source, tostring(message)))
    assert(text == expected, string.format("%s: expected %q, got %q", label or source, expected, text))
end

local function expectError(source: string, expected: string, capabilities: any?, label: string?)
    local text, message = run(source, capabilities)
    assert(text == nil, string.format("%s: expected an error, got %q", label or source, tostring(text)))
    assert(message == expected, string.format("%s: expected %q, got %q", label or source, expected, tostring(message)))
end

expect('print(nil, true, false, 42, 1.5, "hi")', "nil\ttrue\tfalse\t42\t1.5\thi\n", "literal values")
expect('print("10" + 5, "5" // 2, "5" % 2, -"5")', "15\t2\t1\t-5\n", "arithmetic coercion")
expect(
    "print(7 // 2, -7 // 2, 7 // -2, -7 // -2, 7 % 2, -7 % 2, 7 % -2, -7 % -2)",
    "3\t-4\t-4\t3\t1\t1\t-1\t-1\n",
    "floor division and modulo signs"
)
expect("print(2 ^ -1, (-2) ^ 2, -2 ^ 2)", "0.5\t4\t-4\n", "power precedence")
expect(
    'print(1 < 2, "a" < "b", 1 == 1, 1 ~= "1", 1 <= 1, 2 > 1, 2 >= 3)',
    "true\ttrue\ttrue\ttrue\ttrue\ttrue\tfalse\n",
    "comparisons"
)
expect(
    "print(7 // 0, -7 // 0, 7 % 0, -7 % 0, 0 / 0, 0 / 0 == 0 / 0, -0)",
    "inf\t-inf\tnan\tnan\tnan\tfalse\t-0\n",
    "non-finite arithmetic"
)
expect("print(0x10, 0b101, 1_000, 9007199254740993)", "16\t5\t1000\t9007199254740992\n", "numeric literals")
expect('print("a" .. 1 .. 2, 1.0 .. "b")', "a12\t1b\n", "concatenation coercion")

expect(
    'print("x" and 1, nil and 1, false and 1, nil or 1, false or 2, 0 and 3, 0 or 4)',
    "1\tnil\tfalse\t1\t2\t3\t0\n",
    "and/or select operands"
)
expect("local a = nil\nlocal b = 5\nprint(a or b, a and b, b and a, b or a)", "5\tnil\tnil\t5\n", "and/or on locals")
expect("print(if nil then 1 else 2, if 1 then 2 else 3)", "2\t2\n", "if-expression values")
expect("print(if false then 1 elseif true then 2 else 3)", "2\n", "if-expression elseif")

do
    local caps, observe = newCapabilities()
    local adapter = table.clone(lune)
    local lines = {}
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    caps.count = function(): number
        return (select(1, observe()))
    end
    local state = Luae.createState(adapter)
    local script = assert(
        state:createScript(
            "print(if true then 1 else hit(), count())\nprint(false and hit(), count())\nprint(nil or hit(), count())",
            { chunkName = "=case", capabilities = caps }
        )
    )
    assert(script:run() == true, "the short-circuit script failed")
    assert(table.concat(lines) == "1\t0\nfalse\t0\n1\t1\n", table.concat(lines))
end

do
    local caps, observe = newCapabilities()
    local adapter = table.clone(lune)
    local lines = {}
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    caps.count = function(): number
        return (select(1, observe()))
    end
    local state = Luae.createState(adapter)
    local script = assert(
        state:createScript(
            "local a, b = 1, 2, hit()\nprint(a, b, count())",
            { chunkName = "=case", capabilities = caps }
        )
    )
    assert(script:run() == true, "the short-circuit script failed")
    assert(table.concat(lines) == "1\t2\t1\n", table.concat(lines))
end

expect("local a = 1\ndo local a = 2 print(a) end\nprint(a)", "2\n1\n", "block scope")
expect("local a = 1\nlocal a = a + 1\nprint(a)", "2\n", "shadowing initializer reads the outer local")
expect("local a, b, c = 1\nprint(a, b, c)", "1\tnil\tnil\n", "missing local values")
expect("local a, b = 1, 2\na, b = b, a\nprint(a, b)", "2\t1\n", "assignment list swap")
do
    local caps = newCapabilities()
    expect("local t = data\nt[1], t[2] = t[2], t[1]\nprint(t[1], t[2])", "20\t10\n", "index assignment list", caps)
end
expect("local a, b = 1, 2\na, b = b\nprint(a, b)", "2\tnil\n", "assignment fills missing values")
expect("local a = 1\na = a + 1, 99\nprint(a)", "2\n", "extra assignment values are discarded")
expect("local a = 1\nlocal b = a + 1\na = 5\nprint(a, b)", "5\t2\n", "locals keep their values")

expect("local x = 2\nx += 3\nx *= 2\nx -= 1\nx /= 2\nx //= 2\nx %= 2\nprint(x)", "0\n", "compound assignment operators")
expect('local s = "a"\ns ..= "b"\nprint(s)', "ab\n", "compound concatenation")
expect("g = 1\ng += 2\nprint(g)", "3\n", "global compound assignment")

do
    local caps, observe = newCapabilities()
    local adapter = table.clone(lune)
    local lines = {}
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    caps.count = function(): number
        local calls = select(1, observe())
        return calls
    end
    local state = Luae.createState(adapter)
    local script = assert(
        state:createScript(
            "data[nextIndex()] += 5\nobject.x *= 4\nprint(data[1], object.x, nextIndex())",
            { chunkName = "=case", capabilities = caps }
        )
    )
    assert(script:run() == true, "the short-circuit script failed")
    assert(table.concat(lines) == "15\t4\t2\n", table.concat(lines))
    local _, indexes = observe()
    assert(indexes == 2, "the compound assignment index was evaluated twice")
end

expect(
    'local a = 1\nif a == 1 then print("one") elseif a == 2 then print("two") else print("other") end\n'
        .. 'if a == 2 then print("two") elseif a == 1 then print("one") else print("other") end\n'
        .. 'if a == 3 then print("three") else print("else") end',
    "one\none\nelse\n",
    "if statement chains"
)
expect(
    'local n = 0\nfor i = 10, 1, -3 do n += i end\nprint(n)\nfor i = 1, 0 do print("never") end\nprint("after")',
    "22\nafter\n",
    "numeric for bounds"
)
expect("for i = 1, 3 do i = 10 print(i) end", "10\n10\n10\n", "loop variable assignment does not redirect the loop")
expect(
    "local n = 0\nfor i = 1, 3 do local x = i * 10 if i == 2 then continue end n += x end\nprint(n)",
    "40\n",
    "continue skips to the loop step"
)
expect("local i = 0\nwhile true do i += 1 if i > 3 then break end end\nprint(i)", "4\n", "break exits the loop")
expect("local n = 0\nrepeat local x = n n += 1 until x == 2\nprint(n)", "3\n", "repeat condition sees body locals")
expect(
    "local i = 0\nwhile i < 5 do i += 1 if i % 2 == 0 then continue end if i == 5 then break end print(i) end",
    "1\n3\n",
    "while continue and break"
)

do
    local caps, observe = newCapabilities()
    local adapter = table.clone(lune)
    local lines = {}
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    caps.count = function(): number
        return (select(1, observe()))
    end
    local state = Luae.createState(adapter)
    local script = assert(
        state:createScript(
            "for i = 1, limit() do bump() end\nprint(count())",
            { chunkName = "=case", capabilities = caps }
        )
    )
    assert(script:run() == true, "the short-circuit script failed")
    assert(table.concat(lines) == "4\n", table.concat(lines))
    local calls = observe()
    assert(calls == 4, "the numeric for limit was evaluated more than once")
end

do
    local caps, observe = newCapabilities()
    local adapter = table.clone(lune)
    local lines = {}
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    caps.count = function(): number
        return (select(1, observe()))
    end
    local state = Luae.createState(adapter)
    local script = assert(
        state:createScript(
            "local n = 0\nfor i = 1, 3, stepValue() do n += i end\nprint(n, count())",
            { chunkName = "=case", capabilities = caps }
        )
    )
    assert(script:run() == true, "the step-once script failed")
    assert(table.concat(lines) == "6\t1\n", table.concat(lines))
end

expect("for i = 1, 2 do end print(i)", "nil\n", "the loop variable is local to the loop")
expect(
    "local n = 0\nrepeat n += 1 if n == 2 then continue end until n == 3\nprint(n)",
    "3\n",
    "continue in repeat evaluates the condition"
)
expect("_G.value = 5\nprint(value)", "5\n", "the writable environment is _G")
expect("(print)(\"x\")", "x\n", "parenthesized callee")
expect(
    "print(1, 2, 3, 4, 5, 6, 7, 8, 9, 10)",
    "1\t2\t3\t4\t5\t6\t7\t8\t9\t10\n",
    "many call arguments"
)

expect(
    'print(2 + 3 * 4, (2 + 3) * 4, 2 ^ 3 ^ 2, 10 - 4 - 3, "a" .. "b" .. "c")',
    "14\t20\t512\t3\tabc\n",
    "operator precedence"
)
expect(
    "local total = 0\n" .. string.rep("total += 1\n", 100) .. "print(total)",
    "100\n",
    "statement temporaries are released"
)
expect("print(" .. table.concat(table.create(100, "1"), " + ") .. ")", "100\n", "expression temporaries are released")

expectError("print(1 + nil)", "case:1: attempt to perform arithmetic (add) on number and nil", nil, "arithmetic")
expectError("print(nil - 1)", "case:1: attempt to perform arithmetic (sub) on nil and number")

expectError('print(1 < "2")', "case:1: attempt to compare number < string")
expectError("print(nil < nil)", "case:1: attempt to compare nil < nil")
expectError("print(#1)", "case:1: attempt to get length of a number value")
expectError("print(1 .. nil)", "case:1: attempt to concatenate number with nil")
expectError('for i = "a", 2 do end', "case:1: invalid 'for' initial value (number expected, got string)")
expectError('for i = 1, "b" do end', "case:1: invalid 'for' limit (number expected, got string)")
expectError("local x\nfor i = 1, 2, x do end", "case:2: invalid 'for' step (number expected, got nil)")
expectError("local x\nprint(x.y)", "case:2: attempt to index nil with 'y'")
expectError("local x\nprint(x[1])", "case:2: attempt to index nil with number")
expectError("local x = 1\nx()", "case:2: attempt to call a number value")
expectError("local x = 1\nlocal y = nil\nprint(x + y)", "case:3: attempt to perform arithmetic (add) on number and nil")

do
    local caps = newCapabilities()
    expectError("data[nil] = 1", "case:1: table index is nil", caps, "nil table key")
    expectError("data[0 / 0] = 1", "case:1: table index is NaN", caps, "NaN table key")
    expectError("frozen.x = 1", "case:1: attempt to modify a readonly table", caps, "frozen table")
    expectError('local s = "s"\ns.x = 1', "case:2: attempt to index string with 'x'", caps, "string index write")
end

expectError('print("hello"', "case:1: Expected ')'")
expectError("hello world", "case:1: Incomplete statement: expected assignment or a function call")
expectError("break", "case:1: break statement must be inside a loop")
expectError("continue", "case:1: continue statement must be inside a loop")

do
    local adapter = table.clone(lune)
    local lines = {}
    adapter.output = {
        write = function(text: string)
            lines[#lines + 1] = text
        end,
    }
    local state = Luae.createState(adapter)
    local script = assert(state:createScript('return 1 + 2, "x"'))
    local ok, first, second = script:run()
    assert(ok == true, tostring(first))
    assert(first == 3 and second == "x", string.format("%s, %s", tostring(first), tostring(second)))
    assert(#lines == 0, "the returning script printed")
end

print("expressions: ok")
