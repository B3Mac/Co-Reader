-- Keeps the places of closed books in step with Audiobookshelf, for the home screen. Somebody who
-- listened on the phone finds the new place there, and the book opens at it.
--
-- The page of a closed book can't be turned, so the place is kept with "turn" set; main.lua turns to it
-- as the book opens. "was" is where the Kindle had been, for the way back.

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local sync = require("coreader_sync")
local time = require("ui/time")

local M = {
    AGAIN = 300,                     -- seconds in which a book is not asked for twice, nor a silent server
    RETRY = { 3, 3, 5, 10, 20, 40 }, -- seconds, while Wi-Fi is still coming up
    state = {},                      -- by book: { at =, ok = } of the last answer
}

local BASE = "/tmp/coreader/"
local DIR = DataStorage:getSettingsDir() .. "/coreader/"
local PATH = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."

local function now() return time.to_s(time.now()) end

local function readAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function shq(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function stemOf(file)
    local name = file and file:match("([^/]+)$")
    return name and name:gsub("%.[^%.]+$", "") or nil
end

-- How far into the book the word heard at t is, 0 to 1. Looks up a few numbers in the timing file
-- instead of reading it.
function M.share(file, t)
    local f = io.open(DIR .. (stemOf(file) or "") .. ".words.bin", "rb")
    if not f then return nil end
    local count = math.floor((f:seek("end") or 0) / 4)
    local low, high = 0, count
    while low < high do
        local mid = math.floor((low + high) / 2)
        f:seek("set", mid * 4)
        local a, b, c, d = (f:read(4) or ""):byte(1, 4)
        if not d then break end
        if a + b * 256 + c * 65536 + d * 16777216 <= t * 1000 then low = mid + 1 else high = mid end
    end
    f:close()
    return count > 0 and low / count or nil
end

-- true when the server was heard from and both are at the same place
function M.inStep(file)
    local s = M.state[stemOf(file) or ""]
    return s ~= nil and s.ok == true
end

-- A book opens: from now on its place is the reader's business, and what was heard of it is old.
function M.stop(stem)
    if stem then M.state[stem] = nil end
    if M.syncer then M.syncer:close() end
    M.syncer, M.queue = nil, nil
    M.round = (M.round or 0) + 1
end

local function one(file, done)
    local stem = stemOf(file)
    local store = LuaSettings:open(DIR .. stem .. ".place.lua")
    local place = store:readSetting("place")
    -- which book it is on the server is found out when it is opened for the first time
    if type(place) ~= "table" or not place.item then return done("none") end
    local rapidjson = require("rapidjson")
    local function keep(s)
        store:saveSetting("place", s)
        store:flush()
    end
    local syncer
    syncer = sync.new{
        state = place, titles = {}, out_base = BASE .. "ahead.",
        run = function(...)
            local args = { "sh", shq(PATH .. "/coreader_abs.sh") }
            for _i, a in ipairs({ ... }) do args[#args + 1] = shq(a) end
            os.execute("ABS_CONF=" .. shq(DIR .. "audiobookshelf.txt") .. " " .. table.concat(args, " ") .. " >/dev/null 2>&1 &")
        end,
        read = readAll, remove = os.remove, now = now,
        later = function(s, f) UIManager:scheduleIn(s, f) end,
        decode = function(s)
            local ok, v = pcall(rapidjson.decode, s)
            return ok and v or nil
        end,
        keep = keep,
        playing = function() return false end,
        adopt = function()
            place.from, place.turn = "abs", true
            place.was = place.was or syncer.before
            keep(place)
        end,
        changed = function() end,
    }
    M.syncer = syncer
    local function answered(outcome)
        if syncer.closed then return end
        -- a save is under way: how that went counts
        if outcome == "push" and syncer.busy then
            syncer.waiting = { answered }
            return
        end
        done(outcome, syncer.status)
    end
    syncer:check(answered)
end

-- Asks the server for the places of these books, one after the other. changed() is called when there is
-- something new to show. Nothing is said when the server can't be reached.
function M.look(files, changed)
    local server, key = require("coreader_server").conf()
    if not server or server == "" or key == "" or G_reader_settings:isTrue("coreader_abs_off") then return end
    if M.queue or M.silent_at and now() - M.silent_at < M.AGAIN then return end
    local list = {}
    for _i, file in ipairs(files) do
        local s = M.state[stemOf(file)]
        if not s or now() - s.at >= M.AGAIN then list[#list + 1] = file end
    end
    if #list == 0 then return end
    M.stop()
    M.queue = list
    local round, tries = M.round, 0
    local function step()
        if round ~= M.round then return end
        local file = M.queue[1]
        if not file then M.queue, M.syncer = nil, nil return end
        local stem = stemOf(file)
        local before = M.state[stem]
        one(file, function(outcome, status)
            if round ~= M.round then return end
            if outcome == "failed" and status == "offline" then
                tries = tries + 1
                if before and before.ok then
                    before.ok = false
                    changed()
                end
                if M.RETRY[tries] then return UIManager:scheduleIn(M.RETRY[tries], step) end
                M.queue, M.syncer, M.silent_at = nil, nil, now()
                return
            end
            local ok = outcome == "same" or outcome == "adopt" or outcome == "push"
            M.state[stem] = { at = now(), ok = ok }
            table.remove(M.queue, 1)
            if outcome == "adopt" or ok ~= (before ~= nil and before.ok) then changed() end
            step()
        end)
    end
    step()
end

-- The Kindle woke up, or Wi-Fi is back: what is known is old.
function M.forget()
    for _stem, s in pairs(M.state) do s.at = -math.huge end
    M.silent_at = nil
    if M.queue then M.stop() end
end

return M
