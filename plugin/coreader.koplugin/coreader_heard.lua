-- How long was listened on each day, as Audiobookshelf counts it: on the phone or in the browser. What plays on
-- the Kindle is not in there, so the two can be added up. Kept, so that it is there without Wi-Fi too.

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local M = { AGAIN = 600, WAIT = 45 } -- seconds between two looks, and for an answer

local OUT = "/tmp/coreader/heard"
local DIR = DataStorage:getSettingsDir() .. "/coreader/"
local PATH = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."

local function now() return time.to_s(time.now()) end
local function shq(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function store()
    M.kept = M.kept or LuaSettings:open(DIR .. "heard.lua")
    return M.kept
end

-- seconds by date, "2026-12-31"
function M.days()
    local days = store():readSetting("days")
    return type(days) == "table" and days or {}
end

-- the days in the server's answer; nil when it makes no sense
function M.read(answer)
    if type(answer) ~= "table" or type(answer.days) ~= "table" then return nil end
    local days = {}
    for date, seconds in pairs(answer.days) do
        seconds = tonumber(seconds)
        if type(date) == "string" and date:match("^%d%d%d%d%-%d%d%-%d%d$") and seconds and seconds > 0 then days[date] = math.floor(seconds) end
    end
    return days
end

local function same(a, b)
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

-- Asks the server, now and then. changed() is called when something is different.
function M.look(changed)
    local server, key = require("coreader_server").conf()
    if not server or server == "" or key == "" or G_reader_settings:isTrue("coreader_abs_off") then return end
    if M.asked and now() - M.asked < M.AGAIN then return end
    M.asked = now()
    local out = OUT .. "." .. math.floor(M.asked)
    os.remove(out)
    os.execute("ABS_CONF=" .. shq(DIR .. "audiobookshelf.txt") .. " sh " .. shq(PATH .. "/coreader_abs.sh")
        .. " get /api/me/listening-stats " .. shq(out) .. " >/dev/null 2>&1 &")
    local began = M.asked
    local function look()
        local f = io.open(out, "rb")
        if not f then
            if now() - began < M.WAIT then UIManager:scheduleIn(0.3, look) end
            return
        end
        local s = f:read("*a")
        f:close()
        os.remove(out)
        local body = s:match("^ok[^\n]*\n(.*)$")
        if not body then
            if s:match("^offline") then M.asked = now() - M.AGAIN + 60 end -- again in a minute
            return
        end
        local ok, answer = pcall(require("rapidjson").decode, body)
        local days = ok and M.read(answer)
        if not days or same(days, M.days()) then return end
        store():saveSetting("days", days)
        store():flush()
        if changed then changed() end
    end
    UIManager:scheduleIn(0.3, look)
end

return M
