--[[
What every page of the main window wears on top: the day, the time, the battery and the way back into the book, and
below its name a line of hills. From Tindle OS by tejalgoyal2, AGPL-3.0, page.lua.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local datetime = require("datetime")
local Canvas = require("tindle_canvas")
local Scene = require("tindle_scene")
local Shelves = require("tindle_shelves")
local px = Scene.px

local Head = { BAR = 96, TOP = 204 }

-- One low hill between y and y + h. Gives back what stands a drawing on it.
function Head.hills(c, y, h, seed)
    local land = { W = c.W, H = h, year = 0, month = seed, weeks = 1, first = math.floor(h * 0.5), pitch = h, tall = 0.2, hour = "day", k = c.W / 1264 * 0.6 }
    local strip = Blitbuffer.new(c.W, h, Blitbuffer.TYPE_BB8)
    strip:fill(Blitbuffer.COLOR_WHITE)
    land.crests = Scene.paint(strip, land, "head" .. seed)
    c.bb:blitFrom(strip, 0, y, 0, 0, c.W, h)
    strip:free()
    return function(name, x, size) Scene.stand(c.bb, name, x, y + land.crests[1][math.floor(x)] + px(5), px(size), 0x44, 250) end
end

local function clock() return datetime.secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock")) end

-- The corner at the top right. book: { file, title } for the way back into it.
function Head.corner(c, book)
    local x = c.W - px(48)
    c:icon("../icons/light", x - px(18), px(56), 48, 0x22)
    c:hit(x - px(60), 0, px(60) + px(48), px(110), "controls")
    x = x - px(72)
    if Device:hasBattery() then
        local full = tonumber(Device:getPowerDevice():getCapacity()) or 0
        Scene.round(c.bb, x - px(46), px(44), px(40), px(24), px(6), 0x22, px(3))
        c:rect(x - px(5), px(50), px(5), px(12), 0x22)
        c:rect(x - px(40), px(50), px(28) * full / 100, px(12), 0x22)
        x = x - px(54)
        x = x - c:text(full .. "%", x, px(67), 30, { align = "right" }) - px(18)
    end
    -- What is under the time is kept, so that the next minute can be written without drawing the page again.
    local wide = math.floor(c:text(G_reader_settings:isTrue("twelve_hour_clock") and "00:00 AM" or "00:00", 0, 0, 32, { face = "strong", measure = true }) + px(8))
    x = math.floor(x - wide)
    c.dial = { x = x, y = px(30), w = wide, h = px(52) }
    c:text(clock(), x + wide, px(67), 32, { align = "right", face = "strong" })
    if require("ui/network/manager"):isWifiOn() then
        x = x - px(52)
        c:icon("../icons/wifi", x + px(20), px(55), 38, 0x44)
    end
    if book then
        local label = Shelves.short(book.title)
        local tw = c:text(label, 0, 0, 30, { measure = true, width = px(330) })
        local w = tw + px(86)
        x = x - px(24) - w
        Scene.round(c.bb, x, px(26), w, px(58), px(29), 0x22, px(3))
        c:icon("i-book", x + px(38), px(55), 34, 0x22)
        c:text(label, x + px(64), px(66), 30, { width = px(330) })
        c:hit(x - px(14), 0, w + px(22), px(100), "resume", book.file)
    end
end

-- The next minute: only the time's own small spot changes.
function Head.minute(c, window)
    local d = c.dial
    if not d or not c.bb then return false end
    c.bb:paintRect(d.x, d.y, d.w, d.h, Blitbuffer.COLOR_WHITE)
    c:text(clock(), d.x + d.w, px(67), 32, { align = "right", face = "strong" })
    UIManager:setDirty(window, function() return "ui", Geom:new{ x = c.area.x + d.x, y = c.area.y + d.y, w = d.w, h = d.h } end)
    return true
end

function Head.today(c) c:text(os.date("%A ") .. tonumber(os.date("%d")), px(48), px(68), 34) end

-- The line above a page that has a title of its own.
function Head.bar(width, book, tapped)
    local left = math.floor((Device.screen:getWidth() - width) / 2)
    return Canvas:new{ width = width, height = px(Head.BAR), left = left, tapped = tapped, draw = function(c)
        Head.today(c)
        Head.corner(c, book)
    end }
end

return Head
