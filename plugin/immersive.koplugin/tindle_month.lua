--[[
The Month page: the month as a valley, a hill for every week. A tree grows on each day that was read or listened,
taller the longer it was. Below it, what was read on the day that is tapped. After the Today page of Tindle OS by
tejalgoyal2, AGPL-3.0, home.lua and sleep.lua; the days come from KOReader's reading statistics and, for listening
on the phone, from Audiobookshelf.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Screen = require("device").screen
local Canvas = require("tindle_canvas")
local Head = require("tindle_head")
local Shelves = require("tindle_shelves")
local Prefs = require("folyux_prefs")
local Scene = require("tindle_scene")
local Stats = require("folyux_stats")
local UI = require("folyux_ui")
local Valley = require("tindle_valley")
local lfs = require("libs/libkoreader-lfs")
local px = Scene.px

local Month = {}
Month.__index = Month

local NAMES = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
local DAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
local FIRST, ROW = 384, 74

-- ago: months before this one. day: the one that is looked at, or nil for today.
function Month.new(window) return setmetatable({ window = window, ago = 0 }, Month) end

local function noon(y, m, d) return os.time{ year = y, month = m, day = d, hour = 12 } end
local function firstDay() return G_reader_settings:readSetting("calendar_start_day_of_week") or 2 end -- 1 is Sunday
local function heard() -- seconds listened on the phone, by date
    local found, Heard = pcall(require, "coreader_heard")
    return found and Heard.days() or {}
end

-- What is known about a month.
function Month.facts(ago)
    local now = os.date("*t")
    local start = os.date("*t", noon(now.year, now.month - ago, 1))
    local days = os.date("*t", noon(start.year, start.month + 1, 0)).day
    local read, pages = Stats.month(start.year, start.month)
    local phone, listened, minutes, total, active = heard(), {}, {}, 0, 0
    for d = 1, days do
        listened[d] = tonumber(phone[("%04d-%02d-%02d"):format(start.year, start.month, d)]) or 0
        minutes[d] = ((read[d] or 0) + listened[d]) / 60
        total = total + minutes[d] * 60
        if minutes[d] >= 1 then active = active + 1 end
    end
    return { year = start.year, month = start.month, days = days, lead = (start.wday - firstDay()) % 7, today = ago == 0 and now.day or nil,
        read = read, listened = listened, minutes = minutes, total = total, active = active, pages = pages }
end

local function land(f, W, first, more)
    local weeks, now = math.ceil((f.lead + f.days) / 7), os.date("*t")
    local hour = Scene.hour(now.hour)
    local dark = hour == "night" or hour == "dusk"
    local pitch = px(weeks > 5 and 92 or weeks < 5 and 126 or 108)
    local o = { W = W, M = px(48), H = first + weeks * pitch + px(4), year = f.year, month = f.month, weeks = weeks, first = first, pitch = pitch,
        tall = 0.56, hour = dark and "night" or "day", lead = f.lead, days = f.days, upto = f.today and f.today - 1 or f.days, minutes = f.minutes,
        moon = dark and Scene.moon(os.time()) or nil, moon_x = math.floor(W * 0.7), moon_y = px(156), moon_r = px(dark and 52 or 42), quiet = px(340) }
    for k, v in pairs(more or {}) do o[k] = v end
    return o
end

function Month:shown() return Month.facts(self.ago) end

function Month:compose(c)
    local f = self:shown()
    local W, M = c.W, px(48)
    local o = land(f, W, px(FIRST))
    o.crests = Scene.paint(c.bb, o, "month")
    local day = self.day or f.today or nil
    for d = 1, f.days do
        Valley.day(c, o, d, d == f.today, d == day)
        local x, y = Valley.cell(o, d)
        c:hit(x, y, (W - 2 * M) / 7, o.pitch, "day", d)
    end
    Head.today(c)
    Head.corner(c, self.window:recent(1)[1])
    -- the name of the month, and the arrows
    c:text(Stats.MONTHS[f.month]:sub(1, 3):upper() .. " " .. f.year, M - px(4), px(188), 104, { face = "display" })
    c:text("‹", W - M - px(118), px(182), 74, { align = "center" })
    c:text("›", W - M - px(20), px(182), 74, { align = "center", tone = self.ago == 0 and 0xBB or nil })
    c:hit(W - M - px(180), px(112), px(110), px(110), "step", 1)
    c:hit(W - M - px(70), px(112), px(70) + M, px(110), "step", -1)
    for i = 0, 6 do
        c:text(NAMES[(firstDay() - 1 + i) % 7 + 1], M + (i + Valley.lean) * (W - 2 * M) / 7, px(256), 27, { align = "center", tone = 0x55 })
    end
    self:list(c, f, day, o.H, c.H)
end

-- What was read on a day, or else in the whole month.
function Month:list(c, f, day, y, bottom)
    local W, M = c.W, px(48)
    local title = day == f.today and day and "Today" or day and DAYS[os.date("*t", noon(f.year, f.month, day)).wday] .. " " .. day or Stats.MONTHS[f.month]
    c:text(title, M - px(2), y + px(62), 50, { face = "display" })
    local more = "All statistics ›"
    local w = c:text(more, W - M, y + px(58), 32, { align = "right", tone = 0x55 })
    c:hit(W - M - w - px(30), y, w + px(30) + M, px(90), "stats")
    y = y + px(88)
    local rows = {}
    local function row(icon, text, note) rows[#rows + 1] = { icon, text, note } end
    if day then
        for _, book in ipairs((f.read[day] or 0) > 0 and Stats.day(f.year, f.month, day) or {}) do
            if book.seconds >= 60 then row("library", Shelves.short(book.title), Stats.duration(book.seconds)) end
        end
        if f.listened[day] >= 60 then row("headphones", "Listened on your phone", Stats.duration(f.listened[day])) end
        local goal = Prefs.get("daily_goal")
        if goal and day == f.today then
            local done = f.minutes[day] >= goal
            table.insert(rows, 1, { done and "i-check" or "ring", goal .. " minutes a day", done and "done" or math.ceil(goal - f.minutes[day]) .. " min to go" })
        end
    end
    local parts = { f.active == 1 and "1 day" or f.active .. " days", Stats.duration(f.total) }
    if f.pages > 0 then parts[#parts + 1] = f.pages .. (f.pages == 1 and " page" or " pages") end
    local streak = f.today and Stats.short().streak or 0
    if streak > 1 then parts[#parts + 1] = streak .. " days in a row" end
    local foot = bottom - px(34)
    local fits = math.max(0, math.floor((foot - px(50) - y) / px(ROW)))
    if #rows == 0 and fits > 0 then
        local future = f.today and day and day > f.today
        c:text(future and "Still to come." or day == f.today and day and "Nothing read yet." or day and "Nothing was read." or "Tap a day to see what was read.",
            M, y + px(48), 36, { face = "serif", tone = 0x66 })
    end
    for i = 1, math.min(#rows, fits) do
        local r, base = rows[i], y + (i - 1) * px(ROW) + px(48)
        local cy = base - px(12)
        if r[1] == "ring" then Scene.round(c.bb, M, cy - px(21), px(42), px(42), px(21), 0x66, px(4))
        elseif r[1] == "i-check" then
            c:rect(M, cy - px(21), px(42), px(42), 0x55, 21)
            Scene.stand(c.bb, "i-check", M + px(21), cy + px(16), px(32), 255, 255)
        else c:icon("../icons/" .. r[1], M + px(21), cy, 44, 0x44) end
        local right = W - M - c:text(r[3], W - M, base, 32, { align = "right", tone = 0x55 })
        c:text(r[2], M + px(66), base, 38, { face = "serif", width = right - M - px(96) })
    end
    if foot > y then c:text(f.active == 0 and "Nothing read in " .. Stats.MONTHS[f.month] .. "." or table.concat(parts, "   ·   "), M, foot, 32, { tone = 0x55, width = W - 2 * M }) end
end

function Month:build(width, height)
    local left = math.floor((Screen:getWidth() - width) / 2)
    return Canvas:new{ width = width, height = height, left = left,
        draw = function(c) self:compose(c) end,
        tapped = function(what, arg)
            if what == "day" then self.day = arg; self.window:refresh()
            elseif what == "step" then self:turn(-arg)
            elseif what == "stats" then self.window.stats = require("folyux_statspage").open(self.window.ui)
            else self.window:headTapped(what, arg) end
        end }
end

function Month:turn(by)
    local ago = math.max(0, math.min(240, self.ago - by))
    if ago == self.ago then return end
    self.ago, self.day = ago, nil
    self.window:refresh()
end

function Month:opened()
    self.ago, self.day = 0, nil
    local found, Heard = pcall(require, "coreader_heard")
    if found then Heard.look(function() self.window:refreshIfChanged() end) end
end
function Month:content()
    local f = self:shown()
    return table.concat({ os.date("%Y-%m-%d"), self.ago, self.day or "", f.total, f.pages }, "|")
end
-- The tab was tapped again: back to today.
function Month:back()
    if self.ago == 0 and not self.day then return false end
    self.ago, self.day = 0, nil
    self.window:refresh()
    return true
end

------------------------------------------------------------------ asleep

-- This month over the whole screen, without numbers: the Kindle may sleep past midnight.
function Month.asleep(file)
    local W, H = math.min(Screen:getWidth(), Screen:getHeight()), math.max(Screen:getWidth(), Screen:getHeight())
    local f = Month.facts(0)
    local c = setmetatable({ W = W, H = H, bb = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8), hits = {} }, { __index = Canvas })
    c.bb:fill(Blitbuffer.COLOR_WHITE)
    local weeks = math.ceil((f.lead + f.days) / 7)
    local o = land(f, W, px(720), { M = 0, H = H, pitch = math.floor((H - px(760)) / weeks), tall = 1.5, hour = "night", moon = Scene.moon(os.time()),
        moon_x = math.floor(W * 0.76), moon_y = px(330), moon_r = px(96), size = 1.9, alone = true, quiet = px(340) })
    o.upto = nil
    o.crests = Scene.paint(c.bb, o, "asleep")
    local col = W / 7
    for d = 1, f.days do
        local slot = o.lead + d - 1
        local x, week = slot % 7 * col, math.floor(slot / 7) + 1
        Scene.day(c.bb, o, d, x, col, week)
        if d == f.today then Valley.today(c.bb, o, x + col * 0.2, o.crests[week][math.floor(x + col * 0.2)], o.size, true) end
    end
    c:text(Stats.MONTHS[f.month], px(64), px(230), 150, { face = "display" })
    c:text(tostring(f.year), px(70), px(300), 48, { face = "display" })
    c.bb:writePNG(file .. ".new.png")
    os.rename(file .. ".new.png", file)
    c.bb:free()
end

return Month
