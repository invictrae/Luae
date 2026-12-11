-- pure release-gate rules: tag naming, changelog sections, check runs and release notes
local lib = {}

local TAG_PATTERN = "^luae%-v(%d+%.%d+%.%d+)$"

function lib.parseTag(tag: string): string?
    return tag:match(TAG_PATTERN)
end

function lib.changelogSection(changelog: string, version: string): string?
    local heading = "## [" .. version .. "]"
    local lines = {}
    for line in (changelog:gsub("\r\n?", "\n") .. "\n"):gmatch("(.-)\n") do
        table.insert(lines, line)
    end
    local start = nil
    for index, line in ipairs(lines) do
        if line:sub(1, #heading) == heading then
            start = index
            break
        end
    end
    if start == nil then
        return nil
    end
    local last = start
    for index = start + 1, #lines do
        if lines[index]:match("^##%s") ~= nil then
            break
        end
        if lines[index]:match("%S") ~= nil then
            last = index
        end
    end
    return table.concat(lines, "\n", start, last)
end

local function appendCheckRuns(node: any, runs: { any })
    if type(node) ~= "table" then
        return
    end
    if node.check_runs ~= nil then
        for _, run in ipairs(node.check_runs) do
            table.insert(runs, run)
        end
        return
    end
    for _, page in ipairs(node) do
        appendCheckRuns(page, runs)
    end
end

-- retries leave several runs for a job; the newest one is the verdict
function lib.latestCheckRun(payload: any, name: string): any?
    local runs = {}
    appendCheckRuns(payload, runs)
    local latest = nil
    for _, run in ipairs(runs) do
        if run.name == name and (latest == nil or (tonumber(run.id) or 0) >= (tonumber(latest.id) or 0)) then
            latest = run
        end
    end
    return latest
end

function lib.checkRunProblem(run: any?, name: string): string?
    if run == nil then
        return "no " .. name .. " check-run exists"
    end
    if run.status ~= "completed" then
        return string.format("%s is %s", name, tostring(run.status))
    end
    if run.conclusion ~= "success" then
        return string.format("%s concluded %s", name, tostring(run.conclusion))
    end
    return nil
end

function lib.pinProblem(commit: string?, tag: string?, expectedCommit: string, expectedTag: string): string?
    if commit ~= expectedCommit then
        return string.format(
            "the fetched checkout is at %s, not the recorded commit %s",
            tostring(commit),
            expectedCommit
        )
    end
    if tag ~= expectedTag then
        return string.format("the fetched checkout is at tag %s, not the recorded tag %s", tostring(tag), expectedTag)
    end
    return nil
end

function lib.metrics(summary: any): (any?, string?)
    local fields = {
        { key = "speed", field = "speed_geomean" },
        { key = "floor", field = "speed_floor" },
        { key = "compile", field = "compile_o1_geomean" },
        { key = "chunk", field = "chunk_o1_geomean" },
    }
    local metrics = {}
    for _, entry in ipairs(fields) do
        local value = summary[entry.field]
        if type(value) ~= "number" then
            return nil, "the bench summary has no " .. entry.field
        end
        metrics[entry.key] = value
    end
    if type(summary.baseline) ~= "string" or summary.baseline == "" then
        return nil, "the bench summary has no baseline"
    end
    metrics.baseline = summary.baseline
    return metrics, nil
end

function lib.compatibilityBlock(metadata: any, metrics: any, oracleUrl: string?): string
    local oracleLine = "- Semantic oracle: `Luau.Conformance` built from that commit"
    if oracleUrl ~= nil and oracleUrl ~= "" then
        oracleLine ..= " (" .. oracleUrl .. ")"
    end
    local lines = {
        "",
        "",
        "### Luau compatibility",
        "",
        string.format(
            "- Luau %s, upstream tag `%s`, commit `%s`",
            metadata.luau_version,
            metadata.luau_version,
            metadata.luau_commit
        ),
        oracleLine,
        string.format(
            "- Performance: O1 %.2f× O0, per-case floor %.2f×, compile %.2f×, chunk %.2f× (baseline `%s`)",
            metrics.speed,
            metrics.floor,
            metrics.compile,
            metrics.chunk,
            metrics.baseline
        ),
    }
    return table.concat(lines, "\n") .. "\n"
end

return lib
