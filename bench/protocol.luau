-- the one-line records passed between the runner, case child and level child
local protocol = {}

function protocol.oneLine(text: any): string
    return (tostring(text):gsub("[\r\n\t]+", " "))
end

function protocol.parseBench(text: string): any?
    for line in text:gmatch("[^\r\n]+") do
        local median, min, max, checksum = line:match("^BENCH%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)$")
        if median ~= nil then
            return { median = median, min = min, max = max, checksum = checksum }
        end
    end
    return nil
end

return protocol
