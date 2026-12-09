local fs = require("@lune/fs")
local process = require("@lune/process")

local lib = require("./lib")
local manifest = require("./manifest")

local CHILD = "tests/conformance/child.luau"
local BLOB_DIRECTORY = "build/conformance/blobs"
local DEFAULT_TIMEOUT = 300

local options = {
    case = nil,
    upstream = process.env.LUAE_UPSTREAM or lib.defaultUpstream,
    verbose = false,
    failuresOnly = false,
}
local positional = {}
local index = 1
while index <= #process.args do
    local argument = process.args[index]
    if argument == "--verbose" then
        options.verbose = true
    elseif argument == "--failures-only" then
        options.failuresOnly = true
    elseif argument == "--upstream" then
        index += 1
        options.upstream = process.args[index] or lib.fail("--upstream needs a path")
    elseif argument:sub(1, 11) == "--upstream=" then
        options.upstream = argument:sub(12)
    elseif argument == "--case" then
        index += 1
        options.case = process.args[index] or lib.fail("--case needs a file")
    elseif argument:sub(1, 7) == "--case=" then
        options.case = argument:sub(8)
    else
        table.insert(positional, argument)
    end
    index += 1
end

local mode = positional[1] or "conformance"
if mode ~= "oracle" and mode ~= "conformance" and mode ~= "o2" then
    print(
        "usage: lune run tests/conformance/main.luau <oracle|conformance|o2> [--case <file>] [--failures-only] [--verbose] [--upstream <path>]"
    )
    process.exit(1)
end

lib.validate(manifest)
lib.prepare(options.upstream)
lib.observe(options.upstream, manifest)

local counts = { PASS = 0, FAIL = 0, LOADFAIL = 0, TIMEOUT = 0, SKIP = 0, XFAIL = 0 }

local function timeoutFor(file: string): number
    return manifest.timeouts[file] or DEFAULT_TIMEOUT
end

local function blobPath(file: string, level: string): string
    return BLOB_DIRECTORY .. "/" .. file .. "." .. level .. ".luac"
end

local function oneLine(text: any): string
    return (tostring(text):gsub("[\r\n\t]+", " "))
end

local function record(status: string, file: string, level: string, lane: string, line: string, message: string)
    counts[status] = (counts[status] or 0) + 1
    if options.failuresOnly and status == "PASS" then
        return
    end
    print(table.concat({ status, file, level, lane, line or "-", oneLine(message or "-") }, "\t"))
end

local xfails = {}
for _, entry in manifest.xfails do
    for _, level in entry.levels do
        xfails[lib.xfailKey(entry.file, level)] = entry
    end
end

local function xfailFor(lane: string, file: string, level: string): any
    if lane ~= "O-S" and lane ~= "O-B" and lane ~= "O2" then
        return nil
    end
    return xfails[lib.xfailKey(file, level)]
end

local function emit(lane: string, case: any, level: string, result: any)
    result = lib.applyXfail(xfailFor(lane, case.file, level), result)
    local status, line, message = result.status, result.line, result.message
    if result.traceback ~= nil and result.traceback ~= "" and result.traceback ~= "-" then
        message = message .. " | " .. result.traceback
    end
    if options.verbose and result.output ~= nil and result.output ~= "" then
        local extra = oneLine(result.output)
        if #extra > 500 then
            extra = extra:sub(1, 500) .. "..."
        end
        message = message .. " | " .. extra
    end
    record(status, case.file, level, lane, line, message)
    return status
end

local function selected(): { any }
    if options.case == nil then
        return manifest.included
    end
    for _, case in manifest.included do
        if case.file == options.case or case.case == options.case then
            return { case }
        end
    end
    return {}
end

local function inList(list: { string }, value: string): boolean
    return table.find(list, value) ~= nil
end

local cases = selected()
if #cases == 0 then
    local found = false
    for _, exclusion in manifest.excluded do
        if exclusion.file == options.case then
            record("SKIP", exclusion.file, "-", "manifest", "-", exclusion.capability .. ": " .. exclusion.reason)
            found = true
        end
    end
    if not found then
        lib.fail("no case named " .. tostring(options.case))
    end
elseif options.case == nil then
    for _, exclusion in manifest.excluded do
        record("SKIP", exclusion.file, "-", "manifest", "-", exclusion.capability .. ": " .. exclusion.reason)
    end
