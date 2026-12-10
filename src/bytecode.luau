-- The v14 bytecode vocabulary shared by the compiler and the VM.

local bytecode = {}

bytecode.VERSION = 14
bytecode.TYPE_VERSION = 3
bytecode.MIN_TYPE_VERSION = 1
bytecode.MAX_TYPE_VERSION = 3

bytecode.MAX_STACK = 255
bytecode.MAX_CONSTANT = 2 ^ 23
bytecode.MAX_INSTRUCTION = 1000000000

bytecode.CONSTANT_TAG = {
    NIL = 0,
    BOOLEAN = 1,
    NUMBER = 2,
    STRING = 3,
    IMPORT = 4,
    TABLE = 5,
    CLOSURE = 6,
    TABLE_WITH_CONSTANTS = 8,
}

local DEFINITIONS = {
    NOP = { id = 0 },
    BREAK = { id = 1 },
    LOADNIL = { id = 2, form = "ABC", aux = false, implemented = true },
    LOADB = { id = 3, form = "ABC", aux = false, implemented = true },
    LOADN = { id = 4, form = "AD", aux = false, implemented = true },
    LOADK = { id = 5, form = "AD", aux = false, implemented = true },
    MOVE = { id = 6, form = "ABC", aux = false, implemented = true },
    GETGLOBAL = { id = 7, form = "AD", aux = true, implemented = true },
    SETGLOBAL = { id = 8, form = "AD", aux = true, implemented = true },
    GETUPVAL = { id = 9, form = "ABC", aux = false, implemented = true },
    SETUPVAL = { id = 10, form = "ABC", aux = false, implemented = true },
    CLOSEUPVALS = { id = 11, form = "ABC", aux = false, implemented = true },
    GETIMPORT = { id = 12, form = "AD", aux = true, implemented = true },
    GETTABLE = { id = 13, form = "ABC", aux = false, implemented = true },
    SETTABLE = { id = 14, form = "ABC", aux = false, implemented = true },
    GETTABLEKS = { id = 15, form = "ABC", aux = true, implemented = true },
    SETTABLEKS = { id = 16, form = "ABC", aux = true, implemented = true },
    GETTABLEN = { id = 17, form = "ABC", aux = false, implemented = true },
    SETTABLEN = { id = 18, form = "ABC", aux = false, implemented = true },
    NEWCLOSURE = { id = 19, form = "AD", aux = false, implemented = true },
    NAMECALL = { id = 20, form = "ABC", aux = true, implemented = true },
    CALL = { id = 21, form = "ABC", aux = false, implemented = true },
    RETURN = { id = 22, form = "ABC", aux = false, implemented = true },
    JUMP = { id = 23, form = "AD", aux = false, implemented = true },
    JUMPBACK = { id = 24, form = "AD", aux = false, implemented = true },
    JUMPIF = { id = 25, form = "AD", aux = false, implemented = true },
    JUMPIFNOT = { id = 26, form = "AD", aux = false, implemented = true },
    JUMPIFEQ = { id = 27, form = "AD", aux = true, implemented = true },
    JUMPIFLE = { id = 28, form = "AD", aux = true, implemented = true },
    JUMPIFLT = { id = 29, form = "AD", aux = true, implemented = true },
    JUMPIFNOTEQ = { id = 30, form = "AD", aux = true, implemented = true },
    JUMPIFNOTLE = { id = 31, form = "AD", aux = true, implemented = true },
    JUMPIFNOTLT = { id = 32, form = "AD", aux = true, implemented = true },
    ADD = { id = 33, form = "ABC", aux = false, implemented = true },
    SUB = { id = 34, form = "ABC", aux = false, implemented = true },
    MUL = { id = 35, form = "ABC", aux = false, implemented = true },
    DIV = { id = 36, form = "ABC", aux = false, implemented = true },
    MOD = { id = 37, form = "ABC", aux = false, implemented = true },
    POW = { id = 38, form = "ABC", aux = false, implemented = true },
    ADDK = { id = 39 },
    SUBK = { id = 40 },
    MULK = { id = 41 },
    DIVK = { id = 42 },
    MODK = { id = 43 },
    POWK = { id = 44 },
    AND = { id = 45 },
    OR = { id = 46 },
    ANDK = { id = 47 },
    ORK = { id = 48 },
    CONCAT = { id = 49, form = "ABC", aux = false, implemented = true },
    NOT = { id = 50, form = "ABC", aux = false, implemented = true },
    MINUS = { id = 51, form = "ABC", aux = false, implemented = true },
    LENGTH = { id = 52, form = "ABC", aux = false, implemented = true },
    NEWTABLE = { id = 53, form = "ABC", aux = true, implemented = true },
    DUPTABLE = { id = 54, form = "AD", aux = false, implemented = true },
    SETLIST = { id = 55, form = "ABC", aux = true, implemented = true },
    FORNPREP = { id = 56, form = "AD", aux = false, implemented = true },
    FORNLOOP = { id = 57, form = "AD", aux = false, implemented = true },
    FORGLOOP = { id = 58, form = "AD", aux = true, implemented = true },
    FORGPREP_INEXT = { id = 59, form = "AD", aux = false, implemented = true },
    FASTCALL3 = { id = 60, form = "ABC", aux = true, implemented = true },
    FORGPREP_NEXT = { id = 61, form = "AD", aux = false, implemented = true },
    NATIVECALL = { id = 62 },
    GETVARARGS = { id = 63, form = "ABC", aux = false, implemented = true },
    DUPCLOSURE = { id = 64, form = "AD", aux = false, implemented = true },
    PREPVARARGS = { id = 65, form = "ABC", aux = false, implemented = true },
    LOADKX = { id = 66 },
    JUMPX = { id = 67, form = "E", aux = false, implemented = true },
    FASTCALL = { id = 68, form = "ABC", aux = false, implemented = true },
    COVERAGE = { id = 69 },
    CAPTURE = { id = 70, form = "ABC", aux = false, implemented = true },
    SUBRK = { id = 71 },
    DIVRK = { id = 72 },
    FASTCALL1 = { id = 73, form = "ABC", aux = false, implemented = true },
    FASTCALL2 = { id = 74, form = "ABC", aux = true, implemented = true },
    FASTCALL2K = { id = 75, form = "ABC", aux = true, implemented = true },
    FORGPREP = { id = 76, form = "AD", aux = false, implemented = true },
    JUMPXEQKNIL = { id = 77, form = "AD", aux = true, implemented = true },
    JUMPXEQKB = { id = 78, form = "AD", aux = true, implemented = true },
    JUMPXEQKN = { id = 79, form = "AD", aux = true, implemented = true },
    JUMPXEQKS = { id = 80, form = "AD", aux = true, implemented = true },
    IDIV = { id = 81, form = "ABC", aux = false, implemented = true },
    IDIVK = { id = 82 },
    GETUDATAKS = { id = 83 },
    SETUDATAKS = { id = 84 },
    NAMECALLUDATA = { id = 85 },
    NEWCLASSMEMBER = { id = 86 },
    CALLFB = { id = 87 },
    CMPPROTO = { id = 88 },
    FASTPCALL = { id = 89, form = "ABC", aux = false, implemented = true },
    NEWCLASS = { id = 90 },
    CONSTRUCT = { id = 91 },
    FINCONSTRUCT = { id = 92 },
    GETPRIVATEFIELD = { id = 93 },
    SETPRIVATEFIELD = { id = 94 },
}

