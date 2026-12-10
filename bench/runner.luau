-- Lune-only bench harness: one child per case and engine, run sequentially, JSONL output
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")

local gates = require("./gates")
local manifest = require("./manifest")

local RESULTS = "bench/results"
local BASELINES = "bench/baselines"
local CHILD = "bench/child.luau"
local LEVELS = { "O0", "O1", "O2" }
local NORMAL_ORDER = { "O1", "O0", "O2" }
local REVERSED_ORDER = { "O2", "O0", "O1" }
local QUICK_ORDER = { "O1" }
local LUNE_PIN = "0.11.2"

local options = {
    mode = "full",
    host = nil,
    luau = nil,
}
local index = 1
while index <= #process.args do
    local argument = process.args[index]
    if argument == "--quick" then
        options.mode = "quick"
    elseif argument == "--upstream" then
        options.mode = "upstream"
    elseif argument == "--bless" then
        options.mode = "bless"
    elseif argument == "--host" then
        index += 1
        options.host = process.args[index] or nil
    elseif argument == "--luau" then
        index += 1
        options.luau = process.args[index] or nil
    else
        print("bench: unknown argument " .. argument)
        process.exit(2)
    end
    index += 1
end

local function fail(message: string): never
    print("bench: " .. message)
    process.exit(1)
end

local function oneLine(text: any): string
    return (tostring(text):gsub("[\r\n\t]+", " "))
end

local function firstLine(text: string): string?
    for line in text:gmatch("[^\r\n]+") do
        if line:match("%S") ~= nil then
            return line
        end
    end
    return nil
end

local function join(order: { string }, separator: string): string
    return table.concat(order, separator)
end

local function spawn(program: string, params: { string }, timeout: number): any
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
    return {
        code = status.code,
        ok = status.ok,
        stdout = stdout,
        stderr = stderr,
        timedOut = timedOut,
    }
end

local function luneVersion(): string
    local result = spawn("lune", { "--version" }, 30)
    local text = if result.startError ~= nil then "" else result.stdout .. result.stderr
    local version = text:match("(%d+%.%d+%.%d+)")
    if version == nil then
        fail("lune is not on PATH or has no version")
    end
    if version ~= LUNE_PIN then
        fail(string.format("lune %s is not the pinned %s", version, LUNE_PIN))
    end
    return version
end

local function timeoutFor(case: any): number
    return manifest.timeouts[case.case] or manifest.defaultTimeout or 120
end

local function casePath(case: any): string
    return "bench/cases/" .. case.case .. ".luau"
end

local function emptyRecord(case: any, engine: string, level: string, input: string, status: string): any
    return {
        case = case.case,
        tier = case.tier,
        engine = engine,
        level = level,
        input = input,
        median_s = 0,
        min_s = 0,
        max_s = 0,
        runs = 7,
        compile_s = 0,
        chunk_bytes = 0,
        heap_kb = 0,
        status = status,
    }
end

local function recordFromBench(case: any, engine: string, level: string, input: string, fields: any): any
    local record = {
        case = case.case,
        tier = case.tier,
        engine = engine,
        level = level,
        input = input,
        median_s = tonumber(fields.median) or 0,
        min_s = tonumber(fields.min) or 0,
        max_s = tonumber(fields.max) or 0,
        runs = 7,
        compile_s = tonumber(fields.compile) or 0,
        chunk_bytes = tonumber(fields.bytes) or 0,
        heap_kb = tonumber(fields.heap) or 0,
        status = "ok",
    }
    if tonumber(fields.checksum) ~= case.checksum then
        record.status = "checksum"
    end
    return record
end

local function parseBenchLine(text: string): any?
    for line in text:gmatch("[^\r\n]+") do
        local median, min, max, checksum = line:match("^BENCH%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)$")
        if median ~= nil then
            return { median = median, min = min, max = max, checksum = checksum }
        end
    end
    return nil
end

