local hostPrint = print

-- selene's Luau definitions predate host vector members.
local hostVector: any = vector

return {
    raw = {
        get = rawget,
        set = rawset,
        len = rawlen,
        next = next,
        create = table.create,
        freeze = table.freeze,
        isfrozen = table.isfrozen,
        clear = table.clear,
        clone = table.clone,
    },
    string = {
        byte = string.byte,
        char = string.char,
        sub = string.sub,
        len = string.len,
        rep = string.rep,
        lower = string.lower,
        upper = string.upper,
        reverse = string.reverse,
        find = string.find,
    },
    number = {
        tonumber = tonumber,
        tostring = tostring,
    },
    format = {
        format = string.format,
    },
    bit = {
        band = bit32.band,
        bor = bit32.bor,
        bxor = bit32.bxor,
        bnot = bit32.bnot,
        lshift = bit32.lshift,
        rshift = bit32.rshift,
        lrotate = bit32.lrotate,
        rrotate = bit32.rrotate,
        byteswap = bit32.byteswap,
    },
    math = {
        abs = math.abs,
        acos = math.acos,
        asin = math.asin,
        atan = math.atan,
        atan2 = math.atan2,
        ceil = math.ceil,
        clamp = math.clamp,
        cos = math.cos,
        cosh = math.cosh,
        deg = math.deg,
        exp = math.exp,
        floor = math.floor,
        fmod = math.fmod,
        frexp = math.frexp,
        huge = math.huge,
        ldexp = math.ldexp,
        log = math.log,
        log10 = math.log10,
        max = math.max,
        min = math.min,
        modf = math.modf,
        noise = math.noise,
        pi = math.pi,
        pow = math.pow,
        rad = math.rad,
        round = math.round,
        sign = math.sign,
        sin = math.sin,
        sinh = math.sinh,
        sqrt = math.sqrt,
        tan = math.tan,
        tanh = math.tanh,
    },
    os = {
        clock = os.clock,
        date = os.date,
        time = os.time,
        difftime = os.difftime,
    },
    buffer = {
        create = buffer.create,
        fromstring = buffer.fromstring,
        tostring = buffer.tostring,
        len = buffer.len,
        copy = buffer.copy,
        fill = buffer.fill,
        readf32 = buffer.readf32,
        readf64 = buffer.readf64,
        readi8 = buffer.readi8,
        readi16 = buffer.readi16,
        readi32 = buffer.readi32,
        readstring = buffer.readstring,
        readu8 = buffer.readu8,
        readu16 = buffer.readu16,
        readu32 = buffer.readu32,
        writef32 = buffer.writef32,
        writef64 = buffer.writef64,
        writei8 = buffer.writei8,
        writei16 = buffer.writei16,
        writei32 = buffer.writei32,
        writestring = buffer.writestring,
        writeu8 = buffer.writeu8,
        writeu16 = buffer.writeu16,
        writeu32 = buffer.writeu32,
    },
    vector = {
        create = vector.create,
        magnitude = vector.magnitude,
        normalize = vector.normalize,
        cross = vector.cross,
        dot = vector.dot,
        angle = vector.angle,
        floor = vector.floor,
        ceil = vector.ceil,
        abs = vector.abs,
        sign = vector.sign,
        clamp = vector.clamp,
        max = vector.max,
        min = vector.min,
        zero = vector.zero,
        one = vector.one,
        lerp = hostVector.lerp,
        component = function(value: any, axis: string): number
            if axis == "x" then
                return value.x
            elseif axis == "y" then
                return value.y
            end
            return value.z
        end,
        add = function(left: any, right: any): any
            return left + right
        end,
        sub = function(left: any, right: any): any
            return left - right
        end,
        mul = function(left: any, right: any): any
            return left * right
        end,
        div = function(left: any, right: any): any
            return left / right
        end,
        idiv = function(left: any, right: any): any
            return left // right
        end,
        unm = function(value: any): any
            return -value
        end,
    },
    gc = {
        count = function(): number
            return collectgarbage("count") :: number
        end,
    },
    identity = {
        newproxy = newproxy,
    },
    output = {
        -- shortcut: stdio.write yields in a VM thread and print writes whole lines, upgrade for partial output.
        write = function(text: string)
            hostPrint(if text:sub(-1) == "\n" then text:sub(1, -2) else text)
        end,
    },
    thread = {
        create = coroutine.create,
        resume = coroutine.resume,
        yield = coroutine.yield,
        status = coroutine.status,
        running = coroutine.running,
    },
    meta = {
        setmetatable = setmetatable,
        getmetatable = getmetatable,
    },
}
