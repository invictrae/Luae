local bytecode = require("../bytecode")
local loader = {}

local OP = bytecode.OP
local TAG = bytecode.CONSTANT_TAG

local function invalid(detail: string): never
    error({ invalid = detail }, 0)
end

local isFastcall = bytecode.isFastcall
local hasFastcallAux = bytecode.fastcallHasAux

local function validateCode(
    code: { number },
    sizeCode: number,
    maxStack: number,
    numParams: number,
    isVararg: boolean,
    sizeK: number,
    constantKinds: { number },
    numUpvalues: number,
    childCount: number
)
    local pc = 1
    while pc <= sizeCode do
        local word = code[pc]
        local op = word % 256
        local descriptor = bytecode.describe(op)
        if descriptor == nil then
            invalid("invalid opcode " .. op)
        end
        local name = descriptor.name
        if not descriptor.implemented then
            invalid("unimplemented opcode " .. name)
        end
        local a = math.floor(word / 256) % 256
        local b = math.floor(word / 65536) % 256
        local c = math.floor(word / 16777216) % 256
        if op ~= OP.PREPVARARGS and op ~= OP.CAPTURE and op ~= OP.JUMPX and not isFastcall(op) and a >= maxStack then
            invalid("register out of range")
        end
        if op == OP.LOADK then
            local d = bytecode.decodeD(word)
            if d < 0 or d >= sizeK then
                invalid("constant index out of range")
            end
            local kind = constantKinds[d + 1]
            if kind ~= TAG.NIL and kind ~= TAG.BOOLEAN and kind ~= TAG.NUMBER and kind ~= TAG.STRING then
                invalid("invalid constant for LOADK")
            end
        elseif
            op == OP.GETGLOBAL
            or op == OP.SETGLOBAL
            or op == OP.GETTABLEKS
            or op == OP.SETTABLEKS
            or op == OP.NAMECALL
        then
            if pc == sizeCode then
                invalid("missing " .. name .. " aux")
            end
            pc += 1
            local aux = code[pc]
            if aux >= sizeK then
                invalid("constant index out of range")
            end
            if constantKinds[aux + 1] ~= TAG.STRING then
                invalid(name .. " constant is not a string")
            end
        elseif op == OP.GETIMPORT then
            local d = bytecode.decodeD(word)
            if d < 0 or d >= sizeK then
                invalid("constant index out of range")
            end
            if constantKinds[d + 1] ~= TAG.IMPORT then
                invalid("GETIMPORT constant is not an import")
            end
            if pc == sizeCode then
                invalid("missing GETIMPORT aux")
            end
            local aux = code[pc + 1]
            local count = math.floor(aux / 2 ^ 30)
            if count < 1 or count > 3 then
                invalid("invalid import id")
            end
            for shift = 0, count - 1 do
                local id = math.floor(aux / 2 ^ (20 - 10 * shift)) % 1024
                if id >= sizeK or constantKinds[id + 1] ~= TAG.STRING then
                    invalid("GETIMPORT name is not a string constant")
                end
            end
            pc += 1
        elseif isFastcall(op) then
            local target = pc + 1 + c
            if target < 1 or target > sizeCode then
                invalid(name .. " skip out of range")
            end
            if code[target] % 256 ~= OP.CALL then
                invalid(name .. " does not target a CALL")
            end
            if hasFastcallAux(op) and pc == sizeCode then
                invalid("missing " .. name .. " aux")
            end
            if op == OP.FASTCALL1 or op == OP.FASTCALL2 or op == OP.FASTCALL2K or op == OP.FASTCALL3 then
                if b >= maxStack then
                    invalid("register out of range")
                end
            end
            if hasFastcallAux(op) then
                local aux = code[pc + 1]
                if op == OP.FASTCALL2 then
                    if aux >= maxStack then
                        invalid("register out of range")
                    end
                elseif op == OP.FASTCALL2K then
                    if aux >= sizeK then
                        invalid("constant index out of range")
                    end
                else
                    if aux % 256 >= maxStack or math.floor(aux / 256) % 256 >= maxStack then
                        invalid("register out of range")
                    end
                end
                pc += 1
            end
        elseif op == OP.GETUPVAL or op == OP.SETUPVAL then
            if b >= numUpvalues then
                invalid("upvalue index out of range")
            end
        elseif op == OP.NEWCLOSURE then
            local d = bytecode.decodeD(word)
            if d < 0 or d >= childCount then
                invalid("child proto index out of range")
            end
        elseif op == OP.CAPTURE then
            if a > 2 then
                invalid("invalid capture type")
            end
            if a ~= 2 and b >= maxStack then
                invalid("register out of range")
            end
            if a == 2 and b >= numUpvalues then
                invalid("upvalue index out of range")
            end
        elseif op == OP.NEWTABLE or op == OP.SETLIST then
            if pc == sizeCode then
                invalid("missing " .. name .. " aux")
            end
            if op == OP.SETLIST then
                if b >= maxStack then
                    invalid("register out of range")
                end
                if c > 0 and b + c - 2 >= maxStack then
                    invalid("register out of range")
                end
            end
            pc += 1
        elseif op == OP.DUPTABLE then
            local d = bytecode.decodeD(word)
            if d < 0 or d >= sizeK then
                invalid("constant index out of range")
            end
            local kind = constantKinds[d + 1]
            if kind ~= TAG.TABLE and kind ~= TAG.TABLE_WITH_CONSTANTS then
                invalid("DUPTABLE constant is not a table template")
            end
        elseif op == OP.GETVARARGS then
            if not isVararg then
                invalid("GETVARARGS in a non-vararg proto")
            end
            if b > 0 and a + b - 2 >= maxStack then
                invalid("register out of range")
            end
        elseif op == OP.CALL then
            if b > 0 and a + b - 1 >= maxStack then
                invalid("register out of range")
            end
            if c > 0 and a + c - 2 >= maxStack then
                invalid("register out of range")
            end
        elseif op == OP.RETURN then
            if b > 0 and a + b - 2 >= maxStack then
                invalid("register out of range")
            end
        elseif op == OP.PREPVARARGS then
            if pc ~= 1 then
                invalid("PREPVARARGS is not the first instruction")
            end
            if a ~= numParams then
                invalid("PREPVARARGS does not match numparams")
            end
        end
        if op == OP.LOADB then
            if pc + 1 + c > sizeCode then
                invalid("LOADB skip out of range")
            end
        elseif op == OP.JUMPX then
            local target = pc + 1 + bytecode.decodeE(word)
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
        elseif op >= OP.JUMP and op <= OP.JUMPIFNOT then
            local target = pc + 1 + bytecode.decodeD(word)
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
        elseif op >= OP.JUMPIFEQ and op <= OP.JUMPIFNOTLT then
            if pc == sizeCode then
                invalid("missing " .. name .. " aux")
            end
            if code[pc + 1] >= maxStack then
                invalid("register out of range")
            end
            local target = pc + 1 + bytecode.decodeD(word)
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
            pc += 1
        elseif bytecode.isJumpEqual(op) then
            if pc == sizeCode then
                invalid("missing " .. name .. " aux")
            end
            local index = bytecode.decodeJumpEqualAux(code[pc + 1])
            if op == OP.JUMPXEQKN then
                if index >= sizeK or constantKinds[index + 1] ~= TAG.NUMBER then
                    invalid("JUMPXEQKN constant is not a number")
                end
            elseif op == OP.JUMPXEQKS then
                if index >= sizeK or constantKinds[index + 1] ~= TAG.STRING then
                    invalid("JUMPXEQKS constant is not a string")
                end
            end
            local target = pc + 1 + bytecode.decodeD(word)
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
            pc += 1
        elseif op == OP.FORNPREP or op == OP.FORNLOOP then
            if a + 2 >= maxStack then
                invalid("register out of range")
            end
            local target = pc + 1 + bytecode.decodeD(word)
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
        elseif op == OP.FORGPREP then
            if a + 3 >= maxStack then
                invalid("register out of range")
            end
            local target = pc + 1 + bytecode.decodeD(word)
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
        elseif op == OP.FORGPREP_INEXT or op == OP.FORGPREP_NEXT then
            if a + 4 >= maxStack then
                invalid("register out of range")
            end
            local target = pc + 1 + bytecode.decodeD(word)
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
        elseif op == OP.FORGLOOP then
            if pc == sizeCode then
                invalid("missing FORGLOOP aux")
            end
            local aux = code[pc + 1]
            local count = aux % 256
            -- The high bit marks the ipairs traversal; every other bit must be the variable count.
            if count < 1 or (aux - count) % 2 ^ 31 ~= 0 then
                invalid("invalid FORGLOOP aux")
            end
            if a + 2 + count >= maxStack then
                invalid("register out of range")
            end
            local target = pc + 1 + bytecode.decodeD(word)
            if target < 1 or target > sizeCode then
                invalid("jump target out of range")
            end
            pc += 1
        elseif op == OP.DUPCLOSURE then
            local d = bytecode.decodeD(word)
            if d < 0 or d >= sizeK then
                invalid("constant index out of range")
            end
            if constantKinds[d + 1] ~= TAG.CLOSURE then
                invalid("DUPCLOSURE constant is not a closure")
            end
        elseif op == OP.CONCAT then
            if b > c or c >= maxStack then
                invalid("register out of range")
            end
        end
        pc += 1
    end
    if code[sizeCode] % 256 ~= OP.RETURN then
        invalid("proto does not end with RETURN")
    end
    if isVararg then
        if code[1] % 256 ~= OP.PREPVARARGS then
            invalid("vararg proto does not start with PREPVARARGS")
        end
    elseif code[1] % 256 == OP.PREPVARARGS then
        invalid("PREPVARARGS in a non-vararg proto")
    end
