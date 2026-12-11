-- The compiler's failure value: a source line and a raw message, located once at the pipeline boundary.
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

-- A foreign table with a line field is not a diagnostic, so the caller can re-raise it as a compiler defect.
function diagnostic.locate(shortSource: string, value: any): string?
    if type(value) ~= "table" or getmetatable(value) ~= METATABLE then
        return nil
    end
    return string.format("%s:%d: %s", shortSource, value.line, value.message)
end

return diagnostic
