local luau = require("@lune/luau")
local process = require("@lune/process")

local hex = process.args[1]
if hex == nil then
    error("usage: lune run tests/unit/helpers/load-module-chunk.luau <hex>")
end

local bytes = {}
for index = 1, #hex, 2 do
    local byte = tonumber(hex:sub(index, index + 1), 16)
    if byte == nil then
        error("invalid hex module chunk")
    end
    bytes[#bytes + 1] = string.char(byte)
end

local chunk = luau.load(table.concat(bytes))
chunk()