end

local MAX_METATABLE_DEPTH = 10

local function lookup(value: any, key: any): any
    for _ = 1, MAX_METATABLE_DEPTH do
        if type(value) ~= "table" then
            return nil
        end
        local result = value[key]
        if result ~= nil then
            return result
        end
        local metatable = getmetatable(value)
        if type(metatable) ~= "table" then
            return nil
        end
        local index = metatable.__index
        if type(index) ~= "table" then
            return nil
        end
        value = index
    end
    return nil
end

local function resolveImport(root: any, environment: any, constants: { any }, iid: number): any
    local count = math.floor(iid / 2 ^ 30)
    if root == nil or count < 1 or count > 3 then
        return nil
    end
    local first = constants[math.floor(iid / 2 ^ 20) % 1024 + 1]
    if type(environment) == "table" and rawget(environment, first) ~= nil then
        return nil
    end
    local value = root
    for index = 0, count - 1 do
        local id = math.floor(iid / 2 ^ (20 - 10 * index)) % 1024
        value = lookup(value, constants[id + 1])
        if value == nil then
            return nil
        end
    end
    return value
end

local function parse(blob: string, root: any, environment: any): any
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
    if typeVersion < bytecode.MIN_TYPE_VERSION or typeVersion > bytecode.MAX_TYPE_VERSION then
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

    if typeVersion == bytecode.TYPE_VERSION then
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
            if tag == TAG.NIL then
                constants[constantIndex] = nil
            elseif tag == TAG.BOOLEAN then
                local value = readByte("boolean constant")
                if value > 1 then
                    invalid("invalid boolean constant")
                end
                constants[constantIndex] = value == 1
            elseif tag == TAG.NUMBER then
                constants[constantIndex] = readF64("number constant")
            elseif tag == TAG.STRING then
                local id = readVarInt("string constant")
                if not isValidStringId(id) or id == 0 then
                    invalid("invalid string id")
                end
                constants[constantIndex] = strings[id]
            elseif tag == TAG.IMPORT then
                constants[constantIndex] = resolveImport(root, environment, constants, readU32("import id"))
            elseif tag == TAG.CLOSURE then
                local protoId = readVarInt("closure proto")
                if protoId >= protoIndex then
                    invalid("closure constant refers to a later proto")
                end
                -- The descriptor is filled in by DUPCLOSURE the first time it runs.
                constants[constantIndex] = { proto = protos[protoId + 1] }
            elseif tag == TAG.TABLE or tag == TAG.TABLE_WITH_CONSTANTS then
                local withConstants = tag == TAG.TABLE_WITH_CONSTANTS
                local keyCount = readVarInt("table key count")
                if keyCount > length then
                    invalid("table key count out of range")
                end
                local template = {}
                for _ = 1, keyCount do
                    local keyId = readVarInt("table key")
                    local key = constants[keyId + 1]
                    if type(key) ~= "string" then
                        invalid("table key is not a string constant")
                    end
                    -- A key without a filled-in value keeps upstream's 0.0 placeholder until the item loop assigns it.
                    template[key] = 0
                    if withConstants then
                        local valueId = readI32("table value")
                        if valueId >= sizeK then
                            invalid("constant index out of range")
                        end
                        if valueId >= 0 then
                            template[key] = constants[valueId + 1]
                        end
                    end
                end
                constants[constantIndex] = template
            else
                invalid(string.format("unsupported constant tag %d", tag))
            end
        end

        local childCount = readVarInt("child proto count")
        if childCount > length then
            invalid("child proto count out of range")
        end
        local childIds = table.create(childCount)
        for childIndex = 1, childCount do
            local id = readVarInt("child proto id")
            if id >= protoIndex then
                invalid("child proto refers to a later proto")
            end
            childIds[childIndex] = id
        end

        local linedefined = readVarInt("linedefined")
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
        local debugLocals = nil
        local debugUpvalues = nil
        if hasDebugInfo == 1 then
            local localCount = readVarInt("local count")
            debugLocals = table.create(localCount)
            for index = 1, localCount do
                local nameId = readVarInt("local name")
                if not isValidStringId(nameId) then
                    invalid("invalid string id")
                end
                local startpc = readVarInt("local start")
                local endpc = readVarInt("local end")
                if startpc > sizeCode or endpc > sizeCode then
                    invalid("local range out of bounds")
                end
                debugLocals[index] = {
                    name = strings[nameId],
                    startpc = startpc,
                    endpc = endpc,
                    reg = readByte("local register"),
                }
            end
            local upvalueCount = readVarInt("upvalue name count")
            if upvalueCount ~= nups then
                invalid("upvalue name count does not match nups")
            end
            debugUpvalues = table.create(upvalueCount)
            for index = 1, upvalueCount do
                local nameId = readVarInt("upvalue name")
                if not isValidStringId(nameId) then
                    invalid("invalid string id")
                end
                debugUpvalues[index] = strings[nameId]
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
        validateCode(code, sizeCode, maxStack, numParams, isVararg, sizeK, constantKinds, nups, childCount)

        protos[protoIndex + 1] = {
            maxStack = maxStack,
            numParams = numParams,
            nups = nups,
            isVararg = isVararg,
            code = code,
            constants = constants,
            sizeK = sizeK,
            childIds = childIds,
            lines = lines,
            linedefined = linedefined,
            debugName = debugName,
            debugLocals = debugLocals,
            debugUpvalues = debugUpvalues,
            typeInfoSize = typeInfoSize,
            feedbackCount = feedbackCount,
            flags = flags,
        }
    end

    for _, proto in ipairs(protos) do
        local children = table.create(#proto.childIds)
        for index, id in ipairs(proto.childIds) do
            children[index] = protos[id + 1]
        end
        proto.children = children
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

function loader.load(blob: any, root: any, environment: any): (any?, string?)
    if type(blob) ~= "string" then
        error("luae: module chunk must be a string, got " .. type(blob), 0)
    end
    if #blob < 1 then
        return nil, "luae: invalid module chunk: truncated header"
    end
    local version = blob:byte(1)
    if version ~= bytecode.VERSION then
        return nil, string.format("luae: unsupported bytecode version %d (expected %d)", version, bytecode.VERSION)
    end
    local ok, result = pcall(parse, blob, root, environment)
    if ok then
        return result
    end
    if type(result) == "table" and result.invalid ~= nil then
        return nil, "luae: invalid module chunk: " .. result.invalid
    end
    error(result, 0)
end

return loader
