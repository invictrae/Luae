local fs = require("@lune/fs")
local process = require("@lune/process")

local SELF = "tests/checks/private-references.luau"

-- built from fragments so this file doesn't trip the tracked-content hook itself
local TRACKER = "." .. "scratch"
local AGENTS = "AGENTS" .. ".md"
local GLOSSARY = "GLOSSARY" .. ".md"
local DOCS = "do" .. "cs/"
local TICKET = "[Tt][Ii][Cc][Kk][Ee][Tt]%s+%d"
local ADR = "[Aa][Dd][Rr]%s*%-?%s*%d"

local RULES = {
    { label = "tracker path", value = TRACKER, plain = true },
    { label = "ticket number", value = TICKET, plain = false },
    { label = "ADR number", value = ADR, plain = false },
    { label = "excluded doc name", value = AGENTS, plain = true },
    { label = "excluded doc name", value = GLOSSARY, plain = true },
    { label = "excluded doc path", value = DOCS, plain = true },
}

local offenders: { string } = {}

local function scanFile(path: string): ()
    local lineNumber = 0
    for line in fs.readFile(path):gmatch("[^\r\n]*") do
        lineNumber += 1
        for _, rule in RULES do
            local found = if rule.plain then string.find(line, rule.value, 1, true) else string.find(line, rule.value)
            if found ~= nil then
                table.insert(offenders, string.format("%s:%d: private reference (%s)", path, lineNumber, rule.label))
                break
            end
        end
    end
end

local function scan(directory: string): ()
    for _, entry in fs.readDir(directory) do
        local path = directory .. "/" .. entry
        if fs.isDir(path) then
            scan(path)
        elseif fs.isFile(path) and path ~= SELF then
            scanFile(path)
        end
    end
end

scan("src")
scan("tests")
scan("bench")

if #offenders > 0 then
    table.sort(offenders)
    for _, offender in offenders do
        print("private-references: " .. offender)
    end
    process.exit(1)
else
    print("private-references: ok")
end
