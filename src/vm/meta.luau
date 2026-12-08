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

local function typeMetatable(mirror: any, kind: string): any
    if kind == "string" then
        return mirror.stringMetatable
    end
    if kind == "vector" then
        return mirror.vectorMetatable
    end
    return nil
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

function MetatableMirror:record(object: any, metatable: any)
    self.entries[object] = metatable
end

function MetatableMirror:newProxy(enabled: boolean): any
    local proxy = self.adapter.identity.newproxy(enabled)
    if enabled then
        self.entries[proxy] = self.adapter.meta.getmetatable(proxy)
    end
    return proxy
end

function MetatableMirror:cloneTable(source: any): any
    local clone = self.adapter.raw.clone(source)
    local metatable = self.entries[source]
    if metatable == nil then
        metatable = self.adapter.meta.getmetatable(source)
    end
    if metatable ~= nil then
        self.entries[clone] = metatable
    end
    return clone
end

function MetatableMirror:rawMetatable(object: any): any
    return self.entries[object]
end

function MetatableMirror:metatableFor(value: any): any
    local kind = type(value)
    if kind == "table" or kind == "userdata" then
        return self.entries[value]
    end
    return typeMetatable(self, kind)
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
    if kind == "table" or kind == "userdata" then
        local metatable = self.entries[value]
        if metatable ~= nil then
            return protectedValue(self, metatable)
        end
        return self.adapter.meta.getmetatable(value)
    end
    return protectedValue(self, typeMetatable(self, kind))
end

function MetatableMirror:typeName(value: any): string
    local kind = type(value)
    if kind == "table" or kind == "userdata" then
        return kind
    end
    local metatable = typeMetatable(self, kind)
    if metatable ~= nil then
        local name = self.adapter.raw.get(metatable, "__type")
        if type(name) == "string" then
            return name
        end
    end
    return kind
end

return meta
