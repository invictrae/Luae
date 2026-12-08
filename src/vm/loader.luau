local loader = {}

local VERSION = 14

local OP_NAMES = {
    [0] = "NOP",
    [1] = "BREAK",
    [2] = "LOADNIL",
    [3] = "LOADB",
    [4] = "LOADN",
    [5] = "LOADK",
    [6] = "MOVE",
    [7] = "GETGLOBAL",
    [8] = "SETGLOBAL",
    [9] = "GETUPVAL",
    [10] = "SETUPVAL",
    [11] = "CLOSEUPVALS",
    [12] = "GETIMPORT",
    [13] = "GETTABLE",
    [14] = "SETTABLE",
    [15] = "GETTABLEKS",
    [16] = "SETTABLEKS",
    [17] = "GETTABLEN",
    [18] = "SETTABLEN",
    [19] = "NEWCLOSURE",
    [20] = "NAMECALL",
    [21] = "CALL",
    [22] = "RETURN",
    [23] = "JUMP",
    [24] = "JUMPBACK",
    [25] = "JUMPIF",
    [26] = "JUMPIFNOT",
    [27] = "JUMPIFEQ",
    [28] = "JUMPIFLE",
    [29] = "JUMPIFLT",
    [30] = "JUMPIFNOTEQ",
    [31] = "JUMPIFNOTLE",
    [32] = "JUMPIFNOTLT",
    [33] = "ADD",
    [34] = "SUB",
    [35] = "MUL",
    [36] = "DIV",
    [37] = "MOD",
    [38] = "POW",
    [39] = "ADDK",
    [40] = "SUBK",
    [41] = "MULK",
    [42] = "DIVK",
    [43] = "MODK",
    [44] = "POWK",
    [45] = "AND",
    [46] = "OR",
    [47] = "ANDK",
    [48] = "ORK",
    [49] = "CONCAT",
    [50] = "NOT",
    [51] = "MINUS",
    [52] = "LENGTH",
    [53] = "NEWTABLE",
    [54] = "DUPTABLE",
    [55] = "SETLIST",
    [56] = "FORNPREP",
    [57] = "FORNLOOP",
    [58] = "FORGLOOP",
    [59] = "FORGPREP_INEXT",
    [60] = "FASTCALL3",
    [61] = "FORGPREP_NEXT",
    [62] = "NATIVECALL",
    [63] = "GETVARARGS",
    [64] = "DUPCLOSURE",
    [65] = "PREPVARARGS",
    [66] = "LOADKX",
    [67] = "JUMPX",
    [68] = "FASTCALL",
    [69] = "COVERAGE",
    [70] = "CAPTURE",
    [71] = "SUBRK",
    [72] = "DIVRK",
    [73] = "FASTCALL1",
    [74] = "FASTCALL2",
    [75] = "FASTCALL2K",
    [76] = "FORGPREP",
    [77] = "JUMPXEQKNIL",
    [78] = "JUMPXEQKB",
    [79] = "JUMPXEQKN",
    [80] = "JUMPXEQKS",
    [81] = "IDIV",
    [82] = "IDIVK",
    [83] = "GETUDATAKS",
    [84] = "SETUDATAKS",
    [85] = "NAMECALLUDATA",
    [86] = "NEWCLASSMEMBER",
    [87] = "CALLFB",
    [88] = "CMPPROTO",
    [89] = "FASTPCALL",
    [90] = "NEWCLASS",
    [91] = "CONSTRUCT",
    [92] = "FINCONSTRUCT",
    [93] = "GETPRIVATEFIELD",
    [94] = "SETPRIVATEFIELD",
}

local IMPLEMENTED = {
    [2] = true,
    [3] = true,
    [4] = true,
    [5] = true,
    [6] = true,
    [7] = true,
    [8] = true,
    [13] = true,
    [14] = true,
    [15] = true,
    [16] = true,
    [17] = true,
    [18] = true,
    [21] = true,
    [22] = true,
    [23] = true,
    [24] = true,
    [25] = true,
    [26] = true,
    [27] = true,
    [28] = true,
    [29] = true,
    [30] = true,
    [31] = true,
    [32] = true,
    [33] = true,
    [34] = true,
    [35] = true,
    [36] = true,
    [37] = true,
    [38] = true,
    [49] = true,
    [50] = true,
    [51] = true,
    [52] = true,
    [56] = true,
    [57] = true,
    [65] = true,
    [81] = true,
}

