local Builder = {}
Builder.__index = Builder

local MAX_CONSTANT = 2 ^ 23
local MAX_INSTRUCTION = 1000000000
local MAX_STACK = 255

local OP = {
    LOADNIL = 2,
    LOADB = 3,
    LOADN = 4,
    LOADK = 5,
    MOVE = 6,
    GETGLOBAL = 7,
    SETGLOBAL = 8,
    CLOSEUPVALS = 11,
    GETTABLE = 13,
    SETTABLE = 14,
    GETTABLEKS = 15,
    SETTABLEKS = 16,
    GETTABLEN = 17,
    SETTABLEN = 18,
    CALL = 21,
    RETURN = 22,
    JUMP = 23,
    JUMPBACK = 24,
    JUMPIF = 25,
    JUMPIFNOT = 26,
    JUMPIFEQ = 27,
    JUMPIFLE = 28,
    JUMPIFLT = 29,
    JUMPIFNOTEQ = 30,
    JUMPIFNOTLE = 31,
    JUMPIFNOTLT = 32,
    ADD = 33,
    SUB = 34,
    MUL = 35,
    DIV = 36,
    MOD = 37,
    POW = 38,
    CONCAT = 49,
    NOT = 50,
    MINUS = 51,
    LENGTH = 52,
    FORNPREP = 56,
    FORNLOOP = 57,
    PREPVARARGS = 65,
    IDIV = 81,
}
Builder.OP = OP

local function fail(message: string): never
    error("luae: " .. message, 0)
end

local function checkInteger(value: any, name: string, minimum: number, maximum: number): number
    if type(value) ~= "number" or value % 1 ~= 0 or value < minimum or value > maximum then
        fail(string.format("%s must be an integer from %d to %d, got %s", name, minimum, maximum, tostring(value)))
    end
    return value
end

local function checkByte(value: any, name: string): number
    return checkInteger(value, name, 0, 255)
end

