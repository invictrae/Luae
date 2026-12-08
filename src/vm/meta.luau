local meta = {}

local MetatableMirror = {}
MetatableMirror.__index = MetatableMirror

local function protectedValue(mirror: any, metatable: any): any
    if metatable == nil then
        return nil
    end
    local value = mirror.adapter.raw.get(metatable, "__metatable")
    if value ~= nil then
        return value
    end
    return metatable
end

function meta.create(adapter: any, stringMetatable: any, vectorMetatable: any): any
    return setmetatable({
        adapter = adapter,
        stringMetatable = stringMetatable,
        vectorMetatable = vectorMetatable,
        entries = setmetatable({}, { __mode = "kv" }),
    }, MetatableMirror)
end

function MetatableMirror:setMetatable(object: any, metatable: any)
    self.adapter.meta.setmetatable(object, metatable)
    if metatable == nil then
        self.entries[object] = nil
    else
        self.entries[object] = metatable
    end
end

-- Objects whose metatable the host already installed, such as a fresh newproxy, are recorded without a second install.
function MetatableMirror:record(object: any, metatable: any)
    self.entries[object] = metatable
end

function MetatableMirror:rawMetatable(object: any): any
    return self.entries[object]
end

-- The dispatch metatable is the object's own for tables and userdata, the VM-owned one for strings and vectors.
function MetatableMirror:metatableFor(value: any): any
    local kind = type(value)
    if kind == "string" then
        return self.stringMetatable
    end
    if kind == "vector" then
        return self.vectorMetatable
    end
    if kind == "table" or kind == "userdata" then
        return self.entries[value]
    end
    return nil
end

function MetatableMirror:metamethod(value: any, name: string): any
    local metatable = self:metatableFor(value)
    if metatable == nil then
        return nil
    end
    return self.adapter.raw.get(metatable, name)
end

function MetatableMirror:getMetatable(value: any): any
    local kind = type(value)
    if kind == "string" then
        return protectedValue(self, self.stringMetatable)
    end
    if kind == "vector" then
        return protectedValue(self, self.vectorMetatable)
    end
    local metatable = self.entries[value]
    if metatable ~= nil then
        return protectedValue(self, metatable)
    end
    return self.adapter.meta.getmetatable(value)
end

function MetatableMirror:typeName(value: any): string
    local kind = type(value)
    if kind == "userdata" or kind == "table" then
        return kind
    end
    local metatable = if kind == "string"
        then self.stringMetatable
        elseif kind == "vector" then self.vectorMetatable
        else nil
    if metatable ~= nil then
        local name = self.adapter.raw.get(metatable, "__type")
        if type(name) == "string" then
            return name
        end
    end
    return kind
end

return meta
