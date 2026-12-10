local fs = require("@lune/fs")
local process = require("@lune/process")
local stdio = require("@lune/stdio")

local Luae = require("../src")
local lune = require("./hosts/lune")

local USAGE = table.concat({
    "Usage: lune run src/cli.luau <command> [options] [file] [args...]",
    "",
    "Commands:",
    "  run [-O<n>] [-g<n>] <file> [args...]        run a file, passing args as chunk varargs",
    "  compile [-O<n>] [-g<n>] <file> [-o <out>]   compile a file to a .luac module chunk",
    "  repl [-O<n>] [-g<n>]                        run lines from standard input",
    "",
    "Options:",
    "  -O<n>        optimization level 0-2 (default 1)",
    "  -g<n>        debug level 0-2 (default 1)",
    "  -h, --help   show this help",
    "",
    "Exit codes: 0 success, 1 compile or runtime error, 2 usage error.",
}, "\n")

local function help(): never
    print(USAGE)
    process.exit(0)
end

local function usageError(message: string): never
    stdio.ewrite(message .. "\n\n" .. USAGE .. "\n")
    process.exit(2)
end

local function readSource(path: string): string
    local ok, source = pcall(fs.readFile, path)
    if not ok then
        stdio.ewrite("Error opening " .. path .. "\n")
        process.exit(1)
    end
    return source
end

-- Scans the -O/-g options that precede the file and returns the compile settings and the file index.
local function parseLevels(
    arguments: { string },
    index: number
): ({ optimizationLevel: number, debugLevel: number }, number)
    local optimizationLevel = 1
    local debugLevel = 1
    while arguments[index] ~= nil do
        local argument = arguments[index]
        if argument == "-h" or argument == "--help" then
            help()
        end
        local name, digit = argument:match("^%-([Og])(%d)$")
        if name ~= nil then
            local level = tonumber(digit) :: number
            if level > 2 then
                usageError("luae: " .. argument .. " is not a level from 0 to 2")
            end
            if name == "O" then
                optimizationLevel = level
            else
                debugLevel = level
            end
            index += 1
        elseif argument:sub(1, 1) == "-" then
            usageError("luae: unknown option '" .. argument .. "'")
        else
            break
        end
    end
    return { optimizationLevel = optimizationLevel, debugLevel = debugLevel }, index
end

local function runCommand(arguments: { string }): number
    local levels, index = parseLevels(arguments, 2)
    local path = arguments[index]
    if path == nil then
        usageError("luae: run needs a file")
    end
    local source = readSource(path)
    local state = Luae.createState(lune, levels)
    local script, message = state:createScript(source, { chunkName = "@" .. path })
    if script == nil then
        stdio.ewrite(message .. "\n")
        return 1
    end
    local args = { n = #arguments - index }
    for position = index + 1, #arguments do
        args[position - index] = arguments[position]
    end
    local ok, value, traceback = script:run(table.unpack(args, 1, args.n))
    if ok then
        return 0
    end
    stdio.ewrite(tostring(value) .. "\nstacktrace:\n" .. (traceback or ""))
    return 1
end

local function compileCommand(arguments: { string }): number
    local levels, index = parseLevels(arguments, 2)
    local path = arguments[index]
    if path == nil then
        usageError("luae: compile needs a file")
    end
    local output = nil
    index += 1
    while arguments[index] ~= nil do
        local argument = arguments[index]
        if argument == "-o" then
            output = arguments[index + 1]
            if output == nil then
                usageError("luae: -o needs an output path")
            end
            index += 2
        elseif argument == "-h" or argument == "--help" then
            help()
        else
            usageError("luae: unexpected argument '" .. argument .. "'")
        end
    end
    local source = readSource(path)
    local chunk, message = Luae.compile(source, levels)
    if chunk == nil then
        stdio.ewrite(message .. "\n")
        return 1
    end
    local target = output or (path .. ".luac")
    local ok = pcall(fs.writeFile, target, chunk)
    if not ok then
        stdio.ewrite("Error writing " .. target .. "\n")
        return 1
    end
    return 0
end

local function replCommand(arguments: { string }): number
    local levels, index = parseLevels(arguments, 2)
    if arguments[index] ~= nil then
        usageError("luae: unexpected argument '" .. arguments[index] .. "'")
    end
    local state = Luae.createState(lune, levels)
    local environment = nil

    local function execute(source: string): (any?, string?, string?)
        local options = { chunkName = "=stdin" }
        if environment ~= nil then
            options.environment = environment
        end
        local script, message = state:createScript(source, options)
        if script == nil then
            return nil, message
        end
        environment = script.environment
        local results = table.pack(script:run())
        if not results[1] then
            return nil, tostring(results[2]), results[3]
        end
        return results
    end

    local function echo(results: any)
        local values = { n = results.n - 1 }
        for position = 2, results.n do
            values[position - 1] = results[position]
        end
        -- The echo runs in the sandbox so it calls the environment's own print, not a host copy.
        pcall(function()
            local script = state:createScript("return print(...)", { chunkName = "=stdin", environment = environment })
            script:run(table.unpack(values, 1, values.n))
        end)
    end

    while true do
        local line = stdio.readLine()
        if line == nil or line == "" then
            break
        end
        line = line:gsub("[\r\n]+$", "")
        local results, message, traceback = execute("return " .. line)
        if results == nil then
            results, message, traceback = execute(line)
        end
        if results == nil then
            if traceback ~= nil and traceback ~= "" then
                stdio.write(message .. "\nstack backtrace:\n" .. traceback)
            else
                stdio.write(message .. "\n")
            end
        elseif results.n > 1 then
            echo(results)
        end
    end
    return 0
end

local command = process.args[1]
if command == nil then
    usageError("luae: missing command")
elseif command == "-h" or command == "--help" then
    help()
elseif command == "run" then
    process.exit(runCommand(process.args))
elseif command == "compile" then
    process.exit(compileCommand(process.args))
elseif command == "repl" then
    process.exit(replCommand(process.args))
else
    usageError("luae: unknown command '" .. command .. "'")
end
