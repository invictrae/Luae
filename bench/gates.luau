-- Pure gate arithmetic so the thresholds can be tested without running the corpus.
local gates = {}

gates.thresholds = {
    speedGeomean = 1.15,
    speedCase = 0.95,
    baselineRegression = 1.10,
    compileO1Geomean = 1.5,
    compileO1Worst = 2.0,
    compileO2Geomean = 3.0,
    compileO2Worst = 4.0,
    chunkO1Geomean = 1.05,
    chunkO2Case = 2.0,
}

local EPSILON = 1e-9

function gates.geomean(values: { number }): number
    if #values == 0 then
        return 0
    end
    local sum = 0
    for _, value in values do
        sum += math.log(value)
    end
    return math.exp(sum / #values)
end

function gates.spread(record: any): number
    if record == nil or record.median_s <= 0 then
        return 0
    end
    return (record.max_s - record.min_s) / record.median_s
end

function gates.unstable(runs: any): boolean
    for _, record in runs do
        if gates.spread(record) > 0.15 then
            return true
        end
    end
    return false
end

function gates.near(value: number, threshold: number, margin: number?): boolean
    return math.abs(value - threshold) <= threshold * (margin or 0.05)
end

local function speedRatio(runs: any): number
    return runs.O0.median_s / math.max(runs.O1.median_s, EPSILON)
end

local function compileRatio(runs: any, level: string): number
    return runs[level].compile_s / math.max(runs.O0.compile_s, EPSILON)
end

local function chunkRatio(runs: any, level: string): number
    return runs[level].chunk_bytes / math.max(runs.O0.chunk_bytes, EPSILON)
end

-- A gated ratio within 5% of its threshold gets a reversed-order confirmation run.
function gates.needsConfirmation(runs: any): boolean
    if runs.O1 == nil or runs.O0 == nil or runs.O2 == nil then
        return false
    end
    return gates.near(speedRatio(runs), gates.thresholds.speedCase)
        or gates.near(compileRatio(runs, "O1"), gates.thresholds.compileO1Worst)
        or gates.near(compileRatio(runs, "O2"), gates.thresholds.compileO2Worst)
end

function gates.baselineRegression(runs: any, baseline: any): boolean
    if baseline == nil or baseline.O1 == nil then
        return false
    end
    return runs.O1.median_s > baseline.O1.median_s * gates.thresholds.baselineRegression
end

function gates.evaluate(runs: any, order: { string }, baseline: any?): any
    local failures = {}
    local warnings = {}
    local speed = {}
    local compileO1 = {}
    local compileO2 = {}
    local chunkO1 = {}
    local o2Speed = {}
    local worstCompileO1 = 0
    local worstCompileO2 = 0
    local worstChunkO2 = 0

    for _, name in ipairs(order) do
        local caseRuns = runs[name]
        if caseRuns == nil or caseRuns.O0 == nil or caseRuns.O1 == nil or caseRuns.O2 == nil then
            table.insert(failures, name .. ": missing level record")
        else
            local ratio = speedRatio(caseRuns)
            table.insert(speed, ratio)
            if ratio < gates.thresholds.speedCase then
                table.insert(
                    failures,
                    string.format("%s: O1/O0 speed %.3fx is below %.2fx", name, ratio, gates.thresholds.speedCase)
                )
            end

            local o1Compile = compileRatio(caseRuns, "O1")
            local o2Compile = compileRatio(caseRuns, "O2")
            table.insert(compileO1, o1Compile)
            table.insert(compileO2, o2Compile)
            worstCompileO1 = math.max(worstCompileO1, o1Compile)
            worstCompileO2 = math.max(worstCompileO2, o2Compile)
            if o1Compile > gates.thresholds.compileO1Worst then
                table.insert(
                    failures,
                    string.format(
                        "%s: O1 compile %.2fx exceeds %.2fx",
                        name,
                        o1Compile,
                        gates.thresholds.compileO1Worst
                    )
                )
            end
            if o2Compile > gates.thresholds.compileO2Worst then
                table.insert(
                    failures,
                    string.format(
                        "%s: O2 compile %.2fx exceeds %.2fx",
                        name,
                        o2Compile,
                        gates.thresholds.compileO2Worst
                    )
                )
            end

            local o1Chunk = chunkRatio(caseRuns, "O1")
            local o2Chunk = chunkRatio(caseRuns, "O2")
            table.insert(chunkO1, o1Chunk)
            worstChunkO2 = math.max(worstChunkO2, o2Chunk)
            if o2Chunk > gates.thresholds.chunkO2Case then
                table.insert(
                    failures,
                    string.format("%s: O2 chunk %.2fx exceeds %.2fx", name, o2Chunk, gates.thresholds.chunkO2Case)
                )
            end

            table.insert(o2Speed, caseRuns.O1.median_s / math.max(caseRuns.O2.median_s, EPSILON))

            if gates.spread(caseRuns.O1) > 0.15 then
                table.insert(
                    warnings,
                    string.format("%s: O1 spread %.0f%% is unstable", name, gates.spread(caseRuns.O1) * 100)
                )
            end
            local caseBaseline = if baseline ~= nil then baseline[name] else nil
            if caseBaseline ~= nil and caseBaseline.O1 ~= nil then
                if gates.spread(caseRuns.O1) > 0.15 then
                    table.insert(warnings, name .. ": baseline gate skipped while O1 is unstable")
                elseif gates.baselineRegression(caseRuns, caseBaseline) then
                    table.insert(
                        failures,
                        string.format(
                            "%s: O1 median is %.1f%% above the baseline",
                            name,
                            (caseRuns.O1.median_s / caseBaseline.O1.median_s - 1) * 100
                        )
                    )
                end
            end
        end
    end

    local speedGeomean = gates.geomean(speed)
    if speedGeomean < gates.thresholds.speedGeomean then
        table.insert(
            failures,
            string.format(
                "corpus: O1/O0 speed geomean %.3fx is below %.2fx",
                speedGeomean,
                gates.thresholds.speedGeomean
            )
        )
    end

    local compileO1Geomean = gates.geomean(compileO1)
    if compileO1Geomean > gates.thresholds.compileO1Geomean then
        table.insert(
            failures,
            string.format(
                "corpus: O1 compile geomean %.2fx exceeds %.2fx",
                compileO1Geomean,
                gates.thresholds.compileO1Geomean
            )
        )
    end

    local compileO2Geomean = gates.geomean(compileO2)
    if compileO2Geomean > gates.thresholds.compileO2Geomean then
        table.insert(
            failures,
            string.format(
                "corpus: O2 compile geomean %.2fx exceeds %.2fx",
                compileO2Geomean,
                gates.thresholds.compileO2Geomean
            )
        )
    end

    local chunkO1Geomean = gates.geomean(chunkO1)
    if chunkO1Geomean > gates.thresholds.chunkO1Geomean then
        table.insert(
            failures,
            string.format(
                "corpus: O1 chunk geomean %.2fx exceeds %.2fx",
                chunkO1Geomean,
                gates.thresholds.chunkO1Geomean
            )
        )
    end

    return {
        failures = failures,
        warnings = warnings,
        speedGeomean = speedGeomean,
        compileO1Geomean = compileO1Geomean,
        compileO2Geomean = compileO2Geomean,
        worstCompileO1 = worstCompileO1,
        worstCompileO2 = worstCompileO2,
        chunkO1Geomean = chunkO1Geomean,
        worstChunkO2 = worstChunkO2,
        o2SpeedGeomean = gates.geomean(o2Speed),
    }
end

-- The PR lane compares O1 medians against the baseline and only warns.
function gates.quick(runs: any, order: { string }, baseline: any?): any
    local warnings = {}
    for _, name in ipairs(order) do
        local caseRuns = runs[name]
        if caseRuns ~= nil and caseRuns.O1 ~= nil then
            local caseBaseline = if baseline ~= nil then baseline[name] else nil
            if caseBaseline ~= nil and caseBaseline.O1 ~= nil then
                local delta = caseRuns.O1.median_s / caseBaseline.O1.median_s - 1
                if delta > 0.05 then
                    table.insert(
                        warnings,
                        string.format("%s: O1 median is %.1f%% above the baseline", name, delta * 100)
                    )
                end
            end
            if gates.spread(caseRuns.O1) > 0.15 then
                table.insert(
                    warnings,
                    string.format("%s: O1 spread %.0f%% is unstable", name, gates.spread(caseRuns.O1) * 100)
                )
            end
        end
    end
    return { warnings = warnings }
end

return gates
