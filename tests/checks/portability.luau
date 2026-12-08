local fs = require("@lune/fs")
local process = require("@lune/process")

local LUNE_REQUIRE = [[%f[%w_]require%s*[%(%[%s"']*@lune/]]
local HOST_DIRECTORY = "src/hosts/"
local CLI_ENTRY = "src/cli.luau"

local function isExempt(path: string): boolean
    return path:sub(1, #HOST_DIRECTORY) == HOST_DIRECTORY or path == CLI_ENTRY
end

local offenders: { string } = {}

local function scan(directory: string): ()
    for _, entry in fs.readDir(directory) do
        local path = directory .. "/" .. entry
        if fs.isDir(path) then
            scan(path)
        elseif fs.isFile(path) and not isExempt(path) then
            if fs.readFile(path):find(LUNE_REQUIRE) then
                table.insert(offenders, path)
            end
        end
    end
end

scan("src")

if #offenders > 0 then
    table.sort(offenders)
    for _, path in offenders do
        print("portability: " .. path .. " requires a Lune API outside src/hosts/ and src/cli.luau")
    end
    process.exit(1)
else
    print("portability: ok")
end
