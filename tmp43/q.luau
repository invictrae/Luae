local ipairs = function(t) return next, t end
local t = { 1 }
for i, v in ipairs(t) do print(i, v) end
