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

    return {
        print = printCallback,
    }
end

return stdlib
