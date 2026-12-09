local function show(label, f)
    local ok, err = pcall(f)
    print(label, ok, err)
end

show("band-noarg", function() return bit32.band() end)
show("band-table", function() return bit32.band({}) end)
show("band-string", function() return bit32.band("0x10") end)
show("lshift-1arg", function() return bit32.lshift(1) end)
show("lshift-table", function() return bit32.lshift(1, {}) end)
show("extract-neg", function() return bit32.extract(0, -1) end)
show("extract-32", function() return bit32.extract(0, 32) end)
show("extract-w0", function() return bit32.extract(0, 0, 0) end)
show("extract-w33", function() return bit32.extract(0, 0, 33) end)
show("extract-31-2", function() return bit32.extract(0, 31, 2) end)
show("extract-string-bit", function() return bit32.extract("42", 1, 3) end)
show("band-nan", function() return bit32.band(0 / 0) end)
show("band-inf", function() return bit32.band(1 / 0) end)
show("band-2^63", function() return bit32.band(2^63) end)
show("band-neg2^63", function() return bit32.band(-2^63) end)
show("band-2^53", function() return bit32.band(2^53) end)
show("lshift-frac", function() return bit32.lshift(1, 1.9) end)
show("band-str-bad", function() return bit32.band("x") end)

show("utf8-char-neg", function() return utf8.char(-1) end)
show("utf8-char-big", function() return utf8.char(0x110000) end)
show("utf8-char-str", function() return utf8.char("97") end)
show("utf8-len-init", function() return utf8.len("abc", 0) end)
show("utf8-len-final", function() return utf8.len("abc", 1, 4) end)
show("utf8-len-negfinal", function() return utf8.len("abc", 1, -4) end)
show("utf8-len-bad", function() return utf8.len("ab\xff") end)
show("utf8-len-badpos", function() return utf8.len("ab\xff") end)
show("utf8-codepoint-out", function() return utf8.codepoint("abc", 4) end)
show("utf8-codepoint-out2", function() return utf8.codepoint("abc", 0) end)
show("utf8-codepoint-jout", function() return utf8.codepoint("abc", 1, 4) end)
show("utf8-codepoint-neg", function() return utf8.codepoint("abc", -4) end)
show("utf8-codepoint-invalid", function() return utf8.codepoint("ab\xff") end)
show("utf8-offset-pos", function() return utf8.offset("abc", 1, 5) end)
show("utf8-offset-cont", function() return utf8.offset("abc", 1, 2) end)
show("utf8-offset-question", function() return utf8.offset("\x80", 1) end)
show("utf8-offset-nil", function() return utf8.offset("alo", 5) end)
show("utf8-codes-nostr", function() return utf8.codes() end)
show("utf8-codes-num", function() return utf8.codes(123) end)
show("utf8-codes-invalid", function()
    for _ in utf8.codes("ab\xff") do end
end)
show("utf8-iter-badarg", function()
    local f = utf8.codes("")
    return f("", 2), f("", -1), f("", math.mininteger)
end)
show("utf8-codepoint-big", function() return utf8.codepoint(string.rep("a", 8000)) end)
show("utf8-charpattern-bytes", function()
    local parts = {}
    for i = 1, #utf8.charpattern do
        parts[i] = string.byte(utf8.charpattern, i)
    end
    return table.concat(parts, ",")
end)
show("utf8-len-string-num", function() return utf8.len(123) end)
show("utf8-char-noargs", function() return #utf8.char() end)
print("fieldnames", table.concat((function()
    local names = {}
    for key in pairs(utf8) do
        names[#names + 1] = key
    end
    table.sort(names)
    return names
end)(), ","))
print("bitnames", table.concat((function()
    local names = {}
    for key in pairs(bit32) do
        names[#names + 1] = key
    end
    table.sort(names)
    return names
end)(), ","))
print("mathnames", table.concat((function()
    local names = {}
    for key in pairs(math) do
        names[#names + 1] = key
    end
    table.sort(names)
    return names
end)(), ","))
