local f
do
    local g = setmetatable({}, {})
    f = function() return g end
end
print(f ~= nil)
