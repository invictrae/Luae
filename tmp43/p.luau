local t = setmetatable({}, {})
local s = setfenv
local f = function() return t end
print(f())
