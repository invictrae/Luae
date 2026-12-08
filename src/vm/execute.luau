local errors = require("./errors")
local sandbox = require("../sandbox")

local execute = {}

local OP = {
    LOADK = 5,
    GETGLOBAL = 7,
    CALL = 21,
    RETURN = 22,
    PREPVARARGS = 65,
}

local function lineAt(proto: any, pc: number): number
    if proto.lines == nil then
        return 0
    end
    return proto.lines[pc] or 0
end

local function renderTraceback(frames: { any }): string
    local parts = table.create(#frames)
    for index = #frames, 1, -1 do
        local frame = frames[index]
        local text = frame.source
        if frame.line > 0 then
            text ..= ":" .. frame.line
        end
        if frame.name ~= nil and frame.name ~= "" then
            text ..= " function " .. frame.name
        end
        parts[#parts + 1] = text .. "\n"
    end
    return table.concat(parts)
end

local function raise(context: any, message: string): never
    local frame = context.frames[#context.frames]
    error(string.format("%s:%d: %s", frame.source, frame.line, message), 0)
end

local function run(context: any): any
    local frame = context.frames[#context.frames]
    local proto = frame.proto
    local registers = frame.registers
    local code = proto.code
    local pc = 1

    while true do
        local word = code[pc]
        frame.pc = pc
        frame.line = lineAt(proto, pc)
        local op = word % 256
        local a = math.floor(word / 256) % 256

        if op == OP.LOADK then
            local d = math.floor(word / 65536) % 65536
            registers[a] = proto.constants[d + 1]
            pc += 1
        elseif op == OP.GETGLOBAL then
            local aux = code[pc + 1]
            local name = proto.constants[aux + 1]
            registers[a] = sandbox.getGlobal(context.adapter, context.mirror, context.environment, name)
            pc += 2
        elseif op == OP.CALL then
            local b = math.floor(word / 65536) % 256
            local c = math.floor(word / 16777216) % 256
            local callee = registers[a]
            if type(callee) ~= "function" then
                raise(context, "attempt to call a " .. type(callee) .. " value")
            end
            local arguments = b - 1
            if b == 0 then
                arguments = context.top - (a + 1)
            end
            local results = table.pack(callee(table.unpack(registers, a + 1, a + arguments)))
            if c == 0 then
                for index = 1, results.n do
                    registers[a + index - 1] = results[index]
                end
                context.top = a + results.n
            else
                local wanted = c - 1
                for index = 1, wanted do
                    registers[a + index - 1] = results[index]
                end
                context.top = a + wanted
            end
            pc += 1
        elseif op == OP.RETURN then
            local b = math.floor(word / 65536) % 256
            local count = if b > 0 then b - 1 else context.top - a
            local results = { n = count }
            for index = 1, count do
                results[index] = registers[a + index - 1]
            end
            return results
        elseif op == OP.PREPVARARGS then
            pc += 1
        end
    end
end

function execute.run(vm: any, module: any, environment: any, chunkName: string, args: any): (any?, any?, string?)
    local proto = module.protos[module.main + 1]
    local registers = table.create(proto.maxStack)
    for index = 1, proto.numParams do
        registers[index - 1] = args[index]
    end
    local frame = {
        proto = proto,
        pc = 1,
        line = 0,
        source = errors.shortSource(chunkName),
        name = proto.debugName,
        registers = registers,
    }
    local context = {
        adapter = vm.adapter,
        mirror = vm.mirror,
        environment = environment,
        frames = { frame },
        top = 0,
    }
    local ok, result = xpcall(function()
        return run(context)
    end, function(value)
        return value
    end)
    if ok then
        return result
    end
    return nil, result, renderTraceback(context.frames)
end

return execute
