--[[--
The Audiobookshelf server, apart from any open book: signing in, what is on it, and bringing books
from it to the Kindle (coreader_get.sh does that in the background). The place in a book is
coreader_sync.lua's business.

What only turns the server's answers into something else needs nothing of KOReader and is at the top.
]]
local M = {}
M.__index = M

------------------------------------------------------------------ answers

-- JSON's null arrives as a value of its own
local function str(v) return type(v) == "string" and v ~= "" and v or nil end
local function num(v) return tonumber(type(v) ~= "userdata" and type(v) ~= "table" and v or nil) or 0 end
local function tbl(v) return type(v) == "table" and v or {} end

-- A title as the name of files: the Kindle's storage is FAT.
function M.fileName(s)
    s = (s or ""):gsub("%c", " "):gsub("%s*:%s*", " - "):gsub("[/\\|]", "-"):gsub('[<>"*?]', "")
    s = s:gsub("%s+", " "):gsub("^[%s%.]+", "")
    if #s > 100 then
        s = s:sub(1, 101)
        repeat -- not in the middle of a letter
            local last = s:byte(-1)
            s = s:sub(1, -2)
        until last < 0x80 or last >= 0xC0
    end
    s = s:gsub("[%s%.%-]+$", "")
    return s ~= "" and s or "Book"
end

-- "Hobbit (Illustrated), The" and "The Hobbit: Or There and Back Again" are the same book. Two books with
-- subtitles are only the same when those are, too: "The Lord of the Rings: ..." is three.
local function letters(s)
    s = " " .. s:lower():gsub("&", " and "):gsub("%s+", " ") .. " "
    s = s:gsub(",%s*the%s*$", ""):gsub(",%s*an?%s*$", ""):gsub("^%s*the%s", " "):gsub("^%s*an?%s", " ")
    return (s:gsub("[^%w\128-\255]", ""))
end
local function titles(s)
    local full = (s or ""):gsub("%s*%b()", ""):gsub("%s*%b[]", ""):gsub("%s*%b{}", "")
    local short = full:gsub("[:_]%s.*$", ""):gsub("%s+%-%s.*$", "")
    return letters(full), letters(short)
end
function M.sameTitle(a, b)
    local full_a, short_a = titles(a)
    local full_b, short_b = titles(b)
    return full_a ~= "" and full_b ~= "" and (full_a == full_b or short_a == full_b or full_a == short_b)
end

-- a book in a list
function M.row(item)
    item = tbl(item)
    local media = tbl(item.media)
    local meta = tbl(media.metadata)
    if not str(item.id) or str(item.mediaType) and item.mediaType ~= "book" then return nil end
    return {
        id = item.id, title = str(meta.title) or "?", author = str(meta.authorName),
        seconds = num(media.duration), size = num(media.size), ebook = str(media.ebookFormat),
    }
end

local AUDIO = { m4b = true, m4a = true, mp4 = true, mp3 = true, ogg = true, opus = true }
local function extension(file) return (str(tbl(tbl(file).metadata).filename) or ""):match("%.([%w]+)$") end

