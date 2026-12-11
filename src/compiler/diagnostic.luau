-- compiler failure value: a source line plus raw message, located once at the pipeline boundary
local diagnostic = {}

export type Diagnostic = {
    line: number,
    message: string,
}

local METATABLE = {
    __tostring = function(self: Diagnostic): string
        return "luae: " .. self.message
    end,
}

function diagnostic.raise(line: number, message: string): never
    error(setmetatable({ line = line, message = message }, METATABLE), 0)
end

-- a foreign table with a line field isn't one of ours, so let the caller re-raise it as a compiler defect
function diagnostic.locate(shortSource: string, value: any): string?
    if type(value) ~= "table" or getmetatable(value) ~= METATABLE then
        return nil
    end
    return string.format("%s:%d: %s", shortSource, value.line, value.message)
end

return diagnostic
