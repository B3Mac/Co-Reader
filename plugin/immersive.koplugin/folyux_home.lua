--[[--
The main window: a status line, one page, and the tabs at the bottom.

It lies over KOReader's file browser, which stays open underneath. The Home page is here, the
others are in folyux_library.lua and immersive_sound.lua.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local TopContainer = require("ui/widget/container/topcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local datetime = require("datetime")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local Covers = require("folyux_covers")
local Index = require("folyux_index")
local Library = require("folyux_library")
local Listen = require("immersive_listen")
local Prefs = require("folyux_prefs")
local Stats = require("folyux_stats")
local UI = require("folyux_ui")
local Screen = Device.screen

local TABS = { { "home", "Home" }, { "month", "Month" }, { "library", "Books" }, { "sound", "Sound" } }

local PARTS = { home = "", month = "month", library = "library", sound = "sound" }

local Home = InputContainer:extend{
    name = "immersive_home",
    covers_fullscreen = true,
    ui = nil, -- the file manager, which stays open underneath
    tab = "home",
}

local function exists(file) return file and lfs.attributes(file, "mode") == "file" end
local function percent(part) return string.format("%d%%", math.floor(part * 100 + 0.5)) end

-- What was read lately, newest first.
function Home:recent(count)
    local list = {}
    local books = {}
    for _, book in ipairs(Index.load()) do books[book.file] = book end
    local found, isReading = 0, Index.readingTest()
    for _, item in ipairs(require("readhistory").hist) do
        if found >= count then break end
        if isReading(item.file) and exists(item.file) then
            found = found + 1
            local book = books[item.file] or { file = item.file }
            local info = require("ui/widget/booklist").getBookInfo(item.file) or {}
            list[#list + 1] = {
                time = item.time, file = item.file, title = Index.title(book), author = Index.author(book), series = Index.series(book),
                percent = Listen.part(item.file, info.percent_finished), pages = info.pages, finished = info.status == "complete",
            }
        end
    end
    table.sort(list, function(a, b) return a.time > b.time end)
    return list
end

local function opened(self, entry)
    self:read(entry.file)
end

function Home:statusBar(width)
    local px = UI.px
    local clock = UI.text(datetime.secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock")), "sans", 13)
    local right = HorizontalGroup:new{}
    if require("ui/network/manager"):isWifiOn() then
        table.insert(right, UI.text("Wi-Fi", "sans", 13))
        table.insert(right, UI.space(14))
    end
    if Device:hasBattery() then
        local full = Device:getPowerDevice():getCapacity()
        table.insert(right, UI.text(full .. "%", "sans", 13))
        table.insert(right, UI.space(5))
        table.insert(right, UI.Battery:new{ full = full })
    end
    self.cells.menu = UI.tapArea("menu", UI.icon("settings", 24), px(50), px(44), function()
        self.menu = require("folyux_controls").open(self.ui, true)
    end, true)
    table.insert(right, self.cells.menu)
    return UI.between(width, clock, right)
end

function Home:tabBar(width)
    local px = UI.px
    local row, cell_w = HorizontalGroup:new{}, math.floor(width / #TABS)
    for _, tab in ipairs(TABS) do
        local id, name = tab[1], tab[2]
        local on = self.tab == id
        local cell = UI.Tap:new{
            id = "tab_" .. id,
            callback = function() self:open(id) end,
            UI.center(cell_w, px(60), VerticalGroup:new{ UI.patch(id, on), UI.gap(1), UI.text(name, on and "strong" or "sans", 12, cell_w, not on and UI.GRAY or nil) }),
        }
        self.cells["tab_" .. id] = cell
        table.insert(row, cell)
    end
    return VerticalGroup:new{ UI.rule(width), row }
end

-- The book being read: a large cover, and what is known about it.
function Home:current(entry, width, height)
    local px = UI.px
    local cover_w = math.floor(math.min(height * 2 / 3, width * 0.46))
    local cover_h = math.floor(cover_w * 1.5)
    local text_w = width - cover_w - px(24)
    local cover = UI.cover(entry, cover_w, cover_h, self.wanted)
    local chapter = entry.note
    if entry.file then
        local last = G_reader_settings:readSetting("folyux_last_book")
        local audio = Listen.of(entry.file)
        -- listened on elsewhere: the chapter is known once the book is open
        if last and last.file == entry.file and not (audio and audio.part) then chapter = last.chapter end
    end
    local progress = entry.percent and percent(entry.percent)
    if entry.finished then
        progress = "Finished"
    elseif entry.pages and entry.percent then
        local settings = require("docsettings"):open(entry.file)
        local left = Stats.left(settings:readSetting("partial_md5_checksum"), entry.pages, entry.percent)
        if left and left >= 60 then progress = progress .. "  ·  " .. Stats.duration(left) .. " left" end
    end
    local go = function() opened(self, entry) end
    local audio = Listen.of(entry.file)
    local function buttons()
        if not audio then
            self.cells.continue = UI.button("continue", entry.finished and "Open" or "Continue", math.min(text_w, px(200)), go)
            return self.cells.continue
        end
        local gap = px(12)
        local button_w = math.floor(math.min((text_w - gap) / 2, px(170)))
        self.cells.listen = UI.button("listen", "Listen", button_w, function() self:listen(entry.file) end, true)
        self.cells.continue = UI.button("continue", "Read", button_w, go)
        return HorizontalGroup:new{ self.cells.listen, HorizontalSpan:new{ width = gap }, self.cells.continue }
    end
    local function heard(bare)
        return UI.column("left",
            HorizontalGroup:new{ align = "center", UI.icon("headphones", 18), UI.space(8), UI.text(audio.text, "sans", 14, text_w - px(26)) },
            audio.synced and not bare and UI.text("In step with Audiobookshelf", "sans", 12, text_w, UI.GRAY))
    end
    self.cells.current = UI.Tap:new{ id = "current", callback = go, cover }
    -- A long title, a series and an audiobook can be more than there is room for. What says least goes first.
    local short = entry.title:gsub("%s*[%(%[].-[%)%]]%s*$", ""):gsub("^%s+", "")
    if short == "" then short = entry.title end
    local text
    for _, way in ipairs{
        { size = 25, lines = 4, series = true, air = 1 }, { size = 25, lines = 3, short = true, series = true, air = 1 },
        { size = 25, lines = 4, air = 1 }, { size = 25, lines = 4, short = true, air = 1 },
        { size = 25, lines = 3, short = true, air = 0.6 }, { size = 21, lines = 3, short = true, air = 0.5 },
        { size = 19, lines = 2, short = true, air = 0.35 }, { size = 19, lines = 2, short = true, air = 0.35, bare = true },
    } do
        local function gap(size) return UI.gap(math.floor(size * way.air + 0.5)) end
        if text then text:free() end
        text = UI.column("left",
            UI.lines(way.short and short or entry.title, "bold", way.size, text_w, way.lines),
            entry.author and gap(6), entry.author and UI.text(entry.author, "italic", 17, text_w),
            way.series and entry.series and UI.gap(4), way.series and entry.series and UI.text(entry.series, "serif", 15, text_w, UI.GRAY),
            chapter and not way.bare and gap(18), chapter and not way.bare and UI.lines(chapter, "serif", 15, text_w, way.air < 0.5 and 1 or 2),
            entry.percent and gap(12), entry.percent and UI.Progress:new{ width = text_w, part = entry.finished and 1 or entry.percent },
            progress and gap(8), progress and UI.text(progress, "sans", 14, text_w),
            audio and gap(10), audio and heard(way.bare), gap(20), buttons()
        )
        if text:getSize().h <= height then break end
    end
    return HorizontalGroup:new{ align = "center", self.cells.current, UI.space(24), text }
end

-- Today, the streak and the yearly goal.
function Home:strip(width)
    local px, stats = UI.px, Stats.short()
    local cell_w = math.floor((width - 2) / 3)
    local function cell(id, value, label, callback)
        self.cells[id] = UI.tapArea(id, VerticalGroup:new{
            UI.text(value, "serif", 20, cell_w - px(8)), UI.text(label, "sans", 12, cell_w - px(8), UI.GRAY),
        }, cell_w, px(66), callback)
        return self.cells[id]
    end
    local function calendar()
        self.stats = require("folyux_statspage").open(self.ui)
    end
    local line = function() return UI.rule(1, px(34)) end
    return VerticalGroup:new{
        UI.rule(width),
        HorizontalGroup:new{
            align = "center",
            cell("today", Stats.duration(stats.today), "read today", calendar), line(),
            cell("streak", stats.streak == 1 and "1 day" or stats.streak .. " days", "in a row", calendar), line(),
            cell("goal", stats.goal and stats.finished .. " of " .. stats.goal or tostring(stats.finished),
                stats.goal and "books in " .. stats.year or "books finished in " .. stats.year, function() self:setGoal() end),
        },
        UI.rule(width),
    }
end

function Home:setGoal()
    self.dialog = Stats.askGoal(function() self:refresh() end)
end

-- A row of covers: what was read lately, or the books of "Read next" (queued) when there are any.
function Home:shelf(entries, queued, width, height)
    local px = UI.px
    local gap, heading_h, text_h = px(16), px(40), px(56)
    local which = #queued > 0 and (Prefs.get("home_shelf") == "next" or #entries == 0) and "next" or "recent"
    if which == "next" then
        entries = {}
        for i, book in ipairs(queued) do
            entries[i] = { file = book.file, title = Index.title(book), author = Index.author(book), note = Library.note(book), book = book }
        end
    end
    self.cells.see_all = UI.Tap:new{ id = "see_all", callback = function()
        if which == "recent" then Prefs.set("library_order", "read") end
        self.library.author, self.library.series, self.library.text, self.library.page = nil, nil, nil, 1
        self.library.state = which == "next" and "next" or "all"
        self:open("library")
    end, UI.text("See all ›", "sans", 14) }
    local title
    if #queued == 0 then
        title = UI.text("Recent", "bold", 18)
    else
        title = UI.words({ { "recent", "Recent" }, { "next", "Read next" } }, which, function(value)
            Prefs.set("home_shelf", value)
            self:refresh()
        end, self.cells, "shelf_")
    end
    local heading = UI.center(width, heading_h, UI.between(width, title, self.cells.see_all))
    local columns = math.max(3, math.min(4, math.floor((width + gap) / px(120))))
    local cover_w = math.floor(math.min((width - (columns - 1) * gap) / columns, (height - heading_h - text_h) * 2 / 3))
    local cover_h = math.floor(cover_w * 1.5)
    local row = HorizontalGroup:new{ align = "top" }
    for i = 1, columns do
        local entry = entries[i]
        if not entry then break end
        local note = entry.finished and "Finished" or entry.note or entry.percent and percent(entry.percent) or "New"
        local cell = UI.Tap:new{
            id = which .. i,
            callback = function() opened(self, entry) end,
            hold_callback = entry.book and function() self.library:options(entry.book) end,
            VerticalGroup:new{
                align = "left", UI.cover(entry, cover_w, cover_h, self.wanted), UI.gap(5),
                UI.text(entry.title, "serif", 13, cover_w), UI.text(note, "sans", 12, cover_w, UI.GRAY),
            },
        }
        self.cells[which .. i] = cell
        if i > 1 then table.insert(row, HorizontalSpan:new{ width = gap }) end
        table.insert(row, cell)
    end
    return VerticalGroup:new{ align = "left", heading, row }
end

function Home:welcome(width, height)
    self.cells.continue = UI.button("continue", "Open your books", UI.px(220), function() self:open("library") end)
    return UI.center(width, height, UI.column("center",
        UI.icon("headphones", 84), UI.gap(12), UI.text("Immersive Reader", "bold", 30), UI.gap(10),
        UI.lines("The book you are reading appears here.", "serif", 18, math.floor(width * 0.8), 3, "center"), UI.gap(24), self.cells.continue))
end

function Home:homePage(width, height)
    local px, list = UI.px, self:recent(8)
    local entry = table.remove(list, 1)
    local queued = Index.nextBooks()
    local has_shelf = #list > 0 or #queued > 0
    local strip
    if width > height then -- sideways: two halves
        local half = math.floor((width - px(40)) / 2)
        strip = self:strip(half)
        local left = entry and self:current(entry, half, height - px(20)) or self:welcome(half, height)
        return HorizontalGroup:new{
            align = "top",
            UI.center(half, height, left), UI.space(40),
            UI.center(half, height, UI.column("left", strip, UI.gap(14),
                has_shelf and self:shelf(list, queued, half, height - strip:getSize().h - px(34)))),
        }
    end
    strip = self:strip(width)
    local shelf = has_shelf and self:shelf(list, queued, width, height)
    local top_h = height - strip:getSize().h - (shelf and shelf:getSize().h + px(22) or 0)
    local top = entry and self:current(entry, width, math.min(top_h - px(24), px(420))) or self:welcome(width, math.min(top_h, px(420)))
    return UI.column("left", UI.center(width, shelf and top_h or math.min(top_h, px(470)), top), strip, shelf and UI.gap(12), shelf)
end

function Home:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.library = self.library or Library.new(self)
    self.sound = self.sound or require("immersive_sound").new(self)
    self.month = self.month or require("tindle_month").new(self)
    self.cells, self.wanted = {}, {}
    if not self.ges_events or not self.ges_events.Swipe then
        self.ges_events = { Swipe = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } } }
    end
    local margin = UI.px(26)
    local width = self.dimen.w - 2 * margin
    local status, tabs = self:statusBar(width), self:tabBar(self.dimen.w)
    local height = self.dimen.h - status:getSize().h - tabs:getSize().h
    local part = self:part()
    local page = part and part:build(width, height) or self:homePage(width, height)
    self[1] = FrameContainer:new{
        width = self.dimen.w, height = self.dimen.h, bordersize = 0, padding = 0, margin = 0, background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            align = "left",
            HorizontalGroup:new{ HorizontalSpan:new{ width = margin }, status },
            HorizontalGroup:new{ HorizontalSpan:new{ width = margin }, TopContainer:new{ dimen = Geom:new{ w = width, h = height }, page } },
            tabs,
        },
    }
    self.drawn = self:content()
    if #self.wanted > 0 then Covers.request(self.wanted, function() self:refresh() end) end
end

-- The page of the open tab, when it is not the Home page.
function Home:part() return self[PARTS[self.tab]] end

-- Draws the page again when something changed.
function Home:refresh(mode)
    if self.closed then return end
    self:free()
    self:init()
    UIManager:setDirty(self, mode or "ui")
end

-- What this page says about books. The screen is only drawn again when that is different.
function Home:content()
    local parts = {}
    if self.tab == "library" then
        local items, first = self.library:items(), Prefs.get("library_view") == "shelves" and 0 or (self.library.page - 1) * (self.library.per_page or 1)
        parts[1] = #items
        for i = first + 1, first + (self.library.per_page or 1) do
            local item = items[i]
            if not item then break end
            parts[#parts + 1] = item.name and item.name .. #item.books
                or table.concat({ item.file, Index.title(item), item.authors or "", item.series or "", Library.note(item) }, "|")
        end
    elseif self:part() then
        return self:part():content()
    else
        for i, entry in ipairs(self:recent(8)) do
            if i > 5 then break end
            local audio = i == 1 and Listen.of(entry.file)
            parts[i] = table.concat({ entry.title, entry.author or "", i == 1 and entry.series or "", entry.percent or "", tostring(entry.finished),
                audio and audio.text or "", tostring(audio and audio.synced) }, "|")
        end
        parts[#parts + 1] = Prefs.get("home_shelf")
        for _, book in ipairs(Index.nextBooks()) do
            parts[#parts + 1] = table.concat({ book.file, Index.title(book), Library.note(book) }, "|")
        end
        parts[#parts + 1] = Index.finishedIn(os.date("*t").year)
    end
    return table.concat(parts, "\n")
end

function Home:refreshIfChanged()
    if not self.closed and self:content() ~= self.drawn then self:refresh() end
end

function Home:open(tab)
    if tab == self.tab and self:part() and self:part():back() then return end
    self.tab = tab
    self:refresh("partial")
    if self:part() and self:part().opened then self:part():opened() end
end

function Home:onSwipe(_, ges)
    if ges.direction == "south" then
        self.menu = require("folyux_controls").open(self.ui, true)
    elseif self:part() and (ges.direction == "west" or ges.direction == "east") then
        self:part():turn(ges.direction == "west" and 1 or -1)
    end
    return true
end

function Home:read(file)
    require("immersive_compat").openFile(self.ui, file)
end

-- KOReader's file browser, at a file or at the books.
function Home:folders(file)
    local chooser = self.ui.file_chooser
    local path = file and util.splitFilePathName(file) or G_reader_settings:readSetting("home_dir") or Index.folders()[1]
    if path and lfs.attributes(path, "mode") == "directory" then chooser:changeToPath(path, file) end
    self:close()
end

-- Opens the book and plays it.
function Home:listen(file)
    require("coreader_sound").play_next = file
    self:read(file)
end

-- Audiobookshelf may know a newer place for the books read last. What it says is shown when it comes.
function Home:askServer()
    if self.closed then return end
    local files = {}
    for i, entry in ipairs(self:recent(4)) do files[i] = Listen.has(entry.file) and entry.file or nil end
    local list = {}
    for i = 1, 4 do list[#list + 1] = files[i] end
    require("coreader_ahead").look(list, function() self:refreshIfChanged() end)
end

function Home:onResume()
    require("coreader_ahead").forget()
    self:askServer()
end
Home.onNetworkConnected = Home.onResume

function Home:onShow()
    self:askServer()
    Index.update(function() self:refreshIfChanged() end)
    require("tindle_sleep").prepare()
    if self:part() and self:part().opened then self:part():opened() end
    -- The clock moves on without a flash.
    self.tick = function()
        self:refresh()
        self:askServer()
        UIManager:scheduleIn(61 - tonumber(os.date("%S")), self.tick)
    end
    UIManager:scheduleIn(61 - tonumber(os.date("%S")), self.tick)
end

function Home:close()
    if self.closed then return end
    UIManager:close(self, "full")
end

function Home:onCloseWidget()
    self.closed = true
    if self.tick then UIManager:unschedule(self.tick) end
    if Home.instance == self then Home.instance = nil end
end

-- A book is about to open: it takes the place of the file manager and of this screen.
function Home:onShowingReader() self:close() end
Home.onSetupShowReader = Home.onShowingReader

function Home:onScreenResize() self:refresh() end

function Home.show(ui, tab)
    if not ui then return end
    if Home.instance then Home.instance:close() end
    Home.instance = Home:new{ ui = ui, tab = tab }
    UIManager:show(Home.instance, "full")
    return Home.instance
end

UI.followScreen(Home)

return Home
