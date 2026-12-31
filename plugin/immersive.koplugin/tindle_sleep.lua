--[[
What the Kindle shows while it sleeps: as set in KOReader, the month as a landscape, or the cover of the book.
It uses KOReader's own "show this picture", and what was set there before comes back when it is switched off.
After Tindle OS by tejalgoyal2, AGPL-3.0, sleep.lua.
]]
local DataStorage = require("datastorage")
local Device = require("device")
local lfs = require("libs/libkoreader-lfs")
local Prefs = require("folyux_prefs")

local Sleep = { CHOICES = { { "koreader", "As set in KOReader" }, { "month", "Your month" }, { "cover", "The book's cover" } } }

local KEYS = { "screensaver_type", "screensaver_document_cover", "screensaver_show_message" }

local function picture() return DataStorage:getDataDir() .. "/cache/immersive-land/asleep.png" end

-- Some Kindles show Amazon's own pictures whatever anybody wants: the ones sold with adverts.
function Sleep.can() return not Device:isKindle() or not Device.supportsScreensaver or Device:supportsScreensaver() ~= false end

function Sleep.text()
    for _, choice in ipairs(Sleep.CHOICES) do if choice[1] == Prefs.get("asleep") then return choice[2] end end
end

function Sleep.set(kind)
    local s, before = G_reader_settings, Prefs.get("asleep")
    if kind == before then return end
    if before == "koreader" then
        local old = {}
        for _, key in ipairs(KEYS) do old[key] = s:readSetting(key) end
        Prefs.set("asleep_old", old)
    end
    if kind == "koreader" then
        local old = Prefs.get("asleep_old") or {}
        for _, key in ipairs(KEYS) do
            if old[key] ~= nil then s:saveSetting(key, old[key]) else s:delSetting(key) end
        end
    elseif kind == "month" then
        s:saveSetting("screensaver_type", "document_cover")
        s:saveSetting("screensaver_document_cover", picture())
        s:saveSetting("screensaver_show_message", false)
    else
        s:saveSetting("screensaver_type", "cover")
        s:saveSetting("screensaver_show_message", false)
    end
    Prefs.set("asleep", kind)
    Sleep.prepare()
end

-- Falling asleep has to be instant, so the picture is drawn beforehand, in a separate process, when the day or what
-- was read on it has changed.
local drawn
function Sleep.prepare()
    if Prefs.get("asleep") ~= "month" then return end
    local stamp = os.date("%Y-%m-%d ") .. math.floor(require("folyux_stats").short().today / 900)
    if drawn == stamp and lfs.attributes(picture(), "mode") then return end
    drawn = stamp
    require("folyux_worker").add("asleep", function() require("tindle_month").asleep(picture()) end)
end

return Sleep