end

local function runChild(args: { string }, file: string): any
    local params = { "run", CHILD }
    for _, argument in args do
        table.insert(params, argument)
    end
    if options.verbose then
        table.insert(params, "--verbose")
    end
    return lib.parseChild(lib.spawn("lune", params, timeoutFor(file)))
end

local function runSource(case: any, level: string): any
    return runChild({ "vm", options.upstream, case.file, level }, case.file)
end

local function runBlob(case: any, level: string, blob: string): any
    return runChild({ "blob", options.upstream, case.file, level, blob }, case.file)
end

local function runHost(case: any, level: string, blob: string): any
    return lib.hostFailure(runChild({ "host", options.upstream, case.file, level, blob }, case.file))
end

local function runOracle(case: any): any
    local result =
        lib.spawn(lib.binary(options.upstream), { "-tc=" .. case.case, "--no-colors" }, timeoutFor(case.file))
    if result.startError ~= nil then
        return { status = "FAIL", line = "-", message = result.startError }
    end
    if result.timedOut then
        return { status = "TIMEOUT", line = "-", message = "timed out" }
    end
    if result.ok then
        return { status = "PASS", line = "-", message = "-" }
    end
    local line, message = lib.oracleFailure(result.stdout, result.stderr)
    return { status = "FAIL", line = line, message = message }
end

local function compileAndRun(case: any, level: string, cache: any): any
    fs.writeDir(BLOB_DIRECTORY)
    local blob = blobPath(case.file, level)
    local compiled = runChild({ "compile", options.upstream, case.file, level, blob }, case.file)
    cache[case.file] = compiled
    if compiled.status ~= "PASS" then
        return compiled
    end
    return runBlob(case, level, blob)
end

local function oracleMode()
    for _, case in cases do
        emit("A", case, "-", runOracle(case))
    end
end

local function conformanceMode()
    for _, case in cases do
        emit("O-S", case, "O0", runSource(case, "O0"))
    end
    for _, case in cases do
        emit("O-S", case, "O1", runSource(case, "O1"))
    end
    local compiled = {}
    for _, case in cases do
        emit("O-B", case, "O1", compileAndRun(case, "O1", compiled))
    end
    for _, case in cases do
        if inList(manifest.hostBlob, case.file) then
            local compile = compiled[case.file]
            if compile == nil or compile.status ~= "PASS" then
                local failure = compile or { status = "LOADFAIL", line = "-", message = "blob was not compiled" }
                emit("H-B", case, "O1", {
                    status = failure.status,
                    line = failure.line,
                    message = "compile: " .. failure.message,
                    traceback = failure.traceback,
                    output = failure.output,
                })
            else
                emit("H-B", case, "O1", runHost(case, "O1", blobPath(case.file, "O1")))
            end
        end
    end
    for _, case in cases do
        if inList(manifest.gatingO2, case.file) then
            emit("O2", case, "O2", runSource(case, "O2"))
        end
    end
end

local function o2Mode()
    local mismatches = 0
    for _, case in cases do
        local baseline = runSource(case, "O1")
        local candidate = runSource(case, "O2")
        emit("O-S", case, "O1", baseline)
        emit("O2", case, "O2", candidate)
        local sameStatus = (baseline.status == "PASS") == (candidate.status == "PASS")
        if not sameStatus or baseline.line ~= candidate.line then
            mismatches += 1
            print(
                string.format(
                    "MISMATCH\t%s\tO1=%s/%s\tO2=%s/%s",
                    case.file,
                    baseline.status,
                    baseline.line,
                    candidate.status,
                    candidate.line
                )
            )
        end
    end
    print(string.format("o2: %d mismatch(es)", mismatches))
end

if mode == "oracle" then
    oracleMode()
elseif mode == "conformance" then
    conformanceMode()
else
    o2Mode()
end

local failures = counts.FAIL + counts.LOADFAIL + counts.TIMEOUT
print(string.format("summary: pass=%d fail=%d skip=%d xfail=%d", counts.PASS, failures, counts.SKIP, counts.XFAIL))
if counts.LOADFAIL > 0 or counts.TIMEOUT > 0 then
    print(string.format("summary: loadfail=%d timeout=%d", counts.LOADFAIL, counts.TIMEOUT))
end
if mode ~= "o2" and failures > 0 then
    process.exit(1)
end
process.exit(0)
