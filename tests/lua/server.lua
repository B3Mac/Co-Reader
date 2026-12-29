-- coreader_server.lua: what is made of Audiobookshelf's answers, and the books on the Kindle.
package.path = "plugin/coreader.koplugin/?.lua;" .. package.path
local count, failed = 0, 0
local function check(name, ok, got)
    count = count + 1
    if not ok then failed = failed + 1; print("FAIL " .. name .. (got ~= nil and ": " .. tostring(got) or "")) end
end
local null = newproxy and newproxy() or io.stdout -- JSON's null, as rapidjson gives it
local S = require("coreader_server")

for from, to in pairs{
    ["Dune: Deluxe Edition"] = "Dune - Deluxe Edition", ["AC/DC"] = "AC-DC", ['Who? "Me" <now> 1*2'] = "Who Me now 12", ["  .hidden. "] = "hidden",
    ["It's a Book"] = "It's a Book", ["Trailing..."] = "Trailing", ["???"] = "Book", [""] = "Book", ["A\nB\tC"] = "A B C", ["a|b\\c"] = "a-b-c",
    ["Of Kings and Ash [2025]"] = "Of Kings and Ash [2025]",
} do check("file name of " .. from, S.fileName(from) == to, S.fileName(from)) end
local long = S.fileName(("é"):rep(80))
check("a long name ends with a whole letter", #long == 100 and long == ("é"):rep(50), #long)
for _, t in ipairs{
    { "The Hobbit: Illustrated", "the hobbit", true }, { "Dune (Unabridged)", "Dune", true }, { "Of Kings and Ash [2025]", "Of Kings & Ash", true },
    { "Fellowship of the Ring (The Lord of the Rings, Book 1), The", "The Fellowship of the Ring", true }, { "A Study in Scarlet", "Study in Scarlet, A", true },
    { "Eye of the Bedlam Bride: Dungeon Crawler Carl Book 6, The", "The Eye of the Bedlam Bride", true },
    { "All Systems Red (Kindle Single): The Murderbot Diaries", "All Systems Red", true },
    { "The Lord of the Rings: The Two Towers", "The Lord of the Rings: The Return of the King", false }, { "The Stand", "Stand By Me", false },
    { "The", "A", false }, { "", "", false }, { "[x]", "(y)", false }, { "Theory", "ory", false }, { "Dungeon Crawler Carl", "Dungeon Crawler Carl: Book 2", true },
} do check("same title: " .. t[1] .. " / " .. t[2], S.sameTitle(t[1], t[2]) == t[3]) end
check("lengths", S.lengthText(40 * 60) == "40 min" and S.lengthText(189934) == "52 h 46 min", S.lengthText(189934))
check("sizes", S.sizeText(1.52e9) == "1.5 GB" and S.sizeText(3.4e8) == "340 MB" and S.sizeText(10) == "1 KB")

local function file(ino, name, size) return { ino = ino, metadata = { filename = name, size = size }, fileType = "x" } end
local function item(t)
    t.id, t.mediaType = t.id or "i1", "book"
    t.media = t.media or {}
    t.media.metadata = t.media.metadata or { title = "A Book", authorName = "Somebody" }
    return t
end
local row = S.row(item{ media = { duration = 100, size = 5, ebookFormat = "epub" } })
check("row", row.title == "A Book" and row.author == "Somebody" and row.seconds == 100 and row.ebook == "epub")
row = S.row{ id = "x", media = { metadata = { title = null, authorName = null }, duration = null, size = null, ebookFormat = null } }
check("row of nulls", row.title == "?" and row.author == nil and row.seconds == 0 and row.ebook == nil)
check("no podcasts, no nonsense", S.row{ id = "x", mediaType = "podcast" } == nil and S.row{} == nil and S.row(null) == nil and S.book{} == nil)

local b = S.book(item{
    userMediaProgress = { currentTime = 189.5 },
    media = { duration = 300, audioFiles = {
        { index = 2, ino = "12", duration = 100, metadata = { filename = "b.MP3", size = 20 } },
        { index = 1, ino = "11", duration = 200, metadata = { filename = "a.mp3", size = 10 } },
        { index = 3, ino = "13", duration = 50, exclude = true, metadata = { filename = "c.mp3", size = 30 } },
    }, ebookFile = null },
    libraryFiles = { file("20", "._A Book.epub", 4), file("21", "A Book.azw3", 9), file("22", "A Book.epub", 1000), file("23", "A Book.words.txt", 50), file("24", "A Book.words.bin", 40), file("25", "Other.words.txt", 7) },
})
check("audio in order, without what is left out", #b.audio == 2 and b.audio[1].ino == "11" and b.audio[2].ext == "mp3")
check("the epub, not the Mac's shadow of it or another format", b.epub and b.epub.ino == "22")
check("timing files only as a pair", b.words.txt.ino == "23" and b.words.bin.ino == "24")
check("total", b.total == 10 + 20 + 1000 + 50 + 40, b.total)
check("place", b.at == 189.5)
check("job", S.job(b, "A Book") == "item i1\nname A Book\nat 190\nepub 22 1000\nwords txt 23 50\nwords bin 24 40\naudio 11 10 200.000000 mp3\naudio 12 20 100.000000 mp3\n", S.job(b, "A Book"))
check("job without what is there", not S.job(b, "A Book", { epub = true, words = true }):find("epub") and not S.job(b, "A Book", { words = true }):find("words"))
b = S.book(item{ media = { duration = 1, audioFiles = { { index = 1, ino = "1", duration = 1, metadata = { filename = "a.wma", size = 8 } } } } })
check("sound the player can't read", b.unplayable == "wma" and #b.audio == 0 and b.total == 0)
b = S.book(item{ media = { ebookFile = file("5", "x.epub", 3) } })
check("a book without audio", b.epub.ino == "5" and #b.audio == 0 and b.at == 0)
b = S.book(item{ media = { duration = 2, audioFiles = { { index = 1, ino = "1", duration = 70000.5, metadata = { filename = "a.m4b", size = 2125110000 } } } } })
check("big numbers stay whole", S.job(b, "N"):find("audio 1 2125110000 70000.500000 m4b", 1, true), S.job(b, "N"))

------------------------------------------------------------------ files on the Kindle, in a made-up one
local tmp = os.tmpname(); os.remove(tmp)
os.execute("mkdir -p '" .. tmp .. "/settings/coreader' '" .. tmp .. "/audiobooks/One' '" .. tmp .. "/audiobooks/Two' '" .. tmp .. "/audiobooks/mine'")
S.setDirs(tmp .. "/", tmp .. "/audiobooks", tmp .. "/Books")
local events, later, now = {}, {}, 0
local lfs = {
    dir = function(d) local p = io.popen("ls -a '" .. d .. "' 2>/dev/null"); return function() return p:read("*l") end end,
    attributes = function(p, what)
        local f = io.open(p, "rb"); if not f then return nil end
        local n = f:seek("end"); f:close()
        if what == "size" then return n elseif what == "mode" then return "file" end
        return {}
    end,
    mkdir = function(d) return os.execute("mkdir -p '" .. d .. "'") end, rmdir = function(d) return os.execute("rmdir '" .. d .. "' 2>/dev/null") end,
}
package.preload["libs/libkoreader-lfs"] = function() return lfs end
package.preload.datastorage = function() return { getSettingsDir = function() return tmp .. "/settings" end } end
package.preload["ui/uimanager"] = function() return { scheduleIn = function(_, _, f) later[#later + 1] = f end, broadcastEvent = function(_, e) events[#events + 1] = e end } end
package.preload["ui/event"] = function() return { new = function(_, name) return name end } end
package.preload.luasettings = function()
    return { open = function(_, p) local t = {}; return { readSetting = function() local ok, v = pcall(dofile, p); return ok and v and v.place or nil end, saveSetting = function(_, k, v) t[k] = v end, flush = function()
        local f = io.open(p, "w"); f:write('return { ["' .. next(t) .. '"] = { ["item"] = "' .. t.place.item .. '" } }'); f:close() end } end }
end
local saved = {}
G_reader_settings = { saveSetting = function(_, k, v) saved[k] = v end, readSetting = function(_, k) return saved[k] end, delSetting = function(_, k) saved[k] = nil end }
local run, real = {}, os.execute
local function write(p, s) local f = io.open(tmp .. "/" .. p, "w"); f:write(s); f:close() end
local function has(p) local f = io.open(tmp .. "/" .. p); if f then f:close() end return f ~= nil end
os.execute = function(s) if s:find("coreader_get.sh", 1, true) then run[#run + 1] = s:match("sh' '(%a+)'"); return 0 end return real(s) end

write("audiobooks/One/from-audiobookshelf.txt", "item a\nname One\n")
write("audiobooks/Two/download.txt", "item b\nname Two\naudio 1 2 3 m4b\n")
local f = S.fetched()
check("fetched", f.a.ready and f.a.name == "One" and not f.b.ready and not f.b.paused and S.stateOf(f.a) == "ready" and S.stateOf(f.b) == "queued" and S.stateOf(nil) == nil)
real("mkdir -p '" .. tmp .. "/get'")
local me = io.popen("echo $PPID"):read("*l"); write("get/pid", me .. "\n")
local function state(phase, why, extra) write("get/state", ("phase=%s\nwhy=%s\ndone=100\ntotal=400\nfile=%s\njob=%s\n"):format(phase, why or "", extra or "", tmp .. "/audiobooks/Two/download.txt")) end
write("audiobooks/Two/p000.m4a.part", ("x"):rep(100)); state("working", "", tmp .. "/audiobooks/Two/p000.m4a.part")
check("half way", S.state().part == 0.5 and S.state().running and S.stateOf(f.b) == "working", S.state().part)
state("waiting", "offline"); check("waiting", S.stateOf(f.b) == "waiting")
write("get/pid", "999999999\n"); check("one that was killed is not running", not S.state().running and S.stateOf(f.b) == "queued"); os.remove(tmp .. "/get/pid")
state("error", "space"); local st, more = S.stateOf(f.b); check("failed", st == "error" and more.why == "space")
write("settings/coreader/Three.place.lua", 'return {\n    ["place"] = {\n        ["base"] = 1,\n        ["item"] = "c",\n    },\n}\n')
check("linked", S.linked().c == "Three")
write("settings/coreader/Three.words.bin", "x"); check("follows", S.follows("Three") and not S.follows("Two"))

check("signed out", not S.signedIn()); write("settings/coreader/audiobookshelf.txt", "server = http://h:1\n"); check("a server, no key", not S.signedIn())
local server = S.new("nowhere")
write("settings/coreader/audiobookshelf.txt", "server = http://h:1\nkey = k\n"); check("signed in", S.signedIn() and S.conf() == "http://h:1")
os.remove(tmp .. "/get/state")
check("fetching", server:fetch({ id = "d", title = "New: One", seconds = 5, at = 3, words = {}, audio = { { ino = "9", size = 1, seconds = 5, ext = "mp3" } } }, "New - One"))
check("the job is written, the book is known to the server", has("audiobooks/New - One/download.txt") and S.linked().d == "New - One")
write("settings/coreader/Old.place.lua", 'return { ["place"] = { here = 50, ["item"] = "other" } }')
server:fetch({ id = "e", title = "Old", seconds = 5, words = {}, audio = {} }, "Old"); check("another recording: the old place is not taken over", S.linked().e == "Old" and dofile(tmp .. "/settings/coreader/Old.place.lua").place.here == nil)
os.remove(tmp .. "/audiobooks/Old/download.txt")
check("one at a time, in order", #run == 1 and server.finishing.name == "New - One", server.finishing and server.finishing.name)
f = S.fetched(); server:pause(f.d); check("stopped", S.stateOf(S.fetched().d) == "paused")
state("done"); os.remove(tmp .. "/audiobooks/Two/download.txt"); write("audiobooks/Two/from-audiobookshelf.txt", "item b\nname Two\n")
later[#later](); check("nothing left to do", #run == 1 or run[#run] == "stop")
server:resume(S.fetched().d); check("goes on", run[#run] == "run" and S.stateOf(S.fetched().d) == "queued")
check("not playable yet", not S.playable(S.fetched().d) and S.playable(S.fetched().a) and S.bookFile("Two") == nil)
write("audiobooks/New - One/p000.mp3", "x"); check("playable with its first part", S.playable(S.fetched().d))
write("audiobooks/Two/p000.m4a", "x"); write("audiobooks/Two/Two.ffconcat", "x"); write("audiobooks/Two/my notes.txt", "x")
server:remove(S.fetched().b)
check("taken off, but not what is somebody's own", not has("audiobooks/Two/p000.m4a") and not has("audiobooks/Two/Two.ffconcat") and not has("audiobooks/Two/from-audiobookshelf.txt") and has("audiobooks/Two/my notes.txt"))
write("audiobooks/mine/p000.m4a", "x"); server:remove{ dir = tmp .. "/audiobooks", name = "x", ready = true }; server:remove{ dir = tmp .. "/audiobooks/../settings", name = "x", ready = true }
check("nothing outside a folder of its own", has("audiobooks/mine/p000.m4a") and has("settings/coreader/audiobookshelf.txt"))

-- a book that has parts of its audiobook already, in a folder of another name
write("audiobooks/mine/Long.ffconcat", "x"); os.remove(tmp .. "/get/state"); os.remove(tmp .. "/audiobooks/New - One/download.txt")
local old, new, key = tmp .. "/audiobooks/mine/Long.ffconcat", tmp .. "/audiobooks/Long/Long.ffconcat", "coreader_audio_Long"
server.audioOf = function(_, name) return name == "Long" and old or nil end
server:fetch({ id = "l", title = "Long", seconds = 5, words = {}, audio = { { ino = "9", size = 1, seconds = 5, ext = "mp3" } } }, "Long")
check("it keeps the one it has", saved[key] == old and has("audiobooks/Long/instead"))
write("audiobooks/Long/Long.ffconcat", "x"); server.audioOf = function() return new end
f = S.fetched().l; server:pause(f); server:resume(f); check("also when the download is interrupted", saved[key] == old and has("audiobooks/Long/instead"))
server.finishing = f; real("mv '" .. f.job .. "' '" .. f.dir .. "/from-audiobookshelf.txt'")
write("get/state", "phase=done\nwhy=\ndone=1\ntotal=1\nfile=\njob=" .. f.job .. "\n"); later[#later]()
check("until the new one is complete", saved[key] == new and not has("audiobooks/Long/instead"), saved[key])
server:remove(S.fetched().l); check("and has it again when the new one is removed", saved[key] == nil and has("audiobooks/mine/Long.ffconcat") and not has("audiobooks/Long/Long.ffconcat"))
check("the screens are told", #events > 0 and events[1] == "CoreaderDownload")
real("rm -r '" .. tmp .. "'")
print(("server: %d checks, %d failed"):format(count, failed))
os.exit(failed == 0 and 0 or 1)
