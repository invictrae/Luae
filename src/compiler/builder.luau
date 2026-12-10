local bytecode = require("../bytecode")

local Builder = {}
Builder.__index = Builder

local function fail(message: string, line: number?): never
    local detail = "luae: " .. message
    error(
        setmetatable({ line = line or 1, message = message }, {
            __tostring = function()
                return detail
            end,
        }),
        0
    )
end

local function checkInteger(value: any, name: string, minimum: number, maximum: number, line: number?): number
    if type(value) ~= "number" or value % 1 ~= 0 or value < minimum or value > maximum then
        fail(
            string.format("%s must be an integer from %d to %d, got %s", name, minimum, maximum, tostring(value)),
            line
        )
    end
    return value
end

local function checkByte(value: any, name: string, line: number?): number
    return checkInteger(value, name, 0, 255, line)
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

local function writeTableShape(parts: { string }, shape: any, hasConstants: boolean)
    writeVarInt(parts, #shape.keys)
    for index, key in ipairs(shape.keys) do
        writeVarInt(parts, key)
        if hasConstants then
            parts[#parts + 1] = string.pack("<i4", shape.constants[index])
        end
    end
end

local function writeProto(parts: { string }, proto: any)
    writeByte(parts, proto.maxstack)
    writeByte(parts, proto.numparams)
    writeByte(parts, proto.nups)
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
        if constant.tag == bytecode.CONSTANT_TAG.BOOLEAN then
            writeByte(parts, if constant.value then 1 else 0)
        elseif constant.tag == bytecode.CONSTANT_TAG.NUMBER then
            parts[#parts + 1] = string.pack("<d", constant.value)
        elseif constant.tag == bytecode.CONSTANT_TAG.STRING then
            writeVarInt(parts, constant.id)
        elseif constant.tag == bytecode.CONSTANT_TAG.IMPORT then
            parts[#parts + 1] = string.pack("<I4", constant.value)
        elseif constant.tag == bytecode.CONSTANT_TAG.CLOSURE then
            writeVarInt(parts, constant.protoId)
        elseif constant.tag == bytecode.CONSTANT_TAG.TABLE then
            writeTableShape(parts, constant.tableShape, false)
        elseif constant.tag == bytecode.CONSTANT_TAG.TABLE_WITH_CONSTANTS then
            writeTableShape(parts, constant.tableShape, true)
        end
    end
    writeVarInt(parts, #proto.children)
    for _, child in ipairs(proto.children) do
        writeVarInt(parts, child)
    end
    writeVarInt(parts, proto.linedefined)
    writeVarInt(parts, proto.debugNameId)
    if proto.hasLineInfo then
        writeByte(parts, 1)
        writeLineInfo(parts, proto.lines, #proto.code)
    else
        writeByte(parts, 0)
    end
    if #proto.debugLocals > 0 or #proto.debugUpvalues > 0 then
        writeByte(parts, 1)
        writeVarInt(parts, #proto.debugLocals)
        for _, debugLocal in ipairs(proto.debugLocals) do
            writeVarInt(parts, debugLocal.nameId)
            writeVarInt(parts, debugLocal.startpc)
            writeVarInt(parts, debugLocal.endpc)
            writeByte(parts, debugLocal.reg)
        end
        writeVarInt(parts, #proto.debugUpvalues)
        for _, nameId in ipairs(proto.debugUpvalues) do
            writeVarInt(parts, nameId)
        end
    else
        writeByte(parts, 0)
    end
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

function Builder:line(): number
    if self.current ~= nil and self.current.line > 0 then
        return self.current.line
    end
    return 1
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
        children = {},
        childIndexById = {},
        nups = 0,
        debugName = nil,
        debugNameId = 0,
        line = 0,
        linedefined = 0,
        maxstack = 0,
        jumps = {},
        hasLongJumps = false,
        debugLocals = {},
        debugUpvalues = {},
    }
    self.functions[#self.functions + 1] = proto
    self.current = proto
    return proto.id
end

function Builder:setFunctionLine(line: number)
    checkInteger(line, "linedefined", 0, 2 ^ 23 - 1)
    if self.current == nil then
        fail("setFunctionLine called with no open function", self:line())
    end
    self.current.linedefined = line
end

function Builder:setDebugFunctionName(name: string)
    if type(name) ~= "string" then
        fail("debug function name must be a string", self:line())
    end
    if self.current == nil then
        fail("setDebugFunctionName called with no open function", self:line())
    end
    self.current.debugName = name
end

function Builder:setDebugLine(line: number)
    checkInteger(line, "line", 0, 2 ^ 23 - 1)
    if self.current == nil then
        fail("setDebugLine called with no open function", self:line())
    end
    self.current.line = line
end

function Builder:push(word: number)
    if self.current == nil then
        fail("emit called with no open function", self:line())
    end
    if #self.current.code >= bytecode.MAX_INSTRUCTION then
        fail("instruction count exceeds 1000000000", self:line())
    end
    self.current.code[#self.current.code + 1] = word
    self.current.lines[#self.current.lines + 1] = self.current.line
end

function Builder:emitABC(op: number, a: number, b: number, c: number)
    checkByte(op, "opcode", self:line())
    checkByte(a, "register", self:line())
    checkByte(b, "operand b", self:line())
    checkByte(c, "operand c", self:line())
    self:push(op + a * 256 + b * 65536 + c * 16777216)
end

function Builder:emitAD(op: number, a: number, d: number)
    checkByte(op, "opcode", self:line())
    checkByte(a, "register", self:line())
    checkInteger(d, "operand d", -32768, 32767, self:line())
    self:push(op + a * 256 + (if d < 0 then d + 65536 else d) * 65536)
end

function Builder:emitAux(value: number)
    checkInteger(value, "aux", 0, 4294967295, self:line())
    self:push(value)
end

function Builder:addConstantString(value: string): number
    if type(value) ~= "string" then
        fail("constant value must be a string", self:line())
    end
    if self.current == nil then
        fail("addConstantString called with no open function", self:line())
    end
    local key = "s\0" .. value
    local id = self.current.constantIds[key]
    if id ~= nil then
        return id
    end
    if #self.current.constants >= bytecode.MAX_CONSTANT then
        fail("constant table exceeds 8388608 entries", self:line())
    end
    id = #self.current.constants
    self.current.constantIds[key] = id
    self.current.constants[#self.current.constants + 1] = {
        tag = bytecode.CONSTANT_TAG.STRING,
        id = self:addString(value),
    }
    return id
end

function Builder:addConstantNumber(value: number): number
    if type(value) ~= "number" then
        fail("constant value must be a number", self:line())
    end
    if self.current == nil then
        fail("addConstantNumber called with no open function", self:line())
    end
    -- Numbers dedupe by raw bits, so 0 and -0 stay distinct.
    local key = "n\0" .. string.pack("<d", value)
    local id = self.current.constantIds[key]
    if id ~= nil then
        return id
    end
    if #self.current.constants >= bytecode.MAX_CONSTANT then
        fail("constant table exceeds 8388608 entries", self:line())
    end
    id = #self.current.constants
    self.current.constantIds[key] = id
    self.current.constants[#self.current.constants + 1] = {
        tag = bytecode.CONSTANT_TAG.NUMBER,
        value = value,
    }
    return id
end

function Builder:addConstantNil(): number
    if self.current == nil then
        fail("addConstantNil called with no open function", self:line())
    end
    local key = "z\0"
    local id = self.current.constantIds[key]
    if id ~= nil then
        return id
    end
    if #self.current.constants >= bytecode.MAX_CONSTANT then
        fail("constant table exceeds 8388608 entries", self:line())
    end
    id = #self.current.constants
    self.current.constantIds[key] = id
    self.current.constants[#self.current.constants + 1] = {
        tag = bytecode.CONSTANT_TAG.NIL,
    }
    return id
end

function Builder:addConstantBoolean(value: boolean): number
    if self.current == nil then
        fail("addConstantBoolean called with no open function", self:line())
    end
    local key = "b\0" .. tostring(value)
    local id = self.current.constantIds[key]
    if id ~= nil then
        return id
    end
    if #self.current.constants >= bytecode.MAX_CONSTANT then
        fail("constant table exceeds 8388608 entries", self:line())
    end
    id = #self.current.constants
    self.current.constantIds[key] = id
    self.current.constants[#self.current.constants + 1] = {
        tag = bytecode.CONSTANT_TAG.BOOLEAN,
        value = value,
    }
    return id
end

function Builder:addImport(iid: number): number
    if self.current == nil then
        fail("addImport called with no open function", self:line())
    end
    local key = "i\0" .. tostring(iid)
    local id = self.current.constantIds[key]
    if id ~= nil then
        return id
    end
    if #self.current.constants >= bytecode.MAX_CONSTANT then
        fail("constant table exceeds 8388608 entries", self:line())
    end
    id = #self.current.constants
    self.current.constantIds[key] = id
    self.current.constants[#self.current.constants + 1] = {
        tag = bytecode.CONSTANT_TAG.IMPORT,
        value = iid,
    }
    return id
end

function Builder:addConstantTable(shape: any): number
    if self.current == nil then
        fail("addConstantTable called with no open function", self:line())
    end
    -- The dedupe key is the serialized shape: the key count and constant marker first, then the ids.
    local key = { "T\0", tostring(#shape.keys), if shape.hasConstants then "c" else "t", "\0" }
    for index, value in ipairs(shape.keys) do
        key[#key + 1] = tostring(value)
        key[#key + 1] = ","
        if shape.hasConstants then
            key[#key + 1] = tostring(shape.constants[index])
            key[#key + 1] = ","
        end
    end
    local dedupeKey = table.concat(key)
    local id = self.current.constantIds[dedupeKey]
    if id ~= nil then
        return id
    end
    if #self.current.constants >= bytecode.MAX_CONSTANT then
        fail("constant table exceeds 8388608 entries", self:line())
    end
    id = #self.current.constants
    self.current.constantIds[dedupeKey] = id
    self.current.constants[#self.current.constants + 1] = {
        tag = if shape.hasConstants then bytecode.CONSTANT_TAG.TABLE_WITH_CONSTANTS else bytecode.CONSTANT_TAG.TABLE,
        tableShape = shape,
    }
    return id
end

function Builder:addConstantClosure(protoId: number): number
    if self.current == nil then
        fail("addConstantClosure called with no open function", self:line())
    end
    checkInteger(protoId, "closure proto", 0, 2 ^ 31 - 1, self:line())
    local key = "c\0" .. tostring(protoId)
    local id = self.current.constantIds[key]
    if id ~= nil then
        return id
    end
    if #self.current.constants >= bytecode.MAX_CONSTANT then
        fail("constant table exceeds 8388608 entries", self:line())
    end
    id = #self.current.constants
    self.current.constantIds[key] = id
    self.current.constants[#self.current.constants + 1] = {
        tag = bytecode.CONSTANT_TAG.CLOSURE,
        protoId = protoId,
    }
    return id
end

function Builder:emitLabel(): number
    if self.current == nil then
        fail("emitLabel called with no open function", self:line())
    end
    return #self.current.code
end

local MAX_JUMP_DISTANCE = 2 ^ 23
local LONG_JUMP_THRESHOLD = 32767 // 3

local function patchD(code: { number }, index: number, d: number)
    local word = code[index]
    local op = word % 256
    local a = math.floor(word / 256) % 256
    code[index] = op + a * 256 + (if d < 0 then d + 65536 else d) * 65536
end

-- Labels are word indices, so a jump at label L targeting T has D = T - L - 1.
function Builder:patchJump(label: number, target: number)
    if self.current == nil then
        fail("patchJump called with no open function")
    end
    checkInteger(label, "jump label", 0, #self.current.code - 1)
    checkInteger(target, "jump target", 0, #self.current.code)
    local offset = target - label - 1
    if offset >= -32768 and offset <= 32767 then
        patchD(self.current.code, label + 1, offset)
    elseif math.abs(offset) < MAX_JUMP_DISTANCE then
        -- Long jumps are expanded into a trampoline at the end of the function.
        self.current.hasLongJumps = true
    else
        fail("Exceeded jump distance limit; simplify the code to compile", self:line())
    end
    self.current.jumps[#self.current.jumps + 1] = { source = label, target = target }
end

-- Skip operands are 8-bit counts of words from the instruction to the guarded CALL.
function Builder:patchSkipC(label: number, target: number)
    if self.current == nil then
        fail("patchSkipC called with no open function")
    end
    checkInteger(label, "skip label", 0, #self.current.code - 1)
    checkInteger(target, "skip target", 0, #self.current.code)
    local offset = target - label - 1
    if offset < 0 or offset > 255 then
        fail("Exceeded jump distance limit; simplify the code to compile", self:line())
    end
    local code = self.current.code
    code[label + 1] = code[label + 1] % 16777216 + offset * 16777216
end

function Builder:addDebugLocal(name: string, reg: number, startpc: number, endpc: number)
    if self.current == nil then
        fail("addDebugLocal called with no open function", self:line())
    end
    self.current.debugLocals[#self.current.debugLocals + 1] = {
        nameId = self:addString(name),
        reg = checkByte(reg, "debug local register", self:line()),
        startpc = startpc,
        endpc = endpc,
    }
end

function Builder:addDebugUpvalue(name: string)
    if self.current == nil then
        fail("addDebugUpvalue called with no open function", self:line())
    end
    self.current.debugUpvalues[#self.current.debugUpvalues + 1] = self:addString(name)
end

function Builder:expandJumps()
    local proto = self.current
    local code = proto.code
    local lines = proto.lines
    local jumps = proto.jumps

    table.sort(jumps, function(left: any, right: any): boolean
        return left.source < right.source
    end)

    local remap = table.create(#code + 1)
    local newCode = {}
    local newLines = {}
    local jumpIndex = 1
    local index = 1
    while index <= #code do
        local jump = jumps[jumpIndex]
        if jump ~= nil and jump.source == index - 1 then
            local offset = jump.target - jump.source - 1
            if math.abs(offset) >= LONG_JUMP_THRESHOLD then
                newCode[#newCode + 1] = bytecode.OP.JUMP + 1 * 65536
                newCode[#newCode + 1] = bytecode.OP.JUMPX
                newLines[#newLines + 1] = lines[index]
                newLines[#newLines + 1] = lines[index]
            end
            jumpIndex += 1
        end
        remap[index] = #newCode
        newCode[#newCode + 1] = code[index]
        newLines[#newLines + 1] = lines[index]
        index += 1
    end
    remap[#code + 1] = #newCode

    for _, jump in ipairs(jumps) do
        local offset = jump.target - jump.source - 1
        local source = remap[jump.source + 1]
        local newOffset = remap[jump.target + 1] - source - 1
        local trampoline = math.abs(offset) >= LONG_JUMP_THRESHOLD
        local direct = newOffset >= -32768 and newOffset <= 32767
        if math.abs(newOffset) + 1 >= MAX_JUMP_DISTANCE or (not trampoline and not direct) then
            fail("Exceeded jump distance limit; simplify the code to compile", self:line())
        elseif trampoline then
            newCode[source] = bytecode.OP.JUMPX + ((newOffset + 1) % 16777216) * 256
            patchD(newCode, source + 1, -2)
        else
            patchD(newCode, source + 1, newOffset)
        end
    end

    for _, debugLocal in ipairs(proto.debugLocals) do
        if debugLocal.startpc ~= debugLocal.endpc then
            debugLocal.endpc = remap[debugLocal.endpc] + 1
        else
            debugLocal.endpc = remap[debugLocal.endpc + 1]
        end
        debugLocal.startpc = remap[debugLocal.startpc + 1]
    end

    proto.code = newCode
    proto.lines = newLines
    proto.jumps = {}
    proto.hasLongJumps = false
end

function Builder:addChildFunction(functionId: number): number
    if self.current == nil then
        fail("addChildFunction called with no open function", self:line())
    end
    checkInteger(functionId, "child function id", 0, #self.functions - 1, self:line())
    local existing = self.current.childIndexById[functionId]
    if existing ~= nil then
        return existing
    end
    local index = #self.current.children
    if index >= 32768 then
        fail("child proto count exceeds 32768", self:line())
    end
    self.current.children[index + 1] = functionId
    self.current.childIndexById[functionId] = index
    return index
end

function Builder:endFunction(maxstack: number, numupvalues: number?): number
    if self.current == nil then
        fail("endFunction called with no open function")
    end
    checkInteger(maxstack, "maxstacksize", 1, bytecode.MAX_STACK, self:line())
    self.current.maxstack = maxstack
    self.current.nups = checkByte(numupvalues or 0, "numupvalues", self:line())
    if self.current.hasLongJumps then
        self:expandJumps()
    end
    self.current.hasLineInfo = #self.current.code > 0
    for _, line in ipairs(self.current.lines) do
        if line <= 0 then
            self.current.hasLineInfo = false
            break
        end
    end
    if self.current.debugName ~= nil then
        self.current.debugNameId = self:addString(self.current.debugName)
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
    writeByte(parts, bytecode.VERSION)
    writeByte(parts, bytecode.TYPE_VERSION)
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
