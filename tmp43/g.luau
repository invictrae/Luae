local t = setmetatable({}, {})
local function make()
    return function() return t end
end
local a = make()
local b = make()
print(a == b, a() == t)
