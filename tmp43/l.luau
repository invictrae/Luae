local t = { 1, 2, 3 }
for i, v in ipairs(t) do print(i, v) end
for k, v in pairs(t) do print(k, v) end
for k in pairs(t) do print(k) end
for i in ipairs(t) do print(i) end
