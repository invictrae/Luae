-- Lune resolves an init.luau's relative requires from the directory above it.
local compiler = require("./src/compiler")
local state = require("./src/vm/state")

local function compile(source: any, options: any): (string?, string?)
    return compiler.compile(source, options)
end

return {
    compile = compile,
    createState = state.createState,
}
