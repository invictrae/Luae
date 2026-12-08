local errors = {}

function errors.shortSource(source: string): string
    local first = source:sub(1, 1)
    if first == "=" then
        local value = source:sub(2)
        if #value > 255 then
            value = value:sub(1, 255)
        end
        return value
    elseif first == "@" then
        local value = source:sub(2)
        if #value <= 255 then
            return value
        end
        return "..." .. value:sub(-252)
    end
    local newline = source:find("[\r\n]")
    local head = if newline then source:sub(1, newline - 1) else source
    if #head > 241 then
        head = head:sub(1, 241) .. "..."
    end
    return '[string "' .. head .. '"]'
end

return errors
