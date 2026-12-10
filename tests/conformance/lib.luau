local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local task = require("@lune/task")

local oracle = require("../oracle/lib")

local lib = {}

lib.defaultUpstream = oracle.defaultUpstream
lib.pin = oracle.pin
lib.exec = oracle.exec
lib.firstLine = oracle.firstLine

function lib.fail(message: string): never
    print("conformance: " .. message)
    process.exit(1)
end

function lib.prepare(upstream: string)
    local head = oracle.head(upstream)
    if head == nil then
        lib.fail(string.format("%s is missing or not a git checkout; run `just oracle-fetch`", upstream))
    end
    if head ~= lib.pin then
        lib.fail(string.format("%s is at %s, expected %s; run `just oracle-fetch --force`", upstream, head, lib.pin))
    end
    local dirty = oracle.modified(upstream)
    if dirty == nil then
        lib.fail(string.format("%s is not a git checkout", upstream))
    end
    if dirty ~= "" then
        lib.fail(string.format("%s has modified tracked files; restore them before running", upstream))
    end
end

function lib.binary(upstream: string): string
    local head = oracle.head(upstream)
    local pin = oracle.readPin(oracle.pinPath(upstream))
    if pin == nil then
        lib.fail(string.format("%s is missing; run `just oracle-build`", oracle.pinPath(upstream)))
    end
    if pin.commit ~= head then
        lib.fail(
            string.format(
                "%s records %s but the checkout is at %s; run `just oracle-build`",
                oracle.pinPath(upstream),
                pin.commit or "(none)",
                tostring(head)
            )
        )
    end
    local binary = oracle.binaryPath(upstream)
    if not fs.isFile(binary) then
        lib.fail(binary .. " is missing; run `just oracle-build`")
    end
    return binary
end

