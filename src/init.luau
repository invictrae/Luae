-- Lune resolves an init.luau's relative requires from the directory above it.
local compiler = require("./src/compiler")

return {
    compile = compiler.compile,
}