-- One book with its files: what the server says about it with expanded=1&include=progress.
function M.book(item)
    local b = M.row(item)
    if not b then return nil end
    local media = item.media
    b.narrator = str(tbl(media.metadata).narratorName)
    b.at = num(tbl(item.userMediaProgress).currentTime)
    b.audio, b.words, b.total, b.unplayable = {}, {}, 0, nil
    local tracks = {}
    for _, f in ipairs(tbl(media.audioFiles)) do
        if f.exclude ~= true then tracks[#tracks + 1] = f end
    end
    table.sort(tracks, function(x, y) return num(x.index) < num(y.index) end)
    for _, f in ipairs(tracks) do
        local ext = (extension(f) or ""):lower()
        if not AUDIO[ext] then b.unplayable = ext end
        b.audio[#b.audio + 1] = { ino = tostring(f.ino), size = num(tbl(f.metadata).size), seconds = num(f.duration), ext = ext }
        b.total = b.total + num(tbl(f.metadata).size)
    end
    if b.unplayable then
        for _, f in ipairs(b.audio) do b.total = b.total - f.size end
        b.audio = {}
    end
    local files = {}
    if type(media.ebookFile) == "table" then files[1] = media.ebookFile end
    for _, f in ipairs(tbl(item.libraryFiles)) do files[#files + 1] = f end
    local pairs_of = {}
    for _, f in ipairs(files) do
        local name, size = str(tbl(f.metadata).filename) or "", num(tbl(f.metadata).size)
        if name:sub(1, 2) ~= "._" and size > 0 then -- a Mac's shadow files
            if name:lower():match("%.epub$") and not b.epub then
                b.epub = { ino = tostring(f.ino), size = size }
            end
            local stem, kind = name:match("^(.*)%.words%.(%a+)$")
            if kind == "txt" or kind == "bin" then
                pairs_of[stem] = pairs_of[stem] or {}
                pairs_of[stem][kind] = { ino = tostring(f.ino), size = size }
            end
        end
    end
    for _, w in pairs(pairs_of) do if w.txt and w.bin then b.words = w end end
    for _, f in ipairs{ b.epub or false, b.words.txt or false, b.words.bin or false } do if f then b.total = b.total + f.size end end
    return b
end

-- What coreader_get.sh is to do. have: what the Kindle has already, { epub, words }; that stays.
function M.job(b, name, have)
    have = have or {}
    local lines = { "item " .. b.id, "name " .. name, ("at %.0f"):format(b.at or 0) }
    if b.epub and not have.epub then lines[#lines + 1] = ("epub %s %.0f"):format(b.epub.ino, b.epub.size) end
    for _, kind in ipairs{ "txt", "bin" } do
        local w = b.words[kind]
        if w and not have.words then lines[#lines + 1] = ("words %s %s %.0f"):format(kind, w.ino, w.size) end
    end
    for _, f in ipairs(b.audio) do lines[#lines + 1] = ("audio %s %.0f %.6f %s"):format(f.ino, f.size, f.seconds, f.ext) end
    return table.concat(lines, "\n") .. "\n"
end

function M.sizeText(bytes)
    if bytes >= 1e9 then return ("%.1f GB"):format(bytes / 1e9) end
    if bytes >= 1e6 then return ("%.0f MB"):format(bytes / 1e6) end
    return ("%.0f KB"):format(math.max(1, bytes / 1e3))
end

function M.lengthText(seconds)
    local minutes = math.floor(seconds / 60 + 0.5)
    if minutes < 60 then return minutes .. " min" end
    return ("%d h %02d min"):format(math.floor(minutes / 60), minutes % 60)
end

M.WHY = {
    offline = "No connection. It goes on by itself.",
    denied = "This account may not download. That is a setting of the user in Audiobookshelf.",
    tls = "The connection to Audiobookshelf is not secure.",
    setup = "The Audiobookshelf address or key is not right.",
    none = "The file is no longer on the server.",
    space = "There is not enough room on the Kindle.",
    write = "It could not be written to the Kindle.",
    error = "Audiobookshelf answered with an error.",
}

------------------------------------------------------------------ with KOReader

local BASE = "/tmp/coreader/"
local AUDIO_DIR = "/mnt/us/audiobooks"
local BOOK_DIR = "/mnt/us/Books"
M.POLL = 3 -- seconds between looks at a download
function M.setDirs(base, audio, books) BASE, AUDIO_DIR, BOOK_DIR = base, audio, books end -- for tests

local function settings() return require("datastorage"):getSettingsDir() .. "/coreader/" end
local function confFile() return settings() .. "audiobookshelf.txt" end
local function lfs() return require("libs/libkoreader-lfs") end
local function later(s, f) require("ui/uimanager"):scheduleIn(s, f) end

local function readAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end
local function writeAll(path, s)
    local f = io.open(path, "wb")
    local ok = f and f:write(s)
    if f then ok = f:close() and ok end
    return ok and true or false
end
local function shq(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

-- server, key; nil without the file, and a key "" when nobody has signed in
function M.conf()
    local s = readAll(confFile())
    if not s then return nil end
    local function setting(name)
        return (("\n" .. s):match("\n[^a-z\n]*" .. name .. "[ \t]*=[ \t]*([^\n]*)") or ""):gsub("%s", "")
    end
    return (setting("server")), (setting("key"))
end

function M.signedIn()
    local server, key = M.conf()
    return server ~= nil and server ~= "" and key ~= ""
end

-- path: the folder of the player's plugin
function M.new(path) return setmetatable({ path = path, serial = 0 }, M) end

function M:command(script, ...)
    local args = {}
    for i, a in ipairs{ ... } do args[i] = shq(a) end
    return "ABS_CONF=" .. shq(confFile()) .. " SYNC_DIR=" .. shq((settings():gsub("/$", ""))) .. " sh " .. shq(self.path .. "/" .. script) .. " " .. table.concat(args, " ")
end

-- waits for the answer in a file: done(word, rest, body)
local function answer(out, wait, done)
    local time = require("ui/time")
    local asked = time.now()
    local function look()
        local s = readAll(out)
        if not s and time.to_s(time.now() - asked) < wait then return later(0.2, look) end
        os.remove(out)
        local line, body = (s or "offline\n"):match("^([^\n]*)\n?(.*)$")
        local word, rest = line:match("^(%S*)%s*(.*)$")
        local ok, value = pcall(require("rapidjson").decode, body)
        done(word, rest, ok and type(value) == "table" and value or nil)
    end
    later(0.2, look)
end

-- GET: done(word, body); word is "ok", or one of M.WHY's
function M:get(api, done)
    self.serial = self.serial + 1
    local out = BASE .. "srv." .. tostring(self):match("0x(%x+)") .. "." .. self.serial
    os.remove(out)
    os.execute(self:command("coreader_abs.sh", "get", api, out) .. " >/dev/null 2>&1 &")
    answer(out, 45, function(word, _, body)
        if word == "ok" and not body then word = "error" end
        done(word, body)
    end)
end

-- One request while signing in. The key and the password go to the script
-- through a pipe: no file, no command line.
function M:post(server, key, api, what, done)
    local out = BASE .. "abs.signin"
    os.remove(out)
    local p = io.popen(self:command("coreader_abs.sh", "post", server, api, out) .. " >/dev/null 2>&1", "w")
    if not p then return done("error", "pipe") end
    p:write(key, "\n", require("rapidjson").encode(what), "\n")
    p:close()
    answer(out, 45, done)
end

local SIGN_IN_TROUBLE = {
    denied = "Audiobookshelf did not accept this name and password.",
    offline = "Nothing answers at this address. Is Wi-Fi on?",
    none = "There is no Audiobookshelf at this address.",
    setup = "This address is not right.",
    tls = "The connection to this address is not secure.",
    nokey = "This account can't make a key. Ask for one in Audiobookshelf, under Settings, API Keys.",
}

local function notify(text)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = text, timeout = 3 })
end

function M:signIn(server, name, password, done)
    local UIManager = require("ui/uimanager")
    local busy = require("ui/widget/infomessage"):new{ text = "Signing in…", dismissable = false }
    UIManager:show(busy)
    UIManager:forceRePaint()
    require("coreader_sync").signIn(function(key, api, what, f) self:post(server, key, api, what, f) end, name, password,
        function(key, word, rest)
            UIManager:close(busy)
            if not key then
                local why = rest == "http 429" and "Too many tries. Wait a few minutes."
                    or SIGN_IN_TROUBLE[word] or "Audiobookshelf answered with an error (" .. tostring(rest) .. ")."
                return self:showSignIn(done, why, server, name, password)
            end
            local file = confFile()
            if not writeAll(file .. ".new", "server = " .. server .. "\nkey = " .. key .. "\n") or not os.rename(file .. ".new", file) then
                return notify("The key could not be saved on the Kindle.")
            end
            done()
        end)
end

-- done() once somebody is signed in
function M:showSignIn(done, why, server, name, password)
    local UIManager = require("ui/uimanager")
    local known = M.conf()
    local dlg
    dlg = require("ui/widget/multiinputdialog"):new{
        title = "Sign in to Audiobookshelf",
        fields = {
            { description = why or "Server", text = server or known or "", hint = "http://192.168.1.10:13378" },
            { text = name or "", hint = "User name" },
            { text = password or "", hint = "Password", text_type = "password" },
        },
        -- the address is there already: go on with the name
        focused_field_idx = (server or known or "") == "" and 1 or (name or "") == "" and 2 or 3,
        buttons = { {
            { text = "Cancel", id = "close", callback = function() UIManager:close(dlg) end },
            { text = "Sign in", callback = function()
                local f = dlg:getFields()
                local address = require("coreader_sync").address(f[1])
                local user = f[2]:gsub("^%s+", ""):gsub("%s+$", "")
                if not address then return notify(SIGN_IN_TROUBLE.setup) end
                if user == "" then return notify("Type your Audiobookshelf user name.") end
                UIManager:close(dlg)
                self:signIn(address, user, f[3], done)
            end },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

------------------------------------------------------------------ what is on the Kindle

local function each(dir, f)
    local ok, iter, obj = pcall(lfs().dir, dir)
    if not ok then return end
    for name in iter, obj do if name ~= "." and name ~= ".." then f(name, dir .. "/" .. name) end end
end

local function jobField(text, name) return ("\n" .. text):match("\n" .. name .. " ([^\r\n]*)") end

-- All that was fetched or is still to be: { [item] = { item, name, dir, job, ready, paused } }
function M.fetched()
    local found = {}
    each(AUDIO_DIR, function(_, dir)
        local ready = readAll(dir .. "/from-audiobookshelf.txt")
        local open = readAll(dir .. "/download.txt")
        local item = jobField(open or ready or "", "item")
        if item then
            found[item] = { item = item, name = jobField(open or ready, "name"), dir = dir, job = dir .. "/download.txt",
                ready = not open, paused = open and readAll(dir .. "/paused") ~= nil }
        end
    end)
    return found
end

-- The names of books that have a place on the server: { [item] = name }
function M.linked()
    local found, dir = {}, settings()
    each(dir, function(file)
        local name = file:match("^(.*)%.place%.lua$")
        local item = name and (readAll(dir .. file) or ""):match('%["item"%]%s*=%s*"([^"]+)"')
        if item then found[item] = name end
    end)
    return found
end

-- where a fetched book is, once it has arrived
function M.bookFile(name)
    local file = BOOK_DIR .. "/" .. name .. ".epub"
    return lfs().attributes(file, "mode") == "file" and file or nil
end

-- Has the first part arrived? The player needs that one, whatever the place.
function M.playable(fetched)
    if fetched.ready then return true end
    for ext in pairs(AUDIO) do
        if lfs().attributes(fetched.dir .. "/p000." .. ext, "mode") == "file" then return true end
    end
    return false
end

-- whether there is a timing file for a book of this name
function M.follows(name) return lfs().attributes(settings() .. name .. ".words.bin", "mode") == "file" end

-- The audiobook that the player would take for a book of this name.
function M:audioOf(name)
    local p = io.popen("sh " .. shq(self.path .. "/coreader_player.sh") .. " findaudio " .. shq(name) .. " 2>/dev/null")
    if not p then return nil end
    local s = p:read("*l")
    p:close()
    return s ~= "" and s or nil
end

function M.free()
    local p = io.popen("df -k /mnt/us 2>/dev/null | tail -n 1")
    if not p then return nil end
    local s = p:read("*a")
    p:close()
    local kb = s:match("(%d+)%s+%d+%%")
    return kb and tonumber(kb) * 1024
end

------------------------------------------------------------------ bringing books

local function alive()
    local pid = (readAll(BASE .. "get/pid") or ""):match("%d+")
    return pid ~= nil and lfs().attributes("/proc/" .. pid .. "/stat", "mode") == "file"
end

-- The download that is on, or the last one: { phase, why, done, total, part, job }
function M.state()
    local s = readAll(BASE .. "get/state")
    if not s then return nil end
    local out = {}
    for name, value in s:gmatch("(%w+)=([^\n]*)") do out[name] = value end
    out.total = tonumber(out.total) or 0
    out.done = (tonumber(out.done) or 0) + (out.file ~= "" and lfs().attributes(out.file or "", "size") or 0)
    out.part = out.total > 0 and math.min(1, out.done / out.total) or 0
    out.running = (out.phase == "working" or out.phase == "waiting") and alive()
    return out
end

-- For one book: "ready", "working", "waiting", "queued", "paused", "error" or nil; and the state above if it is its
function M.stateOf(fetched)
    if not fetched then return nil end
    if fetched.ready then return "ready" end
    local s = M.state()
    if s and s.job == fetched.job and s.phase ~= "done" then
        if s.running then return s.phase, s end
        if s.phase == "error" then return "error", s end
    end
    return fetched.paused and "paused" or "queued"
end

-- KOReader's own process: a download does not outlive it, as the Kindle may hand its storage to a computer then
local function owner()
    local ffi = require("ffi")
    pcall(ffi.cdef, "int getpid(void);")
    return tostring(ffi.C.getpid())
end

local function tell() require("ui/uimanager"):broadcastEvent(require("ui/event"):new("CoreaderDownload")) end

-- Looks after the downloads as long as there are any, whatever is on the screen. One at a time.
local watching, server, launched
-- just started, it may not have said so yet
local function starting() return launched ~= nil and math.abs(os.time() - launched) < 5 end
local function watch()
    if watching then return end
    watching = true
    local last
    local function look()
        local s = M.state()
        if s and s.running then
            local now = s.phase .. math.floor(s.part * 100)
            if now ~= last then last = now; tell() end
            return later(M.POLL, look)
        end
        if not s and starting() then return later(1, look) end
        if s and s.phase == "done" and server.finishing and server.finishing.job == s.job then
            server:settle(server.finishing)
            server.finishing = nil
        end
        watching = false
        if not (s and s.phase == "error") then server:next() end
        tell()
    end
    later(1, look)
end

-- The setting that says which audiobook a book has, when it is not simply the one of its name.
local function audioKey(name) return "coreader_audio_" .. name end
local function listOf(f) return f.dir .. "/" .. f.name .. ".ffconcat" end

-- A book that has an audiobook already keeps that one until the new one is complete.
function M:holdOn(f)
    local there = G_reader_settings:readSetting(audioKey(f.name))
    if not there or lfs().attributes(there, "mode") ~= "file" then there = self:audioOf(f.name) end
    if there and there ~= listOf(f) then
        G_reader_settings:saveSetting(audioKey(f.name), there)
        writeAll(f.dir .. "/instead", there)
    end
end
function M:settle(f)
    if readAll(f.dir .. "/instead") then
        G_reader_settings:saveSetting(audioKey(f.name), listOf(f))
        os.remove(f.dir .. "/instead")
    end
end

function M:run(f)
    server = self
    os.remove(f.dir .. "/paused")
    self.finishing = f
    os.remove(BASE .. "get/state")
    launched = os.time()
    os.execute(self:command("coreader_get.sh", "run", f.job, owner()) .. " >/dev/null 2>&1 &")
    watch()
end

-- The next one in line; also what was left when KOReader was closed.
function M:next()
    server = self
    if not M.signedIn() then return end
    if alive() or not M.state() and starting() then return watch() end
    local line = {}
    for _, f in pairs(M.fetched()) do if not f.ready and not f.paused then line[#line + 1] = f end end
    table.sort(line, function(a, b) return a.dir < b.dir end)
    if line[1] then self:run(line[1]) end
end

-- b: from M.book; name: what it is called on the Kindle
function M:fetch(b, name, have_epub)
    local dir = AUDIO_DIR .. "/" .. name
    lfs().mkdir(AUDIO_DIR)
    lfs().mkdir(dir)
    -- the book is known to the server from the start, so its place comes along
    lfs().mkdir((settings():gsub("/$", "")))
    local store = require("luasettings"):open(settings() .. name .. ".place.lua")
    local place = store:readSetting("place") or {}
    if place.item ~= b.id then
        -- a place that was agreed on with another recording says nothing about this one
        if place.item then place = {} end
        place.item, place.title, place.duration = b.id, b.title, b.seconds > 0 and b.seconds or nil
        store:saveSetting("place", place)
        store:flush()
    end
    self:holdOn{ dir = dir, name = name }
    os.remove(dir .. "/from-audiobookshelf.txt")
    if not writeAll(dir .. "/download.txt", M.job(b, name, { epub = have_epub, words = M.follows(name) })) then return false end
    self:next()
    return true
end

function M:pause(f)
    writeAll(f.dir .. "/paused", "")
    local s = M.state()
    if s and s.running and s.job == f.job then
        os.execute(self:command("coreader_get.sh", "stop") .. " >/dev/null 2>&1")
        launched = nil
    end
    tell()
end

function M:resume(f)
    os.remove(f.dir .. "/paused")
    local s = M.state()
    if s and not s.running then os.remove(BASE .. "get/state") end
    self:next()
    tell()
end

-- Takes a fetched audiobook off the Kindle. Only from a folder of its own, and only what was put there; the book,
-- its timing file and the place in it stay.
function M:remove(f)
    if f.dir:sub(1, #AUDIO_DIR + 1) ~= AUDIO_DIR .. "/" or f.dir:sub(#AUDIO_DIR + 2):find("/") then return end
    if not f.ready then self:pause(f) end
    each(f.dir, function(name, path)
        if name:match("^p%d+%.%w+$") or name:match("^p%d+%.%w+%.part$") or name:match("^contents%.%d+") or name:match("%.ffconcat$")
                or name == "parts.txt" or name == "parts.new" or name == "list.new" or name == "download.txt" or name == "from-audiobookshelf.txt" or name == "paused" or name == "instead" then
            os.remove(path)
        end
    end)
    lfs().rmdir(f.dir)
    if G_reader_settings:readSetting(audioKey(f.name)) == listOf(f) then G_reader_settings:delSetting(audioKey(f.name)) end
    local s = M.state()
    if s and s.job == f.job then os.remove(BASE .. "get/state") end
    tell()
end

return M