function lib.corpus(upstream: string): { string }
    local result = lib.exec("git", { "ls-files", "--", "tests/conformance" }, { cwd = upstream })
    if result == nil or not result.ok then
        lib.fail("could not list the tracked corpus in " .. upstream)
    end
    local files = {}
    for line in result.stdout:gmatch("[^\r\n]+") do
        local file = line:match("^tests/conformance/([^/]+%.luau)$")
        if file ~= nil then
            files[#files + 1] = file
        end
    end
    table.sort(files)
    return files
end

local function addFiles(target: { [string]: boolean }, list: { any }, field: string, label: string)
    for _, entry in list do
        local file = entry[field]
        if target[file] then
            lib.fail(string.format("%s appears twice in %s", file, label))
        end
        target[file] = true
    end
end

-- pinned loader smoke test; a case can only opt out through a recorded host blob exclusion
local hostBlobPinned = {
    "assert.luau",
    "attrib.luau",
    "bitwise.luau",
    "clear.luau",
    "explicit_type_instantiations.luau",
    "ifelseexpr.luau",
    "move.luau",
    "stringinterp.luau",
    "tpack.luau",
    "vector_library.luau",
}

function lib.hostBlobProblems(manifest: any): { string }
    local problems = {}
    local included = {}
    for _, case in manifest.included do
        included[case.file] = true
    end
    local allowed = {}
    for _, file in manifest.hostBlob do
        if allowed[file] then
            table.insert(problems, file .. " appears twice in the host blob allowlist")
        end
        if not included[file] then
            table.insert(problems, file .. " is in the host blob allowlist but not included")
        end
        allowed[file] = true
    end
    local excluded = {}
    for _, exclusion in manifest.hostBlobExcluded or {} do
        local file = exclusion.file
        if excluded[file] then
            table.insert(problems, file .. " appears twice in the host blob exclusions")
        end
        if allowed[file] then
            table.insert(problems, file .. " is both allowlisted and excluded from the host blob")
        end
        if not included[file] then
            table.insert(problems, file .. " is excluded from the host blob but not included")
        end
        if type(exclusion.reason) ~= "string" or exclusion.reason == "" then
            table.insert(problems, file .. " is excluded from the host blob without a written reason")
        end
        excluded[file] = true
    end
    for _, file in hostBlobPinned do
        if not allowed[file] and not excluded[file] then
            table.insert(problems, file .. " left the host blob allowlist without a written reason")
        end
    end
    return problems
end

function lib.validate(manifest: any)
    local included = {}
    addFiles(included, manifest.included, "file", "included")
    local excluded = {}
    addFiles(excluded, manifest.excluded, "file", "excluded")
    for file in included do
        if excluded[file] then
            lib.fail(file .. " is both included and excluded")
        end
    end
    if #manifest.included ~= 37 or #manifest.excluded ~= 20 then
        lib.fail(
            string.format(
                "expected 37 included and 20 excluded cases, got %d and %d",
                #manifest.included,
                #manifest.excluded
            )
        )
    end
    for _, case in manifest.included do
        if type(case.case) ~= "string" or case.case == "" then
            lib.fail(case.file .. " has no oracle case name")
        end
    end
    for _, exclusion in manifest.excluded do
        if type(exclusion.capability) ~= "string" or exclusion.capability == "" then
            lib.fail(exclusion.file .. " has no capability code")
        end
    end
    if #manifest.xfails ~= 1 then
        lib.fail(string.format("expected exactly 1 XFAIL, got %d", #manifest.xfails))
    end
    local pinnedXfail = manifest.xfails[1]
    if
        pinnedXfail.file ~= "basic.luau"
        or pinnedXfail.line ~= 309
        or pinnedXfail.message ~= "assertion failed!"
        or pinnedXfail.capability ~= "table-layout"
    then
        lib.fail("the single XFAIL must pin basic.luau:309 assertion failed! to table-layout")
    end
    for _, problem in lib.hostBlobProblems(manifest) do
        lib.fail(problem)
    end
    if #manifest.gatingO2 ~= 2 then
        lib.fail(string.format("expected 2 gating O2 cases, got %d", #manifest.gatingO2))
    end
    for _, file in manifest.gatingO2 do
        if not included[file] then
            lib.fail(file .. " is a gating O2 case but not included")
        end
    end
    for file in manifest.blankings do
        if not included[file] then
            lib.fail(file .. " has blanking ranges but is not included")
        end
    end
    for file in manifest.setups do
        if not included[file] then
            lib.fail(file .. " has a setup but is not included")
        end
    end
    for file in manifest.timeouts do
        if not included[file] then
            lib.fail(file .. " has a timeout override but is not included")
        end
    end
    for _, xfail in manifest.xfails do
        if not included[xfail.file] then
            lib.fail(xfail.file .. " is pinned as an XFAIL but is not included")
        end
        if #xfail.levels == 0 then
            lib.fail(xfail.file .. " has an XFAIL with no levels")
        end
    end
    for file, ranges in manifest.blankings do
        local previous = 0
        for _, range in ranges do
            if range.from < 1 or range.to < range.from then
                lib.fail(string.format("%s has an invalid blanking range %d-%d", file, range.from, range.to))
            end
            if range.from <= previous then
                lib.fail(string.format("%s has overlapping blanking ranges", file))
            end
            previous = range.to
        end
    end
end

function lib.splitLines(source: string): { string }
    local lines = {}
    local index = 1
    while index <= #source do
        local stop = source:find("\n", index, true)
        if stop == nil then
            lines[#lines + 1] = source:sub(index)
            break
        end
        lines[#lines + 1] = source:sub(index, stop)
        index = stop + 1
    end
    return lines
end

function lib.lineCount(source: string): number
    return #lib.splitLines(source)
end

function lib.blank(source: string, ranges: { any }?): (string, { number })
    if ranges == nil or #ranges == 0 then
        return source, {}
    end
    local lines = lib.splitLines(source)
    local counts = table.create(#ranges)
    for index, range in ranges do
        local blanked = 0
        for line = range.from, range.to do
            local text = lines[line]
            if text ~= nil and text:match("%S") ~= nil then
                lines[line] = if text:find("\n", 1, true) then "\n" else ""
                blanked += 1
            end
        end
        counts[index] = blanked
    end
    return table.concat(lines), counts
end

function lib.readCase(upstream: string, file: string): string
    return fs.readFile(upstream .. "/tests/conformance/" .. file)
end

function lib.source(upstream: string, file: string, manifest: any): string
    local source = lib.readCase(upstream, file)
    local ranges = manifest.blankings[file]
    if ranges == nil then
        return source
    end
    return (lib.blank(source, ranges))
end

function lib.observe(upstream: string, manifest: any)
    local corpus = lib.corpus(upstream)
    local known = {}
    for _, case in manifest.included do
        known[case.file] = true
    end
    for _, exclusion in manifest.excluded do
        known[exclusion.file] = true
    end
    local seen = {}
    for _, file in corpus do
        if not known[file] then
            lib.fail(file .. " is in the corpus but not in the manifest")
        end
        seen[file] = true
    end
    for file in known do
        if not seen[file] then
            lib.fail(file .. " is in the manifest but not in the corpus")
        end
    end
    for file, ranges in manifest.blankings do
        local source = lib.readCase(upstream, file)
        local blanked, counts = lib.blank(source, ranges)
        for index, range in ranges do
            if counts[index] == 0 then
                lib.fail(string.format("%s has a blanking range %d-%d that blanks nothing", file, range.from, range.to))
            end
        end
        if lib.lineCount(blanked) ~= lib.lineCount(source) then
            lib.fail(file .. " lost lines when blanked")
        end
        local parsed, message = pcall(luau.compile, blanked)
        if not parsed then
            lib.fail(string.format("%s does not parse after blanking: %s", file, tostring(message)))
        end
    end
end

function lib.spawn(program: string, params: { string }, timeout: number): any
    local ok, child = pcall(process.create, program, params)
    if not ok then
        return { startError = tostring(child) }
    end
    local stdout, stderr = "", ""
    local pending = 2
    task.spawn(function()
        local read, text = pcall(function()
            return child.stdout:readToEnd()
        end)
        if read then
            stdout = text
        end
        pending -= 1
    end)
    task.spawn(function()
        local read, text = pcall(function()
            return child.stderr:readToEnd()
        end)
        if read then
            stderr = text
        end
        pending -= 1
    end)
    local timedOut = false
    local timer = task.delay(timeout, function()
        timedOut = true
        pcall(function()
            child:kill()
        end)
    end)
    local status = child:status()
    pcall(task.cancel, timer)
    while pending > 0 do
        task.wait()
    end
    -- canceled timers keep Lune alive, so callers have to exit explicitly
    return {
        code = status.code,
        ok = status.ok,
        stdout = stdout,
        stderr = stderr,
        timedOut = timedOut,
    }
end

function lib.parseChild(result: any): any
    if result.startError ~= nil then
        return { status = "FAIL", line = "-", message = result.startError, crash = true }
    end
    if result.timedOut then
        return { status = "TIMEOUT", line = "-", message = "timed out" }
    end
    for line in result.stdout:gmatch("[^\r\n]+") do
        if line == "PASS" then
            if not result.ok then
                return {
                    status = "FAIL",
                    line = "-",
                    message = string.format("child exited with code %d after reporting PASS", result.code),
                    crash = true,
                }
            end
            return { status = "PASS", line = "-", message = "-", output = result.stderr }
        end
        local kind, rest = line:match("^([A-Z]+)\t(.*)$")
        if kind == "FAIL" or kind == "LOADFAIL" or kind == "TIMEOUT" then
            local lineField, message, traceback = rest:match("^([^\t]*)\t([^\t]*)\t(.*)$")
            if lineField == nil then
                lineField, message = rest:match("^([^\t]*)\t?(.*)$")
                traceback = "-"
            end
            return {
                status = kind,
                line = if lineField == "" then "-" else lineField,
                message = if message == "" then "-" else message,
                traceback = traceback,
                output = result.stderr,
            }
        end
    end
    local message = lib.firstLine(result.stderr) or lib.firstLine(result.stdout) or "child produced no record"
    return { status = "FAIL", line = "-", message = message, output = result.stderr, crash = true }
end

function lib.labelHostCrash(result: any): any
    if result.crash then
        result.message = "host crash: " .. result.message
    end
    return result
end

function lib.xfailKey(file: string, level: string): string
    return file .. "|" .. level
end

function lib.applyXfail(xfail: any, result: any): any
    if xfail == nil then
        return result
    end
    if result.status == "PASS" then
        return {
            status = "FAIL",
            line = "-",
            message = "unexpected pass for an XFAIL case (capability " .. xfail.capability .. ")",
            traceback = result.traceback,
            output = result.output,
        }
    end
    if result.status == "FAIL" and result.line == tostring(xfail.line) and result.message == xfail.message then
        return {
            status = "XFAIL",
            line = result.line,
            message = result.message .. " (capability " .. xfail.capability .. ")",
            traceback = result.traceback,
            output = result.output,
        }
    end
    return result
end

function lib.oracleFailure(stdout: string, stderr: string): (string, string)
    local text = stdout .. "\n" .. stderr
    local file, line = text:match("([%w_%.%-]+%.luau)%((%d+)%)")
    if file == nil then
        file, line = text:match("([%w_%.%-]+%.luau):(%d+):")
    end
    local first = lib.firstLine(text:match("[^\r\n]*ERROR[^\r\n]*") or text) or "case failed"
    if line ~= nil then
        return line, first
    end
    return "-", first
end

return lib
