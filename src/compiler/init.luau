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

function compiler.validateOptions(options: any): { optimizationLevel: number, debugLevel: number }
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

local function headerLevel(comments: { any }, fallback: number): number
    local level = fallback
    for _, comment in ipairs(comments) do
        if comment.header and comment.content:sub(1, 9) == "optimize " then
            local text = comment.content:sub(10)
            local digits = text:match("^%s*[+-]?%d+")
            local value = if digits ~= nil then tonumber(digits) or 0 else 0
            level = math.max(0, math.min(2, value))
        end
    end
    return level
end

local function withLocation(shortSource: string, line: number, message: string): string
    return string.format("%s:%d: %s", shortSource, line, message)
end

function compiler.compile(source: any, options: any, shortSource: any): (string?, string?)
    if type(source) ~= "string" then
        error("luae: source must be a string", 0)
    end
    if shortSource ~= nil and type(shortSource) ~= "string" then
        error("luae: source name must be a string, got " .. type(shortSource), 0)
    end
    local name = shortSource or "script"
    local settings = compiler.validateOptions(options)

    local lexed, tokens, lexError, hotComments = pcall(lexer.lex, source)
    if not lexed then
        if type(tokens) == "table" and tokens.line ~= nil then
            return nil, withLocation(name, tokens.line, tokens.message)
        end
        error(tokens, 0)
    end
    if tokens == nil then
        return nil, withLocation(name, lexError.line, lexError.message)
    end

    local settings = compiler.validateOptions(options)
    settings.optimizationLevel = headerLevel(hotComments or {}, settings.optimizationLevel)

    local parsed, tree = pcall(parser.parse, tokens)
    if not parsed then
        if type(tree) == "table" and tree.line ~= nil then
            return nil, withLocation(name, tree.line, tree.message)
        end
        error(tree, 0)
    end

    local ok, chunk = pcall(codegen.compile, tree, settings)
    if not ok then
        if type(chunk) == "table" and chunk.line ~= nil then
            return nil, withLocation(name, chunk.line, chunk.message)
        end
        local reason = tostring(chunk):gsub("^luae: ", "")
        return nil, withLocation(name, tree.line, reason)
    end
    return chunk
end

return compiler
