local meta = {}

local MetatableMirror = {}
MetatableMirror.__index = MetatableMirror

function meta.create(adapter: any): any
    return setmetatable({
        adapter = adapter,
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

function MetatableMirror:rawMetatable(object: any): any
    return self.entries[object]
end

return meta
