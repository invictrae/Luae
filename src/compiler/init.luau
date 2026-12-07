-- Lune resolves an init.luau's relative requires from the directory above it.
local codegen = require("./compiler/codegen")
local lexer = require("./compiler/lexer")
local parser = require("./compiler/parser")

local compiler = {}

local function integerOption(options: any, name: string, default: number): number
    local value = options[name]
    if value == nil then
        return default
    end
    if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 2 then
        error(string.format("luae: %s must be an integer from 0 to 2, got %s", name, tostring(value)), 0)
    end
    return value
end

local function validateOptions(options: any): { optimizationLevel: number, debugLevel: number }
    if options == nil then
        return {
            optimizationLevel = 1,
            debugLevel = 1,
        }
    end
    if type(options) ~= "table" then
        error("luae: options must be a table", 0)
    end
    return {
        optimizationLevel = integerOption(options, "optimizationLevel", 1),
        debugLevel = integerOption(options, "debugLevel", 1),
    }
end

local function withLocation(line: number, message: string): string
    return string.format("script:%d: %s", line, message)
end

function compiler.compile(source: any, options: any): (string?, string?)
    if type(source) ~= "string" then
        error("luae: source must be a string", 0)
    end
    local settings = validateOptions(options)

    local tokens, lexError = lexer.lex(source)
    if tokens == nil then
        return nil, withLocation(lexError.line, lexError.message)
    end

    local tree, parseError = parser.parse(tokens)
    if tree == nil then
        return nil, withLocation(parseError.line, parseError.message)
    end

    local ok, chunk = pcall(codegen.compile, tree, settings)
    if not ok then
        local reason = tostring(chunk):gsub("^luae: ", "")
        return nil, withLocation(tree.line, reason)
    end
    return chunk
end

return compiler
