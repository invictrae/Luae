local fs = require("@lune/fs")
local process = require("@lune/process")

local CLI = "src/cli.luau"
local DIRECTORY = "build/cli-test"
local PROGRAM = DIRECTORY .. "/program.luau"
local DEFAULT_OUTPUT = DIRECTORY .. "/compiled.luau.luac"
local CUSTOM_OUTPUT = DIRECTORY .. "/custom.luac"
local MISSING_OUTPUT = DIRECTORY .. "/syntax.luac"

if not fs.isDir(DIRECTORY) then
    fs.writeDir(DIRECTORY)
end

local function remove(path: string)
    if fs.isFile(path) then
        fs.removeFile(path)
    end
end

local function cli(arguments: { string }): any
    local params = { "run", CLI }
    for _, argument in arguments do
        params[#params + 1] = argument
    end
    return process.exec("lune", params)
end

-- write via process.create, since process.exec can lose a piped stdin payload
local function repl(input: string): any
    local child = process.create("lune", { "run", CLI, "repl" })
    child.stdin:write(input)
    child.stdin:close()
    local stdout = child.stdout:readToEnd()
    local stderr = child.stderr:readToEnd()
    local status = child:status()
    return { code = status.code, stdout = stdout, stderr = stderr }
end

local function runModuleChunk(chunk: string): string
    local hex = (chunk:gsub(".", function(byte)
        return string.format("%02x", string.byte(byte))
    end))
    local result = process.exec("lune", { "run", "tests/unit/helpers/load-module-chunk.luau", hex })
    assert(result.ok, string.format("module chunk failed with exit code %d:\n%s", result.code, result.stderr))
    return result.stdout
end

fs.writeFile(PROGRAM, "local first, second = ...\nprint(first, second)\nprint(arg)\n")
fs.writeFile(DIRECTORY .. "/error.luau", 'error("boom")\n')
fs.writeFile(DIRECTORY .. "/syntax.luau", "return )\n")
fs.writeFile(DIRECTORY .. "/compiled.luau", 'print("compiled")\n')
fs.writeFile(DIRECTORY .. "/levels.luau", "local value = 1 + 2\nprint(value)\n")

-- help prints to stdout and exits cleanly
local help = cli({ "--help" })
assert(help.code == 0, "help did not exit 0")
assert(help.stderr == "", "help wrote to stderr")
for _, name in { "run", "compile", "repl", "Exit codes" } do
    assert(help.stdout:find(name, 1, true) ~= nil, "help does not mention " .. name)
end

local shortHelp = cli({ "-h" })
assert(shortHelp.code == 0 and shortHelp.stdout == help.stdout, "-h did not match --help")

-- usage errors exit 2 and print usage to stderr
local function assertUsage(result: any, label: string)
    assert(result.code == 2, label .. " did not exit 2")
    assert(result.stdout == "", label .. " wrote to stdout")
    assert(result.stderr:find("Usage:", 1, true) ~= nil, label .. " printed no usage text")
end

assertUsage(cli({ "run" }), "run without a file")
assertUsage(cli({ "run", "-Q", PROGRAM }), "an unknown option")
assertUsage(cli({ "run", "-O3", PROGRAM }), "an out-of-range level")
assertUsage(cli({ "compile" }), "compile without a file")
assertUsage(cli({ "compile", PROGRAM, "-o" }), "compile without an output path")
assertUsage(cli({ "repl", "extra" }), "repl with an argument")
assertUsage(cli({ "bogus" }), "an unknown command")

-- run forwards args as varargs, creates no arg table, and accepts -O/-g before the file
local ran = cli({ "run", PROGRAM, "one", "two" })
assert(ran.code == 0, "run failed: " .. ran.stderr)
assert(ran.stdout == "one\ttwo\nnil\n", string.format("run stdout was %q", ran.stdout))
local leveled = cli({ "run", "-O0", "-g0", PROGRAM, "x", "y" })
assert(leveled.code == 0, "run with levels failed: " .. leveled.stderr)
assert(leveled.stdout == "x\ty\nnil\n", string.format("leveled run stdout was %q", leveled.stdout))

-- chunk name uses the @path form, and errors exit 1
local runtimeError = cli({ "run", DIRECTORY .. "/error.luau" })
assert(runtimeError.code == 1, "a runtime error did not exit 1")
assert(runtimeError.stdout == "", "a runtime error wrote to stdout")
assert(runtimeError.stderr:find(DIRECTORY .. "/error.luau:1: boom", 1, true) ~= nil, runtimeError.stderr)
local syntaxError = cli({ "run", DIRECTORY .. "/syntax.luau" })
assert(syntaxError.code == 1, "a compile error did not exit 1")
assert(syntaxError.stderr:find(DIRECTORY .. "/syntax.luau:1:", 1, true) ~= nil, syntaxError.stderr)
local unreadable = cli({ "run", DIRECTORY .. "/missing.luau" })
assert(unreadable.code == 1, "a missing path did not exit 1")

-- compile writes <input>.luac by default (never stdout) and respects -o
remove(DEFAULT_OUTPUT)
local compiled = cli({ "compile", DIRECTORY .. "/compiled.luau" })
assert(compiled.code == 0, "compile failed: " .. compiled.stderr)
assert(compiled.stdout == "", "compile wrote to stdout")
assert(fs.isFile(DEFAULT_OUTPUT), "compile did not write the default output")
local chunk = fs.readFile(DEFAULT_OUTPUT)
assert(chunk:byte(1) == 14 and chunk:byte(2) == 3, "the output is not a v14 module chunk")
assert(runModuleChunk(chunk):gsub("%s+$", "") == "compiled", "the compiled chunk did not run")

remove(CUSTOM_OUTPUT)
local custom = cli({ "compile", "-g0", DIRECTORY .. "/compiled.luau", "-o", CUSTOM_OUTPUT })
assert(custom.code == 0, "compile -o failed: " .. custom.stderr)
assert(custom.stdout == "", "compile -o wrote to stdout")
assert(fs.isFile(CUSTOM_OUTPUT), "compile did not write the -o path")
assert(fs.readFile(CUSTOM_OUTPUT) ~= chunk, "-g0 produced the same chunk as the default")

local zero = cli({ "compile", "-O0", DIRECTORY .. "/levels.luau", "-o", DIRECTORY .. "/o0.luac" })
local two = cli({ "compile", "-O2", DIRECTORY .. "/levels.luau", "-o", DIRECTORY .. "/o2.luac" })
assert(zero.code == 0 and two.code == 0, "compile with -O failed")
assert(fs.readFile(DIRECTORY .. "/o0.luac") ~= fs.readFile(DIRECTORY .. "/o2.luac"), "-O did not reach the compiler")

-- compile errors exit 1 and leave no output file behind
remove(MISSING_OUTPUT)
local failed = cli({ "compile", DIRECTORY .. "/syntax.luau", "-o", MISSING_OUTPUT })
assert(failed.code == 1, "a compile error did not exit 1")
assert(failed.stdout == "", "a compile error wrote to stdout")
assert(not fs.isFile(MISSING_OUTPUT), "a compile error wrote an output file")

-- repl reuses one environment, echoes results via print, and sets the chunk name to =stdin
local replResult = repl('x = 1\nx + 1\n"done"\nprint("hi")\nerror("oops")\n')
assert(replResult.code == 0, "repl did not exit 0")
assert(replResult.stdout:sub(1, 10) == "2\ndone\nhi\n", string.format("repl output was %q", replResult.stdout))
assert(replResult.stdout:find("stdin:1: oops", 1, true) ~= nil, "repl did not use the =stdin chunk name")

local empty = repl("return\nnil\n")
assert(empty.code == 0, "repl with empty results did not exit 0")
assert(empty.stdout == "nil\n", string.format("repl echoed an empty result: %q", empty.stdout))
