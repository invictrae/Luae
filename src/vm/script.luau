local execute = require("./execute")

local script = {}

function script.new(vm: any, module: any, environment: any, chunkName: string): any
    return {
        environment = environment,
        run = function(self: any, ...: any)
            local results, value, traceback = execute.run(vm, module, self.environment, chunkName, table.pack(...))
            if results ~= nil then
                return true, table.unpack(results, 1, results.n)
            end
            return false, value, traceback
        end,
    }
end

return script
