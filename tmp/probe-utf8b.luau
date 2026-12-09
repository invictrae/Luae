local s = "汉字/漢字"
print("len", utf8.len(s))
print("offsets", utf8.offset(s, 1), utf8.offset(s, 2), utf8.offset(s, 3), utf8.offset(s, 4), utf8.offset(s, 5), utf8.offset(s, 6))
print("neg", utf8.offset(s, -1), utf8.offset(s, -2), utf8.offset(s, -5), utf8.offset(s, -6))
print("zero", utf8.offset(s, 0, 1), utf8.offset(s, 0, 2), utf8.offset(s, 0, 4), utf8.offset(s, 0, 13))
local a, b = utf8.len("abc\227def")
print("bad1", a, b)
print("bad2", utf8.len("\244\159\191"))
print("bad3", utf8.len("汉字\128"))
print("bad4", utf8.len("hel\128lo"))
print("charpat", utf8.charpattern == "[\0-\127\194-\244][\128-\191]*")
local parts = {}
for position, code in utf8.codes("αλφ") do
    parts[#parts + 1] = position .. ":" .. code
end
print("codes", table.concat(parts, ","))
print("codes-empty", utf8.codes("")("", 2), utf8.codes("")("", -1))
local offsets = {}
for c in string.gmatch("aé", utf8.charpattern) do
    offsets[#offsets + 1] = #c
end
print("gmatch", table.concat(offsets, ","))
for _, count in { 7997, 7998 } do
    local ok, err = pcall(utf8.codepoint, string.rep("a", count), 1, -1)
    print("stack", count, ok, err)
end
print("surrogate", pcall(utf8.codepoint, "\u{D800}"), #utf8.char(0xD800), utf8.codepoint("\u{D7FF}"), utf8.codepoint("\u{E000}"))
print("codepoint-aie", utf8.codepoint("áéí\128", 1, 6))
print("invalid", pcall(utf8.codepoint, "áéí\128", 1, 7))
print("char", utf8.char(0, 97, 98, 99, 1) == "\0abc\1", utf8.codepoint(utf8.char(0x10FFFF)))
print("char-errors", pcall(utf8.char, -1), pcall(utf8.char, 0x110000))
local f = utf8.codes("ab\xff")
print("codes-invalid", pcall(function()
    for _ in f do end
end))
print("num", utf8.len(123), utf8.char("97"))
print("codepoint-default-j", utf8.codepoint("abc", 2, 2), utf8.codepoint("abc", 2))
