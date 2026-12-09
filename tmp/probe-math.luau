local function show(label, f)
    local ok, err = pcall(f)
    print(label, ok, err)
end

show("abs-noarg", function() return math.abs() end)
show("abs-table", function() return math.abs({}) end)
show("abs-string", function() return math.abs(" 4 ") end)
show("min-noarg", function() return math.min() end)
show("fmod-2nd", function() return math.fmod(3) end)
show("ldexp-nonint", function() return math.ldexp(1.5, 1.9) end)
show("frexp-noarg", function() return math.frexp() end)
show("clamp-order", function() return math.clamp(1, 2, 1) end)
show("clamp-nan", function() return math.clamp(1, 0/0, 1) end)
show("noise-noarg", function() return math.noise() end)
show("noise-bad2", function() return math.noise(1, {}) end)
show("noise-nil2", function() return math.noise(0.5, nil, nil) end)
show("noise-string", function() return math.noise("0.5", "0.5") end)
show("random0", function() return math.random(0) end)
show("random3", function() return math.random(1, 2, 3) end)
show("random-range", function() return math.random(5, 1) end)
show("random-too-large", function() return math.random(-2147483648, 2147483647) end)
show("randomseed-noarg", function() return select("#", math.randomseed()) end)
show("randomseed-two", function() return select("#", math.randomseed(1, 2)) end)
show("randomseed-float", function() return math.randomseed(1.9) end)

local function seq(seed, what)
    math.randomseed(seed)
    local parts = {}
    for i = 1, 6 do
        local value = if what == 0 then math.random() elseif what == 1 then math.random(10) else math.random(-5, 5)
        parts[i] = tostring(value)
    end
    print("seq", seed, what, table.concat(parts, ","))
end
for _, seed in { 0, 1, 42, -1, 2147483647 } do
    seq(seed, 0)
end
for _, seed in { 0, 1, 42 } do
    seq(seed, 1)
    seq(seed, 2)
end

print("sign-negzero", tostring(1 / math.sign(-0.0)))
print("round-negzero", tostring(1 / math.round(-0.0)))
print("lerp-t1", tostring(math.lerp(0.1, 1/0, 1)))
print("map-div0", tostring(math.map(1, 1, 1, 0, 2)))
print("tostring-nan", tostring(math.nan), tostring(math.pow(-2, 0.5)))
print("constants", string.format("%.17g %.17g %.17g %.17g %.17g %.17g %.17g", math.pi, math.huge, math.e, math.phi, math.sqrt2, math.tau, math.nan))
print("noise", math.noise(455.7204209769105, 340.80410508750134, 121.80087666537628))
print("fmod-inf", tostring(math.fmod(1/0, 2)), tostring(math.fmod(2, 0)))
print("abs-nan", tostring(math.abs(0/0)))
print("max-nan", tostring(math.max(0/0, 2)), tostring(math.max(2, 0/0)))