local function runOurs(case: any, order: { string }): ({ [string]: any }, { string })
    local result = spawn("lune", { "run", CHILD, "ours", casePath(case), join(order, ",") }, timeoutFor(case))
    local records = {}
    local errors = {}
    if result.startError ~= nil then
        table.insert(errors, result.startError)
        return records, errors
    end
    if result.timedOut then
        table.insert(errors, "timed out")
        return records, errors
    end
    local reasons = {}
    for line in result.stdout:gmatch("[^\r\n]+") do
        local level, median, min, max, checksum, compile, bytes, heap =
            line:match("^RESULT\t(O%d)\t(%S+)\t(%S+)\t(%S+)\t(%S+)\t(%S+)\t(%S+)\t(%S+)$")
        if level ~= nil then
            records[level] = recordFromBench(case, "luae", level, "source", {
                median = median,
                min = min,
                max = max,
                checksum = checksum,
                compile = compile,
                bytes = bytes,
                heap = heap,
            })
        else
            local reason = line:match("^FAIL\t(.*)$")
            if reason ~= nil then
                table.insert(reasons, oneLine(reason))
            end
        end
    end
    for _, level in ipairs(order) do
        if records[level] == nil then
            local reason = reasons[1] or firstLine(result.stderr) or firstLine(result.stdout) or "no record"
            table.insert(errors, level .. ": " .. reason)
            records[level] = emptyRecord(
                case,
                "luae",
                level,
                "source",
                if result.timedOut then "timeout" elseif result.ok then "fail" else "crash"
            )
        end
    end
    if #errors > 0 and #reasons > 0 then
        errors = reasons
    end
    return records, errors
end

local function unstable(records: { [string]: any }): boolean
    for _, record in pairs(records) do
        if record.status ~= "ok" then
            return false
        end
        if (record.max_s - record.min_s) / math.max(record.median_s, 1e-9) > 0.15 then
            return true
        end
    end
    return false
end

local function collectOurs(case: any, order: { string }): ({ [string]: any }, { string })
    local records, errors = runOurs(case, order)
    for _ = 1, 3 do
        if not unstable(records) then
            break
        end
        records, errors = runOurs(case, order)
    end
    return records, errors
end

local function selectedCases(): { any }
    if options.mode ~= "quick" then
        return manifest.cases
    end
    local quick = {}
    for _, case in ipairs(manifest.cases) do
        if table.find(manifest.quick, case.case) ~= nil then
            table.insert(quick, case)
        end
    end
    return quick
end

local function levelRuns(records: { [string]: any }, order: { string }): any
    local runs = {}
    for _, level in ipairs(order) do
        runs[level] = records[level]
    end
    return runs
end

