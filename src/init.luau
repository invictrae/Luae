-- Lune resolves an init.luau's relative requires from one directory up
local compiler = require("./src/compiler")

return {
    compile = compiler.compile,
}
