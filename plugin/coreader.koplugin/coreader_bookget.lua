-- The errands of the "Get books" page: asks the sites, brings covers and books, and knows the reader's own library.
-- What is asked and what the answers mean is in coreader_books.lua, the fetching itself in coreader_fetch.sh.

local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local time = require("ui/time")
local Books = require("coreader_books")

local G = { getting = {}, serial = 0, HINT = "http://192.168.1.10:8083" }

local TMP = "/tmp/coreader/"
local CONF = DataStorage:getSettingsDir() .. "/coreader/library.txt"
local PATH = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."

local function now() return time.to_s(time.now()) end
local function shq(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function readAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end
local function run(...)
    local args = {}
    for i, a in ipairs{ ... } do args[i] = shq(a) end
    os.execute("mkdir -p " .. TMP .. "; LIB_CONF=" .. shq(CONF) .. " sh " .. shq(PATH .. "/coreader_fetch.sh") .. " " .. table.concat(args, " ") .. " </dev/null >/dev/null 2>&1 &")
end
local function ticket()
    G.serial = G.serial + 1
    local out = TMP .. "books." .. G.serial
    os.remove(out)
    return out
end
-- waits for the answer in a file: done(word, rest)
local function await(out, seconds, done)
    local began = now()
    local function look()
        local s = readAll(out)
        if not s then
            if now() - began < seconds then return UIManager:scheduleIn(0.3, look) end
            s = "offline\n"
        end
        os.remove(out)
        local word, rest = s:match("^(%S*)[^\n]*\n?(.*)$")
        done(word ~= "" and word or "error", rest)
    end
    UIManager:scheduleIn(0.3, look)
end

function G.decode(s)
    local ok, v = pcall(require("rapidjson").decode, s)
    return ok and v or nil
end

-- A page of a site: done(list, more) or done(nil, word).
function G.list(site, url, done)
    if not url then return done({}, false) end
    local own = G.own()
    local out = ticket()
    run("page", url, out)
    await(out, 60, function(word, body)
        if word ~= "ok" then return done(nil, word) end
        local ok, list, more = pcall(Books.list, site, body, G.decode, own and own.server)
        if not ok or not list then return done(nil, "error") end
        done(list, more)
    end)
end

-- Finds out where the EPUB of a book is: done(true) or done(false, word).
function G.about(book, done)
    local url = Books.aboutUrl(book)
    if not url then return done(true) end
    local out = ticket()
    run("page", url, out)
    await(out, 60, function(word, body)
        if word ~= "ok" then return done(false, word) end
        local ok, found = pcall(Books.about, book, body, G.decode)
        done(ok and found or false, not (ok and found) and "none" or nil)
    end)
end

------------------------------------------------------------------ covers

local function coverFolder()
    local dir = DataStorage:getDataDir() .. "/cache"
    lfs.mkdir(dir)
    dir = dir .. "/immersive-get"
    lfs.mkdir(dir)
    return dir
end
-- where the cover of a book is kept; second answer: whether it is there
function G.cover(book)
    if not book.cover then return nil, false end
    local file = coverFolder() .. "/" .. book.site .. "-" .. book.id:gsub("[^%w._-]", "-"):sub(1, 90) .. ".jpg"
    return file, (lfs.attributes(file, "size") or 0) > 0
end
-- Brings the covers that are missing. changed() is called now and then while they come.
function G.covers(books, changed)
    local lines, files = {}, {}
    for _, book in ipairs(books) do
        local file, there = G.cover(book)
        if file and not there and not lfs.attributes(file, "mode") then lines[#lines + 1] = book.cover .. " " .. file; files[#files + 1] = file end
    end
    if #lines == 0 then return end
    G.serial = G.serial + 1
    local list = TMP .. "covers." .. G.serial
    os.execute("mkdir -p " .. TMP)
    local f = io.open(list, "w")
    if not f then return end
    f:write(table.concat(lines, "\n"), "\n")
    f:close()
    run("covers", list)
    local seen, tries = 0, 0
    local function look()
        local n = 0
        for _, file in ipairs(files) do if lfs.attributes(file, "mode") then n = n + 1 end end
        tries = tries + 1
        if n > seen and (n == #files or n - seen >= 4 or tries % 3 == 0) then seen = n; changed() end
        if n < #files and tries < 60 and (lfs.attributes(list, "mode") or tries < 3) then return UIManager:scheduleIn(1, look) end
        if n > seen then changed() end
    end
    UIManager:scheduleIn(1, look)
end
-- The covers looked at last stay, some hundred of them.
function G.sweep()
    local dir, all = coverFolder(), {}
    for name in lfs.dir(dir) do
        if name:sub(1, 1) ~= "." then all[#all + 1] = { dir .. "/" .. name, lfs.attributes(dir .. "/" .. name, "modification") or 0 } end
    end
    if #all <= 300 then return end
    table.sort(all, function(a, b) return a[2] > b[2] end)
    for i = 201, #all do os.remove(all[i][1]) end
end

------------------------------------------------------------------ bringing a book

-- the file a book becomes, in the folder the library reads
function G.file(book, folder)
    local name = require("coreader_server").fileName(book.title .. (book.author and " - " .. book.author or ""))
    return folder .. "/" .. name .. ".epub"
end
function G.has(file) return lfs.attributes(file, "mode") == "file" end

-- Fetches a book. done(word): "ok", or why not.
function G.get(book, folder, done)
    local file = G.file(book, folder)
    if G.getting[file] then return end
    if G.has(file) then return done("exists") end
    local job = { file = file, size = book.size, began = now() }
    G.getting[file] = job
    UIManager:preventStandby()
    local out = ticket()
    run("book", book.epub, file, out)
    await(out, 5600, function(word)
        G.getting[file] = nil
        UIManager:allowStandby()
        done(word, file)
    end)
end
-- nil, or how much of it is here: 0 to 1, or false when its size is not known
function G.part(book, folder)
    local job = G.getting[G.file(book, folder)]
    if not job then return nil end
    local here = lfs.attributes(job.file .. ".part", "size") or 0
    return job.size and job.size > 0 and math.min(1, here / job.size) or false, here
end

------------------------------------------------------------------ the reader's own library

function G.own() return Books.ownConf(readAll(CONF)) end

function G.keepOwn(conf)
    if not conf then os.remove(CONF) return end
    lfs.mkdir(DataStorage:getSettingsDir() .. "/coreader")
    local f = io.open(CONF, "w")
    if not f then return end
    local function line(s) return (tostring(s or ""):gsub("[\r\n]", "")) end
    f:write("server = ", line(conf.server), "\nname = ", line(conf.name), "\npassword = ", line(conf.password), "\n")
    f:close()
end
-- What to suggest as its address: Calibre-Web's usual port on the machine that has Audiobookshelf.
function G.suggest()
    local server = require("coreader_server").conf()
    local host = server and server:match("^https?://([%w.-]+)")
    return host and "http://" .. host .. ":8083" or "http://"
end
-- Is this the right address, name and password? done(word)
function G.try(conf, done)
    local before = G.own()
    G.keepOwn(conf)
    local out = ticket()
    run("page", conf.server .. "/opds", out)
    await(out, 40, function(word, body)
        if word == "ok" and not body:find("<feed", 1, true) then word = "setup" end
        if word ~= "ok" and word ~= "offline" then G.keepOwn(before) end
        done(word)
    end)
end

return G