local function invalid(detail: string): never
    error({ invalid = detail }, 0)
end

local function validateCode(
    code: { number },
    sizeCode: number,
    maxStack: number,
    numParams: number,
    isVararg: boolean,
    sizeK: number,
    constantKinds: { number }
)
    local pc = 1
    while pc <= sizeCode do
        local word = code[pc]
        local op = word % 256
        local name = OP_NAMES[op]
        if name == nil then
            invalid("invalid opcode " .. op)
        end
        if not IMPLEMENTED[op] then
            invalid("unimplemented opcode " .. name)
        end
        local a = math.floor(word / 256) % 256
        local b = math.floor(word / 65536) % 256
        local c = math.floor(word / 16777216) % 256
        if op ~= 65 and a >= maxStack then
            invalid("register out of range")
        end
        if op == 5 then
            local d = math.floor(word / 65536) % 65536
            if d >= 32768 then
                d -= 65536
            end
            if d < 0 or d >= sizeK then
                invalid("constant index out of range")
            end
            local kind = constantKinds[d + 1]
            if kind ~= 0 and kind ~= 1 and kind ~= 2 and kind ~= 3 then
                invalid("invalid constant for LOADK")
            end
        elseif op == 7 or op == 8 or op == 15 or op == 16 then
            if pc == sizeCode then
                invalid("missing " .. name .. " aux")
            end
            pc += 1
            local aux = code[pc]
            if aux >= sizeK then
                invalid("constant index out of range")
            end
            if constantKinds[aux + 1] ~= 3 then
                invalid(name .. " constant is not a string")
            end
        elseif op == 21 then
            if b > 0 and a + b - 1 >= maxStack then
                invalid("register out of range")
            end
            if c > 0 and a + c - 2 >= maxStack then
                invalid("register out of range")
            end
        elseif op == 22 then
            if b > 0 and a + b - 2 >= maxStack then
                invalid("register out of range")
            end
        elseif op == 65 then
            if pc ~= 1 then
                invalid("PREPVARARGS is not the first instruction")
            end
            if a ~= numParams then
                invalid("PREPVARARGS does not match numparams")
            end
        end
        if op == 3 then
            if pc + 1 + c > sizeCode then
                invalid("LOADB skip out of range")
            end
        elseif op >= 23 and op <= 26 then
            local d = math.floor(word / 65536) % 65536
            if d >= 32768 then
                d -= 65536
            end
            local target = pc + 1 + d
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
        elseif op >= 27 and op <= 32 then
            if pc == sizeCode then
                invalid("missing " .. name .. " aux")
            end
            if code[pc + 1] >= maxStack then
                invalid("register out of range")
            end
            local d = math.floor(word / 65536) % 65536
            if d >= 32768 then
                d -= 65536
            end
            local target = pc + 1 + d
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
            pc += 1
        elseif op == 56 or op == 57 then
            if a + 2 >= maxStack then
                invalid("register out of range")
            end
            local d = math.floor(word / 65536) % 65536
            if d >= 32768 then
                d -= 65536
            end
            local target = pc + 1 + d
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
        elseif op == 49 then
            if b > c or c >= maxStack then
                invalid("register out of range")
            end
        end
        pc += 1
    end
    if code[sizeCode] % 256 ~= 22 then
        invalid("proto does not end with RETURN")
    end
    if isVararg then
        if code[1] % 256 ~= 65 then
            invalid("vararg proto does not start with PREPVARARGS")
        end
    elseif code[1] % 256 == 65 then
        invalid("PREPVARARGS in a non-vararg proto")
    end
end

