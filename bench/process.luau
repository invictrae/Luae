-- one child process with a hard timeout, used by both the runner and the case child
local process = require("@lune/process")
local task = require("@lune/task")

local benchProcess = {}

function benchProcess.spawn(program: string, params: { string }, timeout: number): any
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

return benchProcess
