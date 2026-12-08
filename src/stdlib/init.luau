local stdlib = {}

function stdlib.create(adapter: any): { [string]: any }
    local function printCallback(...: any)
        local count = select("#", ...)
        local parts = table.create(count)
        for index = 1, count do
            parts[index] = tostring(select(index, ...))
        end
        adapter.output.write(table.concat(parts, "\t") .. "\n")
    end

    local function selectCallback(index: any, ...: any): ...any
        if type(index) == "string" and index:sub(1, 1) == "#" then
            return select("#", ...)
        end
        local number = tonumber(index)
        if number == nil then
            error("invalid argument #1 to 'select' (number expected, got " .. type(index) .. ")", 0)
        end
        local truncated = if number >= 0 then math.floor(number) else -math.floor(-number)
        local count = select("#", ...) + 1
        local i = truncated
        if i < 0 then
            i = count + i
        elseif i > count then
            i = count
        end
        if i < 1 then
            error("invalid argument #1 to 'select' (index out of range)", 0)
        end
        return select(i + 1, index, ...)
    end

    return {
        print = printCallback,
        select = selectCallback,
    }
end

return stdlib
