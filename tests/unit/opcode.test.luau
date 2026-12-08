local bytecode = require("../../src/bytecode")

local seenNames = {}
local count = 0
for op = 0, 255 do
    local descriptor = bytecode.describe(op)
    if descriptor ~= nil then
        count += 1
        assert(
            descriptor.id == op,
            string.format("descriptor %s is at slot %d with id %d", descriptor.name, op, descriptor.id)
        )
        assert(type(descriptor.name) == "string" and descriptor.name ~= "", "an instruction has no name")
        assert(seenNames[descriptor.name] == nil, "duplicate instruction name " .. descriptor.name)
        seenNames[descriptor.name] = true
        assert(bytecode.OP[descriptor.name] == descriptor.id, "OP and describe disagree for " .. descriptor.name)
        assert(type(descriptor.implemented) == "boolean", "implementation status is missing for " .. descriptor.name)
        if descriptor.implemented then
            assert(
                descriptor.form == "ABC" or descriptor.form == "AD" or descriptor.form == "E",
                "invalid form for " .. descriptor.name
            )
            assert(type(descriptor.aux) == "boolean", "aux presence is missing for " .. descriptor.name)
        end
    end
end
assert(count == 95, "expected 95 v14 instructions, got " .. count)

for name, id in pairs(bytecode.OP) do
    local descriptor = bytecode.describe(id)
    assert(descriptor ~= nil, "OP entry " .. name .. " has no descriptor")
    assert(descriptor.name == name, "OP entry " .. name .. " describes as " .. descriptor.name)
end

assert(bytecode.decodeD(0) == 0, "decodeD changed zero")
assert(bytecode.decodeD(32767 * 65536) == 32767, "decodeD changed the positive boundary")
assert(bytecode.decodeD(32768 * 65536) == -32768, "decodeD changed the negative boundary")
assert(bytecode.decodeD(65535 * 65536) == -1, "decodeD changed negative one")
assert(bytecode.decodeD(65535 * 65536 + 0x1234) == -1, "decodeD mixed in the low bits")

print("opcode: ok")
