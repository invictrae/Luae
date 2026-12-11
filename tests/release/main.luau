-- Release gate: reads the tag, pin, check-runs and bench summary before publishing.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local lib = require("./lib")
local version = require("../../src/version")

local function fail(message: string): never
    print("release: " .. message)
    process.exit(1)
end

local function read(path: string): string
    if not fs.isFile(path) then
        fail(path .. " is missing")
    end
    return fs.readFile(path)
end

local function metadata(tag: string): any
    local parsed = lib.parseTag(tag)
    if parsed == nil then
        fail(tag .. " is not a luae-vX.Y.Z tag")
    end
    if parsed ~= version.luae then
        fail(string.format("tag %s does not match src/version.luau (%s)", tag, version.luae))
    end
    return {
        version = version.luae,
        tag = tag,
        luau_version = version.luau.version,
        luau_commit = version.luau.commit,
    }
end

local function changelog(meta: any): string
    local section = lib.changelogSection(read("CHANGELOG.md"), meta.version)
    if section == nil then
        fail(string.format("CHANGELOG.md has no ## [%s] section", meta.version))
    end
    return section
end

local function preflight(tag: string)
    local meta = metadata(tag)
    changelog(meta)
    print("version=" .. meta.version)
    print("luau_version=" .. meta.luau_version)
    print("luau_commit=" .. meta.luau_commit)
end

local function gitLine(upstream: string, args: { string }): string?
    local ok, result = pcall(process.exec, "git", args, { cwd = upstream })
    if not ok or not result.ok then
        return nil
    end
    return (result.stdout:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function pin(tag: string, upstream: string)
    local meta = metadata(tag)
    if not fs.isDir(upstream) then
        fail(upstream .. " is missing; run just oracle-fetch")
    end
    local commit = gitLine(upstream, { "rev-parse", "HEAD" })
    local described = gitLine(upstream, { "describe", "--tags", "--exact-match" })
    local problem = lib.pinProblem(commit, described, meta.luau_commit, meta.luau_version)
    if problem ~= nil then
        fail(problem)
    end
    print(string.format("release: %s is tag %s at %s", upstream, described, commit))
end

local function checkRuns(tag: string, path: string): any
    local meta = metadata(tag)
    local checks = serde.decode("json", read(path))
    local oracleRun: any = nil
    for _, name in ipairs({ "oracle", "conformance" }) do
        local run = lib.latestCheckRun(checks, name)
        local problem = lib.checkRunProblem(run, name)
        if problem ~= nil then
            fail(problem .. " on " .. meta.tag)
        end
        if name == "oracle" then
            oracleRun = run
        end
    end
    return oracleRun
end

local function notes(tag: string, checksPath: string, summaryPath: string, outputPath: string)
    local meta = metadata(tag)
    local section = changelog(meta)
    local oracleRun = checkRuns(tag, checksPath)

    local metrics, metricsProblem = lib.metrics(serde.decode("json", read(summaryPath)))
    if metrics == nil then
        fail(metricsProblem :: string)
    end

    local link = oracleRun.details_url or oracleRun.html_url
    fs.writeFile(outputPath, section .. lib.compatibilityBlock(meta, metrics, link))
    print("release: wrote " .. outputPath)
end

local command = process.args[1]
if command == "preflight" then
    preflight(process.args[2] or fail("preflight needs a tag"))
elseif command == "pin" then
    pin(process.args[2] or fail("pin needs a tag"), process.args[3] or fail("pin needs the fetched checkout"))
elseif command == "checks" then
    local tag = process.args[2] or fail("checks needs a tag")
    checkRuns(tag, process.args[3] or fail("checks needs the check-runs file"))
    print("release: oracle and conformance are green on " .. tag)
elseif command == "notes" then
    notes(
        process.args[2] or fail("notes needs a tag"),
        process.args[3] or fail("notes needs the check-runs file"),
        process.args[4] or fail("notes needs the bench summary file"),
        process.args[5] or fail("notes needs an output path")
    )
else
    print(
        "usage: lune run tests/release/main.luau <preflight <tag>|pin <tag> <checkout>|checks <tag> <check-runs>|notes <tag> <check-runs> <summary> <out>>"
    )
    process.exit(1)
end
