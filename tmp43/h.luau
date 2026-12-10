local t = setmetatable({}, {})
local function make()
    return function() t = 1 return t end
end
local a = make()
local b = make()
print(a == b)
