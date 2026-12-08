local fs = require("@lune/fs")
local process = require("@lune/process")

local version = require("../../src/version")

local lib = {}

lib.pin = version.luau.commit
lib.tag = version.luau.version
lib.remote = "https://github.com/luau-lang/luau.git"
lib.defaultUpstream = "build/upstream-" .. lib.tag
lib.tested = "CMake 4.4.4, Ninja 1.13.2, MinGW g++ 16.2.0 / MSVC 2022"

function lib.trim(text: string): string
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

function lib.firstLine(text: string): string?
    for line in text:gmatch("[^\r\n]+") do
        if lib.trim(line) ~= "" then
            return lib.trim(line)
        end
    end
    return nil
end

function lib.fail(message: string): never
    print("oracle: " .. message)
    process.exit(1)
end

function lib.exec(program: string, params: { string }?, options: any?): any?
    local ok, result = pcall(process.exec, program, params or {}, options or {})
    if not ok then
        return nil
    end
    return result
end

function lib.head(upstream: string): string?
    if not fs.isDir(upstream) then
        return nil
    end
    local result = lib.exec("git", { "rev-parse", "HEAD" }, { cwd = upstream })
    if result == nil or not result.ok then
        return nil
    end
    return lib.trim(result.stdout)
end

function lib.modified(upstream: string): string?
    local result = lib.exec("git", { "status", "--porcelain", "--untracked-files=no" }, { cwd = upstream })
    if result == nil or not result.ok then
        return nil
    end
    return lib.trim(result.stdout)
end

function lib.parent(path: string): string?
    return path:match("^(.*)[/\\][^/\\]+$")
end

function lib.pinPath(upstream: string): string
    return upstream .. "/build-oracle/pin.txt"
end

function lib.binaryPath(upstream: string): string
    local suffix = if process.os == "windows" then ".exe" else ""
    return upstream .. "/build-oracle/Luau.Conformance" .. suffix
end

function lib.readPin(path: string): { [string]: string }?
    if not fs.isFile(path) then
        return nil
    end
    local fields = {}
    for line in fs.readFile(path):gmatch("[^\r\n]+") do
        local key, value = line:match("^(%w+)=(.*)$")
        if key ~= nil then
            fields[key] = value
        end
    end
    return fields
end

local function parts(text: string): { number }?
    local numbers = {}
    for digits in text:gmatch("%d+") do
        table.insert(numbers, tonumber(digits) :: number)
    end
    if #numbers == 0 then
        return nil
    end
    return numbers
end

function lib.versionAtLeast(actual: string, minimum: string): boolean
    local left = parts(actual)
    local right = parts(minimum)
    if left == nil or right == nil then
        return false
    end
    for index = 1, math.max(#left, #right) do
        local a = left[index] or 0
        local b = right[index] or 0
        if a ~= b then
            return a > b
        end
    end
    return true
end

return lib
