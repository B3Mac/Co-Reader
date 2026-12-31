-- What is known about the audiobook of a book, without opening it.
local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")

local Listen = {}

local function base(file)
    local name = file and file:match("([^/]+)$")
    return name and DataStorage:getSettingsDir() .. "/coreader/" .. name:gsub("%.[^%.]+$", "") or nil
end

-- whether the page can follow a voice: the timing file is there
function Listen.has(file)
    local path = base(file)
    return path ~= nil and lfs.attributes(path .. ".words.bin", "mode") == "file"
end

local function clock(s)
    s = math.floor(s)
    return string.format("%d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60)
end
Listen.clock = clock

-- { here, duration, text, synced, part } or nil without an audiobook. part: how far into the book the place
-- from Audiobookshelf is, as long as the book has not been opened at it.
function Listen.of(file)
    if not Listen.has(file) then return nil end
    local ok, saved = pcall(dofile, base(file) .. ".place.lua")
    local place = ok and type(saved) == "table" and type(saved.place) == "table" and saved.place or {}
    local here, duration = tonumber(place.here), tonumber(place.duration)
    return {
        here = here, duration = duration, linked = place.item ~= nil,
        synced = place.item ~= nil and here ~= nil and tonumber(place.base) == here and require("coreader_ahead").inStep(file),
        part = place.turn and here and require("coreader_ahead").share(file, here) or nil,
        text = here and (duration and clock(here) .. " of " .. clock(duration) or clock(here)) or "Not started",
    }
end

-- how far a book is read: percent is what KOReader knows of it
function Listen.part(file, percent)
    local audio = Listen.of(file)
    return audio and audio.part or percent
end

return Listen