local OP = {}
local INSTRUCTIONS = {}
for name, descriptor in pairs(DEFINITIONS) do
    descriptor.name = name
    descriptor.implemented = descriptor.implemented == true
    OP[name] = descriptor.id
    INSTRUCTIONS[descriptor.id + 1] = descriptor
end

bytecode.OP = OP

function bytecode.isFastcall(op: number): boolean
    return op == OP.FASTCALL
        or op == OP.FASTCALL1
        or op == OP.FASTCALL2
        or op == OP.FASTCALL2K
        or op == OP.FASTCALL3
        or op == OP.FASTPCALL
end

function bytecode.fastcallHasAux(op: number): boolean
    return op == OP.FASTCALL2 or op == OP.FASTCALL2K or op == OP.FASTCALL3
end

bytecode.CAPTURE = {
    VAL = 0,
    REF = 1,
    UPVAL = 2,
}

-- FORGLOOP aux: the loop variable count in the low byte and the ipairs traversal flag in the high bit.
bytecode.FORGLOOP_IPAIRS_BIT = 2147483648

-- JUMPXEQK aux: a 24-bit constant index with the negation flag in the high bit.
bytecode.JUMP_EQUAL_CONSTANT_MASK = 16777215
bytecode.JUMP_EQUAL_NOT_BIT = 2147483648

function bytecode.isJumpEqual(op: number): boolean
    return op >= OP.JUMPXEQKNIL and op <= OP.JUMPXEQKS
end

function bytecode.encodeJumpEqualAux(index: number, negated: boolean): number
    return index + (if negated then bytecode.JUMP_EQUAL_NOT_BIT else 0)
end

function bytecode.decodeJumpEqualAux(aux: number): (number, boolean)
    return aux % (bytecode.JUMP_EQUAL_CONSTANT_MASK + 1), aux >= bytecode.JUMP_EQUAL_NOT_BIT
end

function bytecode.describe(op: number): any?
    return INSTRUCTIONS[op + 1]
end

function bytecode.decodeD(word: number): number
    local d = math.floor(word / 65536) % 65536
    if d >= 32768 then
        return d - 65536
    end
    return d
end

function bytecode.decodeE(word: number): number
    local e = math.floor(word / 256)
    if e >= 8388608 then
        return e - 16777216
    end
    return e
end

return bytecode
