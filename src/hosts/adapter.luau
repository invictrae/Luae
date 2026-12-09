local adapter = {}

local REQUIRED = {
    { "raw", { "get", "set", "len", "next", "create", "freeze", "isfrozen", "clear", "clone" } },
    { "string", { "byte", "char", "sub", "len", "rep", "lower", "upper", "reverse", "find" } },
    { "number", { "tonumber", "tostring" } },
    { "format", { "format" } },
    {
        "bit",
        {
            "band",
            "bor",
            "bxor",
            "bnot",
            "lshift",
            "rshift",
            "lrotate",
            "rrotate",
            "byteswap",
        },
    },
    {
        "math",
        {
            "abs",
            "acos",
            "asin",
            "atan",
            "atan2",
            "ceil",
            "clamp",
            "cos",
            "cosh",
            "deg",
            "exp",
            "floor",
            "fmod",
            "frexp",
            "huge",
            "ldexp",
            "log",
            "log10",
            "max",
            "min",
            "modf",
            "noise",
            "pi",
            "pow",
            "rad",
            "round",
            "sign",
            "sin",
            "sinh",
            "sqrt",
            "tan",
            "tanh",
        },
    },
    { "os", { "clock", "date", "time", "difftime" } },
    {
        "buffer",
        {
            "create",
            "fromstring",
            "tostring",
            "len",
            "copy",
            "fill",
            "readf32",
            "readf64",
            "readi8",
            "readi16",
            "readi32",
            "readstring",
            "readu8",
            "readu16",
            "readu32",
            "writef32",
            "writef64",
            "writei8",
            "writei16",
            "writei32",
            "writestring",
            "writeu8",
            "writeu16",
            "writeu32",
            "readbits",
            "writebits",
        },
    },
    {
        "vector",
        {
            "create",
            "magnitude",
            "normalize",
            "cross",
            "dot",
            "angle",
            "floor",
            "ceil",
            "abs",
            "sign",
            "clamp",
            "max",
            "min",
            "lerp",
            "zero",
            "one",
            "component",
            "add",
            "sub",
            "mul",
            "div",
            "idiv",
            "unm",
        },
    },
    { "gc", { "count" } },
    { "identity", { "newproxy" } },
    { "output", { "write" } },
    { "thread", { "create", "resume", "yield", "status", "running" } },
    { "meta", { "setmetatable", "getmetatable" } },
}

function adapter.validate(record: any): any
    if type(record) ~= "table" then
        error("luae: host adapter must be a table, got " .. type(record), 0)
    end
    for _, group in ipairs(REQUIRED) do
        local name = group[1]
        local value = record[name]
        if value == nil then
            error("luae: host adapter is missing " .. name, 0)
        end
        if type(value) ~= "table" then
            error(string.format("luae: host adapter group %s must be a table, got %s", name, type(value)), 0)
        end
        for _, member in ipairs(group[2]) do
            if value[member] == nil then
                error(string.format("luae: host adapter is missing %s.%s", name, member), 0)
            end
        end
    end
    return record
end

return adapter