local function writeByte(parts: { string }, value: number)
    parts[#parts + 1] = string.char(value)
end

local function writeVarInt(parts: { string }, value: number)
    checkInteger(value, "varint", 0, 2 ^ 53 - 1)
    repeat
        local byte = value % 128
        value = math.floor(value / 128)
        if value > 0 then
            byte += 128
        end
        parts[#parts + 1] = string.char(byte)
    until value == 0
end

local function writeWord(parts: { string }, value: number)
    parts[#parts + 1] = string.char(
        value % 256,
        math.floor(value / 256) % 256,
        math.floor(value / 65536) % 256,
        math.floor(value / 16777216) % 256
    )
end

local function spanBounds(lines: { number }, start: number, sizeCode: number, span: number): (number, number)
    local minimum = math.huge
    local maximum = -math.huge
    for index = start, math.min(start + span - 1, sizeCode) do
        minimum = math.min(minimum, lines[index])
        maximum = math.max(maximum, lines[index])
    end
    return minimum, maximum
end

local function writeLineInfo(parts: { string }, lines: { number }, sizeCode: number)
    local span = 2 ^ 24
    local logSpan = 24
    while logSpan > 0 do
        local fits = true
        for start = 1, sizeCode, span do
            local minimum, maximum = spanBounds(lines, start, sizeCode, span)
            if maximum - minimum > 255 then
                fits = false
                break
            end
        end
        if fits then
            break
        end
        logSpan -= 1
        span //= 2
    end

    writeByte(parts, logSpan)

    local previousDelta = 0
    local baselines = {}
    for start = 1, sizeCode, span do
        local base = spanBounds(lines, start, sizeCode, span)
        baselines[#baselines + 1] = base
        for index = start, math.min(start + span - 1, sizeCode) do
            local delta = lines[index] - base
            writeByte(parts, (delta - previousDelta) % 256)
            previousDelta = delta
        end
    end

    local previousBase = 0
    for _, base in ipairs(baselines) do
        local delta = base - previousBase
        writeWord(parts, if delta < 0 then delta + 4294967296 else delta)
        previousBase = base
    end
end

local function writeProto(parts: { string }, proto: any)
    writeByte(parts, proto.maxstack)
    writeByte(parts, proto.numparams)
    writeByte(parts, 0)
    writeByte(parts, if proto.isVararg then 1 else 0)
    writeByte(parts, 0)
    writeVarInt(parts, 0)
    writeVarInt(parts, #proto.code)
    for _, word in ipairs(proto.code) do
        writeWord(parts, word)
    end
    writeVarInt(parts, #proto.constants)
    for _, constant in ipairs(proto.constants) do
        writeByte(parts, constant.tag)
        if constant.tag == 2 then
            parts[#parts + 1] = string.pack("<d", constant.value)
        elseif constant.tag == 3 then
            writeVarInt(parts, constant.id)
        end
    end
    writeVarInt(parts, 0)
    writeVarInt(parts, proto.linedefined)
    writeVarInt(parts, 0)
    if proto.hasLineInfo then
        writeByte(parts, 1)
        writeLineInfo(parts, proto.lines, #proto.code)
    else
        writeByte(parts, 0)
    end
    writeByte(parts, 0)
    writeVarInt(parts, 0)
end

function Builder.new()
    return setmetatable({
        functions = {},
        current = nil,
        strings = {},
        stringIds = {},
    }, Builder)
end

function Builder:addString(value: string): number
    local id = self.stringIds[value]
    if id ~= nil then
        return id
    end
    id = #self.strings + 1
    self.strings[id] = value
    self.stringIds[value] = id
    return id
end

function Builder:beginFunction(numparams: number, isVararg: boolean): number
    if self.current ~= nil then
        fail("beginFunction called while another function is open")
    end
    checkByte(numparams, "numparams")
    if type(isVararg) ~= "boolean" then
        fail("isVararg must be a boolean")
    end
    local proto = {
        id = #self.functions,
        numparams = numparams,
        isVararg = isVararg,
        code = {},
        lines = {},
        constants = {},
        constantIds = {},
        line = 0,
        linedefined = 0,
        maxstack = 0,
    }
    self.functions[#self.functions + 1] = proto
    self.current = proto
    return proto.id
end

function Builder:setFunctionLine(line: number)
    checkInteger(line, "linedefined", 0, 2 ^ 23 - 1)
    if self.current == nil then
        fail("setFunctionLine called with no open function")
    end
    self.current.linedefined = line
end

function Builder:setDebugLine(line: number)
    checkInteger(line, "line", 0, 2 ^ 23 - 1)
    if self.current == nil then
        fail("setDebugLine called with no open function")
    end
    self.current.line = line
end

function Builder:push(word: number)
    if self.current == nil then
        fail("emit called with no open function")
    end
    if #self.current.code >= MAX_INSTRUCTION then
        fail("instruction count exceeds 1000000000")
    end
    self.current.code[#self.current.code + 1] = word
    self.current.lines[#self.current.lines + 1] = self.current.line
end

function Builder:emitABC(op: number, a: number, b: number, c: number)
    checkByte(op, "opcode")
    checkByte(a, "register")
    checkByte(b, "operand b")
    checkByte(c, "operand c")
    self:push(op + a * 256 + b * 65536 + c * 16777216)
end

function Builder:emitAD(op: number, a: number, d: number)
    checkByte(op, "opcode")
    checkByte(a, "register")
    checkInteger(d, "operand d", -32768, 32767)
    self:push(op + a * 256 + (if d < 0 then d + 65536 else d) * 65536)
end

function Builder:emitAux(value: number)
    checkInteger(value, "aux", 0, 4294967295)
    self:push(value)
end

function Builder:addConstantString(value: string): number
    if type(value) ~= "string" then
        fail("constant value must be a string")
    end
    if self.current == nil then
        fail("addConstantString called with no open function")
    end
    local key = "s\0" .. value
    local id = self.current.constantIds[key]
    if id ~= nil then
        return id
    end
    if #self.current.constants >= MAX_CONSTANT then
        fail("constant table exceeds 8388608 entries")
    end
    id = #self.current.constants
    self.current.constantIds[key] = id
    self.current.constants[#self.current.constants + 1] = {
        tag = 3,
        id = self:addString(value),
    }
    return id
end

function Builder:addConstantNumber(value: number): number
    if type(value) ~= "number" then
        fail("constant value must be a number")
    end
    if self.current == nil then
        fail("addConstantNumber called with no open function")
    end
    -- Numbers dedupe by raw bits, so 0 and -0 stay distinct.
    local key = "n\0" .. string.pack("<d", value)
    local id = self.current.constantIds[key]
    if id ~= nil then
        return id
    end
    if #self.current.constants >= MAX_CONSTANT then
        fail("constant table exceeds 8388608 entries")
    end
    id = #self.current.constants
    self.current.constantIds[key] = id
    self.current.constants[#self.current.constants + 1] = {
        tag = 2,
        value = value,
    }
    return id
end

function Builder:emitLabel(): number
    if self.current == nil then
        fail("emitLabel called with no open function")
    end
    return #self.current.code
end

-- Labels are word indices, so a jump at label L targeting T has D = T - L - 1.
function Builder:patchJump(label: number, target: number)
    if self.current == nil then
        fail("patchJump called with no open function")
    end
    checkInteger(label, "jump label", 0, #self.current.code - 1)
    checkInteger(target, "jump target", 0, #self.current.code)
    local d = target - label - 1
    if d < -32768 or d > 32767 then
        -- shortcut: oversize functions fail instead of using upstream long-jump trampolines, add them with ticket 45.
        fail("jump offset out of range")
    end
    local word = self.current.code[label + 1]
    local op = word % 256
    local a = math.floor(word / 256) % 256
    self.current.code[label + 1] = op + a * 256 + (if d < 0 then d + 65536 else d) * 65536
end

function Builder:patchJumps(labels: { number }, target: number)
    for _, label in ipairs(labels) do
        self:patchJump(label, target)
    end
end

function Builder:endFunction(maxstack: number): number
    if self.current == nil then
        fail("endFunction called with no open function")
    end
    checkInteger(maxstack, "maxstacksize", 1, MAX_STACK)
    self.current.maxstack = maxstack
    self.current.hasLineInfo = #self.current.code > 0
    for _, line in ipairs(self.current.lines) do
        if line <= 0 then
            self.current.hasLineInfo = false
            break
        end
    end
    local id = self.current.id
    self.current = nil
    return id
end

function Builder:finalize(mainId: number): string
    if self.current ~= nil then
        fail("finalize called while a function is open")
    end
    checkInteger(mainId, "main function id", 0, #self.functions - 1)
    local main = self.functions[mainId + 1]
    if #main.code == 0 then
        fail("main function has no instructions")
    end
    if main.maxstack < 1 then
        fail("main function maxstacksize is unset")
    end

    local parts = {}
    writeByte(parts, 14)
    writeByte(parts, 3)
    writeVarInt(parts, #self.strings)
    for _, value in ipairs(self.strings) do
        writeVarInt(parts, #value)
        parts[#parts + 1] = value
    end
    writeByte(parts, 0)
    writeVarInt(parts, #self.functions)
    for _, proto in ipairs(self.functions) do
        local body = {}
        writeProto(body, proto)
        local text = table.concat(body)
        writeVarInt(parts, #text)
        parts[#parts + 1] = text
    end
    writeVarInt(parts, mainId)
    return table.concat(parts)
end

return Builder
