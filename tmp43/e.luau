local function outer()
    return function() return 1 end, function() return 1 end
end
local a, b = outer()
print(a == b)
