-- immersive.koplugin: every file loads, nothing in it reaches the network or a shell, and what
-- it knows about audiobooks. How it looks is tested by hand in KOReader.
package.path = "plugin/immersive.koplugin/?.lua;" .. package.path
local dir, count, failed = "plugin/immersive.koplugin/", 0, 0
local function check(name, ok, got)
    count = count + 1
    if not ok then failed = failed + 1; print("FAIL " .. name .. (got ~= nil and ": " .. tostring(got) or "")) end
end
local names, used = {}, {}
for name in io.popen("ls " .. dir):lines() do if name:match("%.lua$") then names[#names + 1] = name:gsub("%.lua$", "") end end
local have = {}
for _, name in ipairs(names) do have[name] = true end
for _, name in ipairs(names) do
    local f = io.open(dir .. name .. ".lua"); local s = f:read("*a"); f:close()
    local ok, err = loadstring(s, name)
    check(name .. " loads", ok, err)
    for _, bad in ipairs{ "os%.execute", "io%.popen", 'require%("socket', 'require%("ssl', "https?://", "iptables", "httpserver" } do
        check(name .. " has no " .. bad, not s:find(bad))
    end
    for m in s:gmatch('require%("([%w_]+)"%)') do
        if m:match("^folyux_") or m:match("^immersive_") or m:match("^tindle_") then check(name .. " finds " .. m, have[m]) end
    end
    for icon in s:gmatch('UI%.icon%("([%w_]+)"') do used[icon] = name end
end
-- what the landscapes and the bookcase are drawn with
for _, name in ipairs{ "grain", "Tindle-Display.ttf", "OFL-KaiseiTokumin.txt", "walker.svg", "i-check.svg", "pine-snow.svg", "blossom.svg", "round.svg", "bare.svg",
    "d-plant.svg", "d-cat.svg", "d-lamp.svg", "d-globe.svg", "d-mug.svg", "d-clock.svg", "d-star.svg", "d-leaf.svg",
    "cabin.svg", "i-book.svg", "i-play.svg", "i-pause.svg", "Tindle-Text.ttf", "Tindle-Bold.ttf", "Tindle-Read.ttf", "OFL-ZenKakuGothicNew.txt" } do
    local f = io.open(dir .. "tindle/" .. name)
    check("drawing " .. name, f); if f then f:close() end
end
for _, name in ipairs{ "month", "clean", "light", "wifi", "list", "search", "download", "headphones", "library", "settings", "sound" } do used[name] = "main" end
for icon, name in pairs(used) do
    local f = io.open(dir .. "icons/" .. icon .. ".svg")
    check(name .. " has the icon " .. icon, f); if f then f:close() end
end

local tmp = os.tmpname(); os.remove(tmp); os.execute("mkdir -p '" .. tmp .. "/coreader'")
package.preload.datastorage = function() return { getSettingsDir = function() return tmp end } end
package.preload["libs/libkoreader-lfs"] = function()
    return { attributes = function(p) local f = io.open(p); if f then f:close(); return "file" end end }
end
local function write(name, s) local f = io.open(tmp .. "/coreader/" .. name, "w"); f:write(s); f:close() end
local asked_server = false
package.preload.coreader_ahead = function() return { inStep = function() return asked_server end, share = function(_, t) return t / 200000 end } end
local Listen = require("immersive_listen")
local book = "/mnt/us/Books/It's a Book.v2.epub"
check("no audiobook", Listen.of(book) == nil and not Listen.has(nil))
write("It's a Book.v2.words.bin", "x")
check("never started", Listen.has(book) and Listen.of(book).text == "Not started")
write("It's a Book.v2.place.lua", 'return { place = { here = 82239.38, base = 82239.38, duration = 189934.7, item = "a" } }')
check("in step only once the server has said so", not Listen.of(book).synced); asked_server = true
check("place", Listen.of(book).text == "22:50:39 of 52:45:34" and Listen.of(book).synced, Listen.of(book).text)
check("as far as KOReader says", Listen.part(book, 0.44) == 0.44 and Listen.part("/x/None.epub", 0.3) == 0.3)
write("It's a Book.v2.place.lua", 'return { place = { here = 100000, base = 100000, item = "a", turn = true } }')
check("as far as the phone is", Listen.part(book, 0.44) == 0.5, Listen.part(book, 0.44))
write("It's a Book.v2.place.lua", 'return { place = { here = 100, base = 90, item = "a" } }')
check("not sent yet", Listen.of(book).text == "0:01:40" and not Listen.of(book).synced)
write("It's a Book.v2.place.lua", "broken {")
check("a broken file does no harm", Listen.of(book).text == "Not started")
os.execute("rm -r '" .. tmp .. "'")

local Kinds = require("folyux_kinds")
check("kinds", Kinds.of("a.EPUB") == "books" and Kinds.of("a.txt") == "text" and Kinds.of("a.fb2.zip") == "books" and Kinds.of("a.png") == nil)
print(("shell: %d checks, %d failed"):format(count, failed))
os.exit(failed == 0 and 0 or 1)
