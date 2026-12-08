local fs = require("@lune/fs")
local process = require("@lune/process")

local lib = require("./lib")

local CMAKE_MINIMUM = "3.25"

local function removeInstruction(upstream: string): string
    return string.format("remove %s and run `just oracle-fetch` again", upstream)
end

local function verifyHead(upstream: string): string
    local head = lib.head(upstream)
    if head == nil then
        lib.fail(
            string.format(
                "%s is missing or not a git checkout; run `just oracle-fetch --force` to replace it",
                upstream
            )
        )
    end
    if head ~= lib.pin then
        lib.fail(string.format("%s is at %s, expected %s; %s", upstream, head, lib.pin, removeInstruction(upstream)))
    end
    return head
end

local function verifyClean(upstream: string)
    local status = lib.modified(upstream)
    if status == nil then
        lib.fail(string.format("%s is not a git checkout; %s", upstream, removeInstruction(upstream)))
    end
    if status ~= "" then
        lib.fail(string.format("%s has modified tracked files:\n%s\n%s", upstream, status, removeInstruction(upstream)))
    end
end

local function fetch(upstream: string, force: boolean)
    if fs.isDir(upstream) then
        if not force and lib.head(upstream) == lib.pin then
            verifyClean(upstream)
            print(string.format("oracle-fetch: %s is at %s and clean", upstream, lib.pin))
            return
        end
        if not force then
            verifyHead(upstream)
        end
        fs.removeDir(upstream)
        print("oracle-fetch: removed " .. upstream)
    elseif fs.isFile(upstream) then
        lib.fail(upstream .. " is a file; remove it and run `just oracle-fetch` again")
    end

    local parent = lib.parent(upstream)
    if parent ~= nil and not fs.isDir(parent) then
        fs.writeDir(parent)
    end

    print(string.format("oracle-fetch: cloning tag %s into %s", lib.tag, upstream))
    local clone = lib.exec(
        "git",
        { "clone", "--depth", "1", "--branch", lib.tag, lib.remote, upstream },
        { stdio = "inherit" }
    )
    if clone == nil then
        lib.fail("git not found; install git and put it on PATH")
    end
    if not clone.ok then
        lib.fail(string.format("git clone failed with exit code %d", clone.code))
    end

    local head = verifyHead(upstream)
    verifyClean(upstream)
    print(string.format("oracle-fetch: %s is at tag %s (%s) and clean", upstream, lib.tag, head))
end

local function commandLine(program: string, params: { string }): string?
    local result = lib.exec(program, params)
    if result == nil then
        return nil
    end
    return lib.firstLine(result.stdout .. "\n" .. result.stderr)
end

local function toolVersion(name: string, program: string, minimum: string): string
    local line = commandLine(program, { "--version" })
    if line == nil then
        lib.fail(string.format("%s not found (need %s; tested: %s)", name, minimum, lib.tested))
    end
    local resolved = line:match("(%d+%.%d+%.%d+)")
    if resolved == nil then
        lib.fail(string.format("could not read the %s version from: %s", name, line))
    end
    return resolved
end

local function findCompiler(): (string?, string?)
    local candidates = {}
    if process.env.CXX ~= nil and process.env.CXX ~= "" then
        table.insert(candidates, process.env.CXX)
    end
    local names = { "g++", "c++", "clang++", "cl" }
    for index = 1, #names do
        table.insert(candidates, names[index])
    end
    for index = 1, #candidates do
        local candidate = candidates[index]
        local line = commandLine(candidate, { "--version" })
        if line ~= nil then
            return candidate, line
        end
    end
    return nil, nil
end

local function compilerLine(path: string): string?
    local name = (path:match("([^/\\]+)$") or path):lower()
    if name == "cl" or name == "cl.exe" then
        return commandLine(path, {})
    end
    return commandLine(path, { "--version" })
end

local function cacheValue(upstream: string, key: string): string?
    local cache = upstream .. "/build-oracle/CMakeCache.txt"
    if not fs.isFile(cache) then
        return nil
    end
    return fs.readFile(cache):match(key .. ":[A-Z]+=([^\r\n]+)")
end

local function compilerFamily(candidate: string, line: string): (string, string)
    local text = (candidate .. " " .. line):lower()
    if text:find("clang", 1, true) then
        return "clang", "5.0"
    end
    if text:find("microsoft", 1, true) then
        return "cl", "19.11"
    end
    return "g++", "7.0"
end

local function requireCompiler(candidate: string, line: string)
    local family, minimum = compilerFamily(candidate, line)
    local resolved = line:match("(%d+%.%d+%.%d+)") or line:match("(%d+%.%d+)")
    if resolved == nil then
        lib.fail(
            string.format("could not read the %s version from: %s (need C++17; tested: %s)", family, line, lib.tested)
        )
    end
    if not lib.versionAtLeast(resolved, minimum) then
        lib.fail(
            string.format(
                "%s %s is too old (need C++17: %s >= %s; tested: %s)",
                family,
                resolved,
                family,
                minimum,
                lib.tested
            )
        )
    end
end

