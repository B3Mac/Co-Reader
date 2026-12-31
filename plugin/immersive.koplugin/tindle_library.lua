--[[
The first page of the main window: the library as a bookcase, with the book being read standing large on the top
shelf, what is known about it beside it, and the others on the shelves below. After the Library page of Tindle OS by
tejalgoyal2, AGPL-3.0, joined with our own home screen.
]]
local Screen = require("device").screen
local Canvas = require("tindle_canvas")
local Head = require("tindle_head")
local Index = require("folyux_index")
local Listen = require("immersive_listen")
local Prefs = require("folyux_prefs")
local Scene = require("tindle_scene")
local Shelves = require("tindle_shelves")
local Stats = require("folyux_stats")
local px = Scene.px

local Case = {}
Case.__index = Case

local M, LEAST, MOST = 48, 330, 560 -- the margin, and how high the large cover may be

function Case.new(window) return setmetatable({ window = window, page = 1 }, Case) end

-- The book being read, and the others by shelf.
function Case:books()
    local recent = self.window:recent(12)
    local current = table.remove(recent, 1)
    local known, on = {}, {}
    for _, b in ipairs(Index.load()) do known[b.file] = b end
    local function once(list, b)
        if b and not on[b.file] then on[b.file] = true; list[#list + 1] = b end
    end
    if current then on[current.file] = true end
    local also, queued, unread, hold, done = {}, {}, {}, {}, {}
    for _, b in ipairs(Index.nextBooks()) do once(queued, b) end
    for _, e in ipairs(recent) do
        local b = known[e.file] or { file = e.file, title = e.title, author = e.author, percent = e.percent, status = e.finished and "complete" or "reading" }
        if b.status == "reading" then once(also, b) elseif b.status == "complete" then once(done, b) end
    end
    local order = Prefs.get("library_order")
    for _, b in ipairs(Index.list{ state = "all", order = (order == "added" or order == "read") and order or "title" }) do
        local state = Index.state(b)
        once(state == "reading" and also or state == "finished" and done or state == "hold" and hold or unread, b)
    end
    return current, {
        { label = "Also reading", front = true, items = also }, { label = "Read next", front = true, items = queued },
        { label = "To read", items = unread }, { label = "On hold", items = hold }, { label = "Finished", items = done },
    }
end

local function percent(part) return string.format("%d%%", math.floor(part * 100 + 0.5)) end

-- What stands beside the large cover: lines from the top, the buttons at the bottom.
function Case:about(c, entry, x, top, floor, width)
    local audio = Listen.of(entry.file)
    local last, chapter = G_reader_settings:readSetting("folyux_last_book"), nil
    -- listened on elsewhere: the chapter is known once the book is open
    if last and last.file == entry.file and not (audio and audio.part) then chapter = last.chapter end
    local progress = entry.percent and percent(entry.percent)
    if entry.finished then progress = "Finished"
    elseif entry.pages and entry.percent then
        local settings = require("docsettings"):open(entry.file)
        local left = Stats.left(settings:readSetting("partial_md5_checksum"), entry.pages, entry.percent)
        if left and left >= 60 then progress = progress .. "  ·  " .. Stats.duration(left) .. " left" end
    end
    local title, button = Shelves.short(entry.title), px(88)
    local series = entry.series or entry.title:match("%((.-)%)%s*$")
    local room = floor - top - button - px(20)
    local function lines(way, measure)
        local y = top
        local function para(str, face, size, n, tone, before)
            y = y + px(before)
            y = y + c:para(str, x, y, width, size, n, { face = face, tone = tone, measure = measure })
        end
        para(title, "display", way.size, way.lines, 0x11, 0)
        if series and way.series then para(series, "sans", 28, 1, 0x66, 4) end
        if entry.author then para(entry.author, "sans", 34, 1, 0x44, 6) end
        if chapter and way.chapter then para(chapter, "serif", 34, 1, 0x22, way.air) end
        if entry.percent then
            y = y + px(way.air)
            if not measure then
                Scene.stroke(c.bb, { { x, y + px(5) }, { x + width * 0.5, y + px(6) }, { x + width, y + px(5) } }, px(3), 0x99, 5, px(1.2))
                local read = width * math.max(0, math.min(1, entry.finished and 1 or entry.percent))
                if read > px(4) then Scene.stroke(c.bb, { { x + px(3), y + px(5) }, { x + read, y + px(6) } }, px(10), 0x22, 6, px(1)) end
            end
            y = y + px(18)
        end
        if progress then para(progress, "sans", 30, 1, 0x22, 6) end
        if audio then
            y = y + px(way.air * 0.6)
            if not measure then
                c:icon("../icons/headphones", x + px(18), y + px(20), 38, 0x22)
                c:text(audio.text, x + px(50), y + px(31), 30, { width = width - px(50) })
            end
            y = y + px(42)
            if audio.synced and way.synced then para("In step with Audiobookshelf", "sans", 25, 1, 0x77, 2) end
        end
        return y - top
    end
    for i, way in ipairs{
        { size = 58, lines = 2, series = true, chapter = true, synced = true, air = 26 }, { size = 52, lines = 2, series = true, chapter = true, synced = true, air = 16 },
        { size = 52, lines = 2, chapter = true, synced = true, air = 14 }, { size = 46, lines = 2, chapter = true, air = 12 },
        { size = 44, lines = 1, chapter = true, air = 10 }, { size = 40, lines = 1, air = 6 },
    } do
        if lines(way, true) <= room or i == 6 then lines(way) break end
    end
    local function press(label, icon, bx, w, what, dark)
        local y = floor - button - px(6)
        c:rect(bx, y, w, button, dark and 0x33 or 0xE8, 30)
        local tw = c:text(label, 0, 0, 38, { face = "strong", measure = true })
        local left = bx + (w - tw - px(56)) / 2
        c:icon(icon, left + px(20), y + button / 2, 40, dark and 255 or 0x22)
        c:text(label, left + px(56), y + button / 2 + px(14), 38, { face = "strong", tone = dark and 255 or 0x22 })
        c:hit(bx, y - px(8), w, button + px(16), what, entry)
    end
    if audio then
        local w = math.floor((width - px(20)) / 2)
        press("Listen", "../icons/headphones", x, w, "listen", true)
        press("Read", "i-book", x + w + px(20), w, "read")
    else press(entry.finished and "Open" or "Read", "i-book", x, math.min(width, px(360)), "read", true) end
end

function Case:header(c)
    local W, m = c.W, px(M)
    local stand = Head.hills(c, px(140), px(64), 71)
    Head.corner(c)
    local wide = c:text("Library", m - px(3), px(130), 88, { face = "display" })
    local stats, parts = Stats.short(), {}
    if stats.today >= 60 then parts[1] = Stats.duration(stats.today) .. " today" end
    if stats.streak > 1 then parts[#parts + 1] = stats.streak .. " days in a row" end
    if stats.goal then parts[#parts + 1] = stats.finished .. " of " .. stats.goal .. " books" end
    local x = W - m
    for _, tool in ipairs{ { "library", "list" }, { "find", "search" }, { "server", "download" } } do
        c:icon("../icons/" .. tool[2], x - px(20), px(126), 46, 0x22)
        c:hit(x - px(56), px(86), px(92), px(84), tool[1])
        x = x - px(92)
    end
    local at = m + wide + px(26)
    if #parts > 0 then
        local w = c:text(table.concat(parts, "  ·  "), at, px(128), 27, { tone = 0x55, width = x - at - px(10) })
        c:hit(at - px(16), px(80), w + px(32), px(80), "stats")
        at = at + w
    end
    if x - at > px(110) then stand("cabin", (at + x) / 2, 58) end -- the cabin, where there is room for it
end

function Case:compose(c)
    local W, H, m, wanted = c.W, c.H, px(M), self.window.wanted
    local width = W - 2 * m
    self:header(c)
    local current, sections = self:books()
    local planks = Shelves.planks(sections, width)
    local function need(p) return px(p.label and Shelves.LABEL or 0) + px(Shelves.STEP) end
    -- where each page begins, and how high the large cover is on the first
    local top, starts, tall = px(Head.TOP), { 1 }, 0
    local room = H - top - px(Shelves.LABEL + 12 + 30)
    local i, y = 1, 0
    if current then
        while planks[i] and y + need(planks[i]) <= room - px(LEAST) do y = y + need(planks[i]); i = i + 1 end
        self.empty = not planks[i] and y + px(Shelves.STEP) <= room - px(LEAST + 60) -- a board with nobody on it yet
        if self.empty then y = y + px(Shelves.STEP) end
        tall = math.min(px(MOST), room - y)
        starts[2] = planks[i] and i or nil
    end
    while planks[i] do -- the pages after it are all shelves
        y = px(56)
        local from = i
        while planks[i] and (i == from or y + need(planks[i]) <= H - top) do y = y + need(planks[i]); i = i + 1 end
        starts[#starts + 1] = planks[i] and i or nil
    end
    self.pages = #starts
    self.page = math.min(self.page, self.pages)
    y = top
    local first, on = starts[self.page], current and self.page == 1
    local stop = (starts[self.page + 1] or #planks + 1) - 1
    if self.page < self.pages then
        local w = c:text("More shelves ›", W - m, y + px(34), 30, { align = "right", tone = 0x55 })
        c:hit(W - m - w - px(30), y - px(10), w + px(30) + m, px(64), "turn", 1)
    end
    if on then
        c:text("Reading now", m, y + px(34), 30, { tone = 0x55 })
        local floor = y + px(Shelves.LABEL + 12) + tall
        local cw = math.floor(tall * 2 / 3)
        Shelves.cover(c, { file = current.file, title = current.title, author = current.author, percent = current.percent, status = current.finished and "complete" or "reading" },
            m, floor, cw, tall, wanted)
        c:hit(m, floor - tall, cw, tall, "read", current)
        self:about(c, current, m + cw + px(46), floor - tall, floor, width - cw - px(46))
        Shelves.board(c, floor, 0, 0, 0)
        y = floor + px(30)
    elseif self.page > 1 then
        local w = c:text("‹ Back", m, y + px(34), 30, { tone = 0x55 })
        c:hit(0, y - px(10), m + w + px(30), px(64), "turn", -1)
        y = y + px(56)
    end
    if not current and #planks == 0 then
        c:para("No books yet. Copy books to the “Books” folder and they appear here, or fetch them from Audiobookshelf with the arrow above.", m, y + px(60), width, 40, 6, { face = "serif" })
        y = y + px(320)
        Shelves.plank(c, { things = {}, room = width }, 1, y, m, width, wanted)
        return
    end
    for n = first, stop do y = Shelves.plank(c, planks[n], n, y, m, width, wanted) end
    -- boards with nobody on them yet
    while (on and self.empty or not on and self.page == self.pages) and y + px(Shelves.STEP) <= H do
        stop = stop + 1
        y = Shelves.plank(c, { things = {}, room = width }, stop, y, m, width, wanted)
    end
end

function Case:build(width, height)
    return Canvas:new{ width = width, height = height, left = math.floor((Screen:getWidth() - width) / 2),
        draw = function(c) self:compose(c) end,
        tapped = function(what, arg) self:tapped(what, arg) end,
        held = function(what, arg) if type(arg) == "table" and arg.file and what ~= "listen" then self:options(arg) end end }
end

-- The menu of a book. One that is not among the books of the library has a short one.
function Case:options(book)
    for _, b in ipairs(Index.load()) do if b.file == book.file then return self.window.library:options(b) end end
    self.window.library:options{ file = book.file, title = book.title, percent = book.percent, status = book.finished and "complete" or book.status or "reading" }
end

function Case:tapped(what, arg)
    local window = self.window
    if what == "listen" then window:listen(arg.file)
    elseif what == "read" or what == "front" then window:read(arg.file)
    elseif what == "spine" then self:options(arg) -- a spine is narrow: it says first which book it is
    elseif what == "turn" then self:turn(arg)
    elseif what == "library" then window:open("library")
    elseif what == "find" then window.library:ask()
    elseif what == "server" then require("immersive_server").open(window.ui)
    elseif what == "stats" then window.stats = require("folyux_statspage").open(window.ui)
    else window:headTapped(what, arg) end
end

function Case:turn(by)
    local page = math.max(1, math.min(self.pages or 1, self.page + by))
    if page == self.page then return end
    self.page = page
    self.window:refresh()
end
function Case:back()
    if self.page == 1 then return false end
    self.page = 1
    self.window:refresh()
    return true
end

-- What this page says about books: it is only drawn again when that is different.
function Case:content()
    local parts, current, sections = {}, self:books()
    if current then
        local audio = Listen.of(current.file)
        parts[1] = table.concat({ current.title, current.author or "", current.percent or "", tostring(current.finished), audio and audio.text or "", tostring(audio and audio.synced) }, "|")
    end
    for _, s in ipairs(sections) do
        for _, b in ipairs(s.items) do parts[#parts + 1] = table.concat({ s.label, b.file, Index.title(b), Index.author(b) or "", Listen.part(b.file, b.percent) or "" }, "|") end
    end
    parts[#parts + 1] = Prefs.get("goal") or ""
    return table.concat(parts, "\n")
end

return Case
