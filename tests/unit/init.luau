local fs = require("@lune/fs")
local process = require("@lune/process")

local DIRECTORY = "tests/unit"
local SUFFIX = ".test.luau"
local EXTENSION = ".luau"

local entries = fs.readDir(DIRECTORY)
table.sort(entries)

local count = 0
local failures = 0
for _, entry in entries do
    if entry:sub(-#SUFFIX) == SUFFIX then
        count += 1
        -- An init.luau's requiring context is the directory above it, so the require names unit/ first.
        local ok, failure = pcall(require, "./unit/" .. entry:sub(1, -#EXTENSION - 1))
        if ok then
            print("ok   " .. entry)
        else
            failures += 1
            print("FAIL " .. entry .. ": " .. tostring(failure))
        end
    end
end

print(string.format("%d test file(s), %d failure(s)", count, failures))
if failures > 0 then
    process.exit(1)
end