local function build(upstream: string)
    verifyHead(upstream)
    verifyClean(upstream)

    local cmake = toolVersion("cmake", "cmake", "CMake >= " .. CMAKE_MINIMUM)
    if not lib.versionAtLeast(cmake, CMAKE_MINIMUM) then
        lib.fail(string.format("cmake %s is too old (need CMake >= %s; tested: %s)", cmake, CMAKE_MINIMUM, lib.tested))
    end
    local ninja = toolVersion("ninja", "ninja", "Ninja")
    local compiler, compilerDetected = findCompiler()
    if compilerDetected == nil then
        lib.fail(string.format("C++ compiler not found (need C++17; tested: %s)", lib.tested))
    end
    requireCompiler(compiler :: string, compilerDetected)

    print(string.format("oracle-build: cmake=%s ninja=%s compiler=%s", cmake, ninja, compilerDetected))

    local source = {
        "-S",
        upstream,
        "-B",
        upstream .. "/build-oracle",
        "-G",
        "Ninja",
        "-DCMAKE_BUILD_TYPE=Release",
        "-DLUAU_BUILD_CLI=OFF",
        "-DLUAU_BUILD_TESTS=ON",
        "-DLUAU_BUILD_WEB=OFF",
    }
    local configure = lib.exec("cmake", source, { stdio = "inherit" })
    if configure == nil then
        lib.fail("cmake could not be started")
    end
    if not configure.ok then
        lib.fail(string.format("cmake configure failed with exit code %d", configure.code))
    end

    local make = lib.exec(
        "cmake",
        { "--build", upstream .. "/build-oracle", "--target", "Luau.Conformance", "-j", "8" },
        { stdio = "inherit" }
    )
    if make == nil then
        lib.fail("cmake could not be started")
    end
    if not make.ok then
        lib.fail(string.format("cmake build failed with exit code %d", make.code))
    end

    local binary = lib.binaryPath(upstream)
    if not fs.isFile(binary) then
        lib.fail(string.format("build finished but %s is missing", binary))
    end

    local compilerPath = cacheValue(upstream, "CMAKE_CXX_COMPILER")
    local resolvedCompiler = if compilerPath ~= nil then compilerLine(compilerPath) else nil
    local makeProgram = cacheValue(upstream, "CMAKE_MAKE_PROGRAM")
    local makeVersion = if makeProgram ~= nil then commandLine(makeProgram, { "--version" }) else nil
    local pinnedNinja = (makeVersion and makeVersion:match("(%d+%.%d+%.%d+)")) or ninja
    local pin = table.concat({
        "commit=" .. lib.pin,
        "cmake=" .. cmake,
        "ninja=" .. pinnedNinja,
        "compiler=" .. (resolvedCompiler or compilerDetected :: string),
        "timestamp=" .. os.date("!%Y-%m-%dT%H:%M:%SZ"),
    }, "\n") .. "\n"
    fs.writeFile(lib.pinPath(upstream), pin)
    print(string.format("oracle-build: built %s", binary))
    print(string.format("oracle-build: wrote %s", lib.pinPath(upstream)))
end

local function run(upstream: string, case: string?)
    local head = verifyHead(upstream)
    verifyClean(upstream)

    local pin = lib.readPin(lib.pinPath(upstream))
    if pin == nil then
        lib.fail(string.format("%s is missing; run `just oracle-build`", lib.pinPath(upstream)))
    end
    if pin.commit ~= head then
        lib.fail(
            string.format(
                "%s records commit %s but the checkout is at %s; run `just oracle-build`",
                lib.pinPath(upstream),
                pin.commit or "(none)",
                head
            )
        )
    end

    local binary = lib.binaryPath(upstream)
    if not fs.isFile(binary) then
        lib.fail(string.format("%s is missing; run `just oracle-build`", binary))
    end

    local params = { "--no-colors" }
    local label = "full corpus"
    if case ~= nil and case ~= "" then
        table.insert(params, 1, "-tc=" .. case)
        label = "case " .. case
    end
    print(string.format("oracle: %s via %s", label, binary))

    local result = lib.exec(binary, params, { stdio = "inherit" })
    if result == nil then
        lib.fail(binary .. " could not be started")
    end
    process.exit(result.code)
end

local function usage()
    print("usage: lune run tests/oracle/main.luau <fetch|build|run> [--force] [--upstream <path>] [case]")
    process.exit(1)
end

local options = {
    force = false,
    upstream = process.env.LUAE_UPSTREAM or lib.defaultUpstream,
}
local positional = {}
local index = 1
while index <= #process.args do
    local argument = process.args[index]
    if argument == "--force" then
        options.force = true
    elseif argument == "--upstream" then
        index += 1
        options.upstream = process.args[index] or lib.fail("--upstream needs a path")
    elseif argument:sub(1, 11) == "--upstream=" then
        options.upstream = argument:sub(12)
    else
        table.insert(positional, argument)
    end
    index += 1
end

local command = positional[1]
if command == "fetch" then
    fetch(options.upstream, options.force)
elseif command == "build" then
    build(options.upstream)
elseif command == "run" then
    run(options.upstream, positional[2])
else
    usage()
end