local function parse(blob: string): any
    local position = 2
    local length = #blob

    local function readByte(what: string): number
        if position > length then
            invalid("truncated " .. what)
        end
        local value = blob:byte(position)
        position += 1
        return value :: number
    end

    local function readVarInt(what: string): number
        local value = 0
        local scale = 1
        for _ = 1, 10 do
            local byte = readByte(what)
            value += (byte % 128) * scale
            if value > 2 ^ 53 then
                invalid("varint out of range in " .. what)
            end
            if byte < 128 then
                return value
            end
            scale *= 128
        end
        invalid("varint too long in " .. what)
    end

    local function readU32(what: string): number
        local first = readByte(what)
        local second = readByte(what)
        local third = readByte(what)
        local fourth = readByte(what)
        return first + second * 256 + third * 65536 + fourth * 16777216
    end

    local function readI32(what: string): number
        local value = readU32(what)
        if value >= 2147483648 then
            return value - 4294967296
        end
        return value
    end

    local function readF64(what: string): number
        if position + 7 > length then
            invalid("truncated " .. what)
        end
        local data = buffer.fromstring(blob:sub(position, position + 7))
        position += 8
        return buffer.readf64(data, 0)
    end

    local function readString(what: string): string
        local size = readVarInt(what .. " length")
        if size > length - position + 1 then
            invalid("truncated " .. what)
        end
        local value = blob:sub(position, position + size - 1)
        position += size
        return value
    end

    local typeVersion = readByte("type version")
    if typeVersion < 1 or typeVersion > 3 then
        invalid(string.format("unsupported type version %d", typeVersion))
    end

    local stringCount = readVarInt("string count")
    if stringCount > length then
        invalid("string count out of range")
    end
    local strings = table.create(stringCount)
    for index = 1, stringCount do
        strings[index] = readString("string table")
    end

    local function isValidStringId(id: number): boolean
        return id >= 0 and id <= #strings
    end

    if typeVersion == 3 then
        while true do
            local index = readByte("userdata type remap")
            if index == 0 then
                break
            end
            if index > 32 then
                invalid("invalid userdata type index " .. index)
            end
            local nameId = readVarInt("userdata type name")
            if not isValidStringId(nameId) or nameId == 0 then
                invalid("invalid string id")
            end
        end
    end

    local protoCount = readVarInt("proto count")
    if protoCount < 1 then
        invalid("missing main proto")
    end
    if protoCount > length then
        invalid("proto count out of range")
    end

    local protos = table.create(protoCount)
    for protoIndex = 0, protoCount - 1 do
        local size = readVarInt("proto size")
        local bodyStart = position

        local maxStack = readByte("maxstack")
        local numParams = readByte("numparams")
        local nups = readByte("nups")
        local isVarargByte = readByte("isvararg")
        local flags = readByte("flags")
        if maxStack == 0 then
            invalid("maxstack is zero")
        end
        if numParams > maxStack then
            invalid("numparams exceeds maxstack")
        end
        if isVarargByte > 1 then
            invalid("invalid isvararg flag")
        end
        local isVararg = isVarargByte == 1

        local typeInfoSize = readVarInt("type info size")
        if typeInfoSize > length - position + 1 then
            invalid("truncated type info")
        end
        position += typeInfoSize

        local sizeCode = readVarInt("code size")
        if sizeCode == 0 then
            invalid("empty proto code")
        end
        if sizeCode > (length - position + 1) // 4 then
            invalid("code size out of range")
        end
        local code = table.create(sizeCode)
        for index = 1, sizeCode do
            code[index] = readU32("instruction")
        end

        local sizeK = readVarInt("constant count")
        if sizeK > length then
            invalid("constant count out of range")
        end
        local constants = {}
        local constantKinds = {}
        for constantIndex = 1, sizeK do
            local tag = readByte("constant tag")
            constantKinds[constantIndex] = tag
            if tag == 0 then
                constants[constantIndex] = nil
            elseif tag == 1 then
                local value = readByte("boolean constant")
                if value > 1 then
                    invalid("invalid boolean constant")
                end
                constants[constantIndex] = value == 1
            elseif tag == 2 then
                constants[constantIndex] = readF64("number constant")
            elseif tag == 3 then
                local id = readVarInt("string constant")
                if not isValidStringId(id) or id == 0 then
                    invalid("invalid string id")
                end
                constants[constantIndex] = strings[id]
            else
                invalid(string.format("unsupported constant tag %d", tag))
            end
        end

        local childCount = readVarInt("child proto count")
        if childCount > length then
            invalid("child proto count out of range")
        end
        for _ = 1, childCount do
            local id = readVarInt("child proto id")
            if id >= protoIndex then
                invalid("child proto refers to a later proto")
            end
        end

        readVarInt("linedefined")
        local debugNameId = readVarInt("debugname")
        if not isValidStringId(debugNameId) then
            invalid("invalid string id")
        end
        local debugName = if debugNameId == 0 then nil else strings[debugNameId]

        local lines = nil
        local hasLineInfo = readByte("line info flag")
        if hasLineInfo == 1 then
            local logSpan = readByte("line span")
            if logSpan > 30 then
                invalid("line span out of range")
            end
            local deltas = table.create(sizeCode)
            local cumulative = 0
            for index = 1, sizeCode do
                cumulative = (cumulative + readByte("line delta")) % 256
                deltas[index] = cumulative
            end
            local span = 2 ^ logSpan
            local intervalCount = math.floor((sizeCode - 1) / span) + 1
            local baselines = table.create(intervalCount)
            local base = 0
            for index = 1, intervalCount do
                base += readI32("line baseline")
                baselines[index] = base
            end
            lines = table.create(sizeCode)
            for index = 1, sizeCode do
                local interval = math.floor((index - 1) / span) + 1
                lines[index] = baselines[interval] + deltas[index]
            end
        elseif hasLineInfo ~= 0 then
            invalid("invalid line info flag")
        end

        local hasDebugInfo = readByte("debug info flag")
        if hasDebugInfo == 1 then
            local localCount = readVarInt("local count")
            for _ = 1, localCount do
                local nameId = readVarInt("local name")
                if not isValidStringId(nameId) then
                    invalid("invalid string id")
                end
                local startpc = readVarInt("local start")
                local endpc = readVarInt("local end")
                if startpc > sizeCode or endpc > sizeCode then
                    invalid("local range out of bounds")
                end
                readByte("local register")
            end
            local upvalueCount = readVarInt("upvalue name count")
            if upvalueCount ~= nups then
                invalid("upvalue name count does not match nups")
            end
            for _ = 1, upvalueCount do
                local nameId = readVarInt("upvalue name")
                if not isValidStringId(nameId) then
                    invalid("invalid string id")
                end
            end
        elseif hasDebugInfo ~= 0 then
            invalid("invalid debug info flag")
        end

        local feedbackCount = readVarInt("feedback count")
        for _ = 1, feedbackCount do
            local kind = readByte("feedback kind")
            if kind == 0 then
                local pc = readVarInt("feedback pc")
                if pc >= sizeCode then
                    invalid("feedback pc out of range")
                end
            elseif kind == 1 then
                readVarInt("feedback shape")
            else
                invalid("invalid feedback kind " .. kind)
            end
        end

        if flags % 16 >= 8 then
            readVarInt("proto cost")
        end

        if position - bodyStart ~= size then
            invalid("proto size mismatch")
        end
        validateCode(code, sizeCode, maxStack, numParams, isVararg, sizeK, constantKinds)

        protos[protoIndex + 1] = {
            maxStack = maxStack,
            numParams = numParams,
            nups = nups,
            isVararg = isVararg,
            code = code,
            constants = constants,
            sizeK = sizeK,
            lines = lines,
            debugName = debugName,
        }
    end

    local main = readVarInt("main proto id")
    if main >= protoCount then
        invalid("main proto id out of range")
    end
    if position <= length then
        invalid("trailing bytes after module chunk")
    end
    if protos[main + 1].nups ~= 0 then
        invalid("main proto has upvalues")
    end

    return {
        protos = protos,
        main = main,
    }
end

function loader.load(blob: any): (any?, string?)
    if type(blob) ~= "string" then
        error("luae: module chunk must be a string, got " .. type(blob), 0)
    end
    if #blob < 1 then
        return nil, "luae: invalid module chunk: truncated header"
    end
    local version = blob:byte(1)
    if version ~= VERSION then
        return nil, string.format("luae: unsupported bytecode version %d (expected 14)", version)
    end
    local ok, result = pcall(parse, blob)
    if ok then
        return result
    end
    if type(result) == "table" and result.invalid ~= nil then
        return nil, "luae: invalid module chunk: " .. result.invalid
    end
    error(result, 0)
end

return loader
