local t = { 1 }
local j = getfenv
for k, v in next, t do print(k, v) end
for k, v in pairs(t) do print(k, v) end