local function writeResults(records: { any })
    fs.writeDir(RESULTS)
    local stamp = os.date("!%Y%m%dT%H%M%SZ")
    local path = string.format("%s/%s-%s-%s-%s.jsonl", RESULTS, process.os, process.arch, LUNE_PIN, stamp)
    local lines = table.create(#records)
    for position, record in ipairs(records) do
        lines[position] = serde.encode("json", record)
    end
    fs.writeFile(path, table.concat(lines, "\n") .. "\n")
    return path
end

local function hostLabel(): string
    if options.host ~= nil and options.host ~= "" then
        return options.host
    end
    if process.env.LUAE_BENCH_HOST ~= nil and process.env.LUAE_BENCH_HOST ~= "" then
        return process.env.LUAE_BENCH_HOST
    end
    local machine = process.env.COMPUTERNAME or process.env.HOSTNAME or "local"
    return string.format("%s-%s-%s", process.os, process.arch, machine)
end

local function baselinePath(): string
    return string.format("%s/%s-%s-%s.json", BASELINES, process.os, process.arch, LUNE_PIN)
end

local function loadBaseline(): (any?, string?)
    local path = baselinePath()
    if not fs.isFile(path) then
        return nil, "no baseline at " .. path
    end
    local ok, value = pcall(serde.decode, "json", fs.readFile(path))
    if not ok then
        fail(path .. " is not valid JSON")
    end
    if value.host ~= hostLabel() then
        return nil, string.format("%s blesses %s, not %s", path, tostring(value.host), hostLabel())
    end
    if value.lune ~= LUNE_PIN then
        return nil, path .. " does not record lune " .. LUNE_PIN
    end
    return value, nil
end

local function gitCommit(): string
    local result = spawn("git", { "rev-parse", "--short", "HEAD" }, 30)
    if result.startError ~= nil or not result.ok then
        return "unknown"
    end
    return (firstLine(result.stdout) or "unknown")
end

local function printRuns(runs: any, order: { string })
    for _, name in ipairs(order) do
        local caseRuns = runs[name]
        if caseRuns == nil then
            print(string.format("%-20s missing", name))
        else
            local parts = { string.format("%-20s", name) }
            for _, level in ipairs(LEVELS) do
                local record = caseRuns[level]
                if record ~= nil and record.status == "ok" then
                    table.insert(parts, string.format("%s %.3f", level, record.median_s))
                end
            end
            if caseRuns.O0 ~= nil and caseRuns.O1 ~= nil then
                table.insert(parts, string.format("speed %.2fx", caseRuns.O0.median_s / caseRuns.O1.median_s))
            end
            print(table.concat(parts, "  "))
        end
    end
end

local function benchFull()
    local cases = selectedCases()
    local runs = {}
    local allRecords = {}
    local errors = {}
    for _, case in ipairs(cases) do
        local records, caseErrors = collectOurs(case, NORMAL_ORDER)
        runs[case.case] = levelRuns(records, LEVELS)
        for _, level in ipairs(LEVELS) do
            table.insert(allRecords, records[level])
        end
        for _, message in ipairs(caseErrors) do
            table.insert(errors, case.case .. ": " .. message)
        end
    end

    local baseline, baselineNote = loadBaseline()
    if baseline == nil and baselineNote ~= nil then
        print("bench: " .. baselineNote .. "; baseline gate skipped")
    end

    local confirm = {}
    for _, case in ipairs(cases) do
        local caseRuns = runs[case.case]
        if
            not unstable(caseRuns)
            and (
                gates.needsConfirmation(caseRuns)
                or (
                    baseline ~= nil
                    and baseline.cases[case.case] ~= nil
                    and gates.baselineRegression(caseRuns, baseline.cases[case.case])
                )
            )
        then
            table.insert(confirm, case)
        end
    end
    for _, case in ipairs(confirm) do
        print("bench: confirming " .. case.case .. " with reversed level order")
        local records, caseErrors = collectOurs(case, REVERSED_ORDER)
        runs[case.case] = levelRuns(records, LEVELS)
        for _, record in ipairs(allRecords) do
            if record.case == case.case and record.engine == "luae" then
                record.status = "superseded"
            end
        end
        for _, level in ipairs(LEVELS) do
            table.insert(allRecords, records[level])
        end
        for _, message in ipairs(caseErrors) do
            table.insert(errors, case.case .. ": " .. message)
        end
    end

    local order = {}
    for _, case in ipairs(cases) do
        table.insert(order, case.case)
    end

    for name, caseRuns in pairs(runs) do
        for level, record in pairs(caseRuns) do
            if record.status ~= "ok" then
                table.insert(errors, string.format("%s: %s %s", name, level, record.status))
            end
        end
    end

    printRuns(runs, order)
    local result = gates.evaluate(runs, order, if baseline ~= nil then baseline.cases else nil)
    for _, warning in ipairs(result.warnings) do
        print("bench: warning: " .. warning)
    end
    for _, message in ipairs(result.failures) do
        print("bench: gate failed: " .. message)
    end

    local clean = {}
    for _, record in ipairs(allRecords) do
        if record.status ~= "superseded" then
            table.insert(clean, record)
        end
    end
    local path = writeResults(clean)
    print(
        string.format(
            "bench: speed geomean %.3fx, O1 compile %.2fx (worst %.2fx), O2 compile %.2fx (worst %.2fx), O1 chunk %.2fx, O2 chunk worst %.2fx, O2 speed %.2fx",
            result.speedGeomean,
            result.compileO1Geomean,
            result.worstCompileO1,
            result.compileO2Geomean,
            result.worstCompileO2,
            result.chunkO1Geomean,
            result.worstChunkO2,
            result.o2SpeedGeomean
        )
    )
    print("bench: wrote " .. path)
    if #errors > 0 then
        for _, message in ipairs(errors) do
            print("bench: error: " .. message)
        end
        process.exit(1)
    end
    process.exit(if #result.failures > 0 then 1 else 0)
end

local function benchQuick()
    local cases = selectedCases()
    local runs = {}
    local records = {}
    local errors = {}
    for _, case in ipairs(cases) do
        local caseRecords, caseErrors = collectOurs(case, QUICK_ORDER)
        runs[case.case] = levelRuns(caseRecords, QUICK_ORDER)
        table.insert(records, caseRecords.O1)
        for _, message in ipairs(caseErrors) do
            table.insert(errors, case.case .. ": " .. message)
        end
    end
    local baseline, note = loadBaseline()
    if baseline == nil then
        print("bench: " .. (note or "no baseline") .. "; quick regression check skipped")
    end
    local result = gates.quick(runs, manifest.quick, if baseline ~= nil then baseline.cases else nil)
    for _, warning in ipairs(result.warnings) do
        print("bench: warning: " .. warning)
    end
    local path = writeResults(records)
    print("bench: wrote " .. path)
    if #errors > 0 then
        for _, message in ipairs(errors) do
            print("bench: error: " .. message)
        end
        process.exit(1)
    end
    process.exit(0)
end

local function resolveCLI(): (string, string)
    local luau = options.luau or process.env.LUAE_LUAU
    if luau == nil or luau == "" then
        local result = spawn(process.os == "windows" and "where" or "which", { "luau" }, 30)
        luau = firstLine(result.stdout)
        if luau == nil then
            fail("luau is not on PATH; pass --luau <path> or set LUAE_LUAU")
        end
    end
    local compiler = nil
    local directory = luau:match("^(.*)[/\\][^/\\]+$")
    if directory ~= nil then
        local name = if process.os == "windows" then "luau-compile.exe" else "luau-compile"
        local sibling = directory .. "/" .. name
        if fs.isFile(sibling) then
            compiler = sibling
        end
    end
    if compiler == nil then
        local result = spawn(process.os == "windows" and "where" or "which", { "luau-compile" }, 30)
        compiler = firstLine(result.stdout)
    end
    if compiler == nil then
        fail("luau-compile was not found next to " .. luau .. "; pass --luau or put it on PATH")
    end
    return luau, compiler
end

local function probeCLI(luau: string, compiler: string)
    fs.writeDir("build/bench")
    local source = "build/bench/probe.luau"
    local blob = "build/bench/probe.luac"
    fs.writeFile(source, "print(coroutine.finally ~= nil)\n")
    local run = spawn(luau, { source }, 60)
    if run.startError ~= nil or not run.ok or (firstLine(run.stdout) or "") ~= "true" then
        fail(luau .. " failed the 0.749 startup probe")
    end
    local compiled = spawn(compiler, { "--binary", source }, 60)
    if
        compiled.startError ~= nil
        or not compiled.ok
        or #compiled.stdout < 2
        or compiled.stdout:byte(1) ~= 14
        or compiled.stdout:byte(2) < 1
        or compiled.stdout:byte(2) > 3
    then
        fail(compiler .. " did not produce a v14 module chunk")
    end
    fs.writeFile(blob, compiled.stdout)
    local loaded = spawn("lune", { "run", "bench/host.luau", blob }, 60)
    if loaded.startError ~= nil or not loaded.ok or loaded.stdout:find("PASS", 1, true) == nil then
        fail("Lune did not run the " .. compiler .. " probe module chunk")
    end
end

local function runNative(case: any, level: string, input: string, luau: string, compiler: string): any
    local path = casePath(case)
    local binaryPath = nil
    local timeout = timeoutFor(case)
    local compileSeconds = 0
    local chunkBytes = 0
    if input == "blob" then
        fs.writeDir(RESULTS .. "/blobs")
        binaryPath = string.format("%s/blobs/%s.%s.luac", RESULTS, case.case, level)
        local started = os.clock()
        local compiled = spawn(compiler, { "--binary", "-O" .. level:sub(2), path }, timeout)
        compileSeconds = os.clock() - started
        if compiled.startError ~= nil then
            return emptyRecord(case, "luau", level, input, "crash")
        end
        if compiled.timedOut then
            return emptyRecord(case, "luau", level, input, "timeout")
        end
        if not compiled.ok then
            return emptyRecord(case, "luau", level, input, "fail")
        end
        fs.writeFile(binaryPath, compiled.stdout)
        chunkBytes = #compiled.stdout
    end
    local result
    if input == "blob" then
        result = spawn("lune", { "run", "bench/host.luau", binaryPath :: string }, timeout)
    else
        result = spawn(luau, { "-O" .. level:sub(2), path }, timeout)
    end
    local engine = if input == "blob" then "lune" else "luau"
    if result.startError ~= nil then
        return emptyRecord(case, engine, level, input, "crash")
    end
    if result.timedOut then
        return emptyRecord(case, engine, level, input, "timeout")
    end
    if not result.ok then
        return emptyRecord(case, engine, level, input, "fail")
    end
    local bench = parseBenchLine(result.stdout)
    if bench == nil then
        return emptyRecord(case, engine, level, input, "fail")
    end
    local record = recordFromBench(case, engine, level, input, bench)
    record.compile_s = compileSeconds
    record.chunk_bytes = chunkBytes
    return record
end

local function benchUpstream()
    local luau, compiler = resolveCLI()
    probeCLI(luau, compiler)
    local cases = manifest.cases
    local records = {}
    local ours = {}
    local source = {}
    local blobs = {}
    local errors = {}
    for _, case in ipairs(cases) do
        local caseRecords, caseErrors = collectOurs(case, { "O1" })
        ours[case.case] = caseRecords.O1
        table.insert(records, caseRecords.O1)
        for _, message in ipairs(caseErrors) do
            table.insert(errors, case.case .. ": " .. message)
        end
        local fromSource = runNative(case, "O1", "source", luau, compiler)
        source[case.case] = fromSource
        table.insert(records, fromSource)
        local fromBlob = runNative(case, "O1", "blob", luau, compiler)
        blobs[case.case] = fromBlob
        table.insert(records, fromBlob)
        for _, record in ipairs({ fromSource, fromBlob }) do
            if record.status ~= "ok" then
                table.insert(errors, string.format("%s: %s %s", case.case, record.input, record.status))
            end
        end
    end
    local ratios = {}
    local worst = 0
    local worstCase = ""
    for _, case in ipairs(cases) do
        local mine = ours[case.case]
        local native = source[case.case]
        if mine ~= nil and mine.status == "ok" and native ~= nil and native.status == "ok" then
            local ratio = mine.median_s / math.max(native.median_s, 1e-9)
            table.insert(ratios, ratio)
            if ratio > worst then
                worst = ratio
                worstCase = case.case
            end
            print(
                string.format(
                    "%-20s ours %.4fs  source %.4fs  blob %.4fs  ratio %.1fx",
                    case.case,
                    mine.median_s,
                    native.median_s,
                    if blobs[case.case].status == "ok" then blobs[case.case].median_s else 0,
                    ratio
                )
            )
        end
    end
    if #ratios > 0 then
        print(string.format("bench: upstream geomean %.1fx (worst %s %.1fx)", gates.geomean(ratios), worstCase, worst))
        if worst > 500 then
            print("bench: warning: " .. worstCase .. " is above 500x the native CLI")
        end
    end
    local path = writeResults(records)
    print("bench: wrote " .. path)
    if #errors > 0 then
        for _, message in ipairs(errors) do
            print("bench: error: " .. message)
        end
        process.exit(1)
    end
    process.exit(0)
end

local function benchBless()
    local cases = manifest.cases
    local runs = {}
    local records = {}
    local errors = {}
    for _, case in ipairs(cases) do
        local caseRecords, caseErrors = collectOurs(case, NORMAL_ORDER)
        runs[case.case] = levelRuns(caseRecords, LEVELS)
        for _, level in ipairs(LEVELS) do
            table.insert(records, caseRecords[level])
        end
        for _, message in ipairs(caseErrors) do
            table.insert(errors, case.case .. ": " .. message)
        end
    end
    if #errors > 0 then
        for _, message in ipairs(errors) do
            print("bench: error: " .. message)
        end
        process.exit(1)
    end
    local baseline = {
        os = process.os,
        arch = process.arch,
        lune = LUNE_PIN,
        host = hostLabel(),
        commit = gitCommit(),
        date = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        cases = {},
    }
    for _, case in ipairs(cases) do
        local entry = {}
        for _, level in ipairs(LEVELS) do
            local record = runs[case.case][level]
            entry[level] = {
                median_s = record.median_s,
                compile_s = record.compile_s,
                chunk_bytes = record.chunk_bytes,
            }
        end
        baseline.cases[case.case] = entry
    end
    fs.writeDir(BASELINES)
    local path = baselinePath()
    fs.writeFile(path, serde.encode("json", baseline, true) .. "\n")
    local results = writeResults(records)
    print("bench: wrote " .. path)
    print("bench: wrote " .. results)
    process.exit(0)
end

manifest.validate()
luneVersion()

if options.mode == "quick" then
    benchQuick()
elseif options.mode == "upstream" then
    benchUpstream()
elseif options.mode == "bless" then
    benchBless()
else
    benchFull()
end
