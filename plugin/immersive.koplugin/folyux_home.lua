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
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local Covers = require("folyux_covers")
local Head = require("tindle_head")
local Index = require("folyux_index")
local Library = require("folyux_library")
local Listen = require("immersive_listen")
local Prefs = require("folyux_prefs")
local UI = require("folyux_ui")
local Screen = Device.screen

local TABS = { { "home", "Library", "library" }, { "get", "Get books", "download" }, { "month", "Month" }, { "sound", "Sound" }, { "more", "More", "settings" } }

local PARTS = { home = "case", get = "shop", month = "month", library = "library", sound = "sound" }
local WHOLE = { home = true, get = true, month = true } -- these draw their own upper edge

local Home = InputContainer:extend{
    name = "immersive_home",
    covers_fullscreen = true,
    ui = nil, -- the file manager, which stays open underneath
    tab = "home",
}

local function exists(file) return file and lfs.attributes(file, "mode") == "file" end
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

-- A tap on what every page has at the top.
function Home:headTapped(what, arg)
    if what == "controls" then self.menu = require("folyux_controls").open(self.ui, true)
    elseif what == "resume" then self:read(arg) end
end

function Home:tabBar(width)
    local px = UI.px
    local row, cell_w = HorizontalGroup:new{}, math.floor(width / #TABS)
    for _, tab in ipairs(TABS) do
        local id, name = tab[1], tab[2]
        local on = self.tab == id or id == "home" and self.tab == "library"
        local cell = UI.Tap:new{
            id = "tab_" .. id,
            callback = function() self:open(id) end,
            UI.center(cell_w, px(60), VerticalGroup:new{ UI.patch(tab[3] or id, on), UI.gap(1), UI.text(name, on and "strong" or "sans", 12, cell_w, not on and UI.GRAY or nil) }),
        }
        self.cells["tab_" .. id] = cell
        table.insert(row, cell)
    end
    return VerticalGroup:new{ UI.rule(width), row }
end

function Home:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.library = self.library or Library.new(self)
    self.sound = self.sound or require("immersive_sound").new(self)
    self.month = self.month or require("tindle_month").new(self)
    self.case = self.case or require("tindle_library").new(self)
    self.shop = self.shop or require("immersive_get").new(self)
    self.cells, self.wanted = {}, {}
    if not self.ges_events or not self.ges_events.Swipe then
        self.ges_events = { Swipe = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } } }
    end
    local margin = UI.px(26)
    local width = self.dimen.w - 2 * margin
    local tabs, part = self:tabBar(self.dimen.w), self:part()
    local height = self.dimen.h - tabs:getSize().h
    local page
    if WHOLE[self.tab] then
        page = part:build(width, height)
        self.head = page
    else
        self.head = Head.bar(width, self:recent(1)[1], function(what, arg) self:headTapped(what, arg) end)
        local rest = height - self.head:getSize().h
        page = UI.column("left", self.head, TopContainer:new{ dimen = Geom:new{ w = width, h = rest }, part:build(width, rest) })
    end
    self[1] = FrameContainer:new{
        width = self.dimen.w, height = self.dimen.h, bordersize = 0, padding = 0, margin = 0, background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{ align = "left", HorizontalGroup:new{ HorizontalSpan:new{ width = margin }, page }, tabs },
    }
    self.drawn = self:content()
    if #self.wanted > 0 then Covers.request(self.wanted, function() self:refresh() end) end
end

-- The page of the open tab.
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
    else return self:part():content()
    end
    return table.concat(parts, "\n")
end

function Home:refreshIfChanged()
    if not self.closed and self:content() ~= self.drawn then self:refresh() end
end

function Home:open(tab)
    if tab == "more" then
        self.menu = require("folyux_menu").open(self.ui, true)
        return
    end
    if tab == self.tab and self:part():back() then return end
    self.tab, self.case.page = tab, 1
    self:refresh("partial")
    if self:part().opened then self:part():opened() end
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
    -- The clock moves on, and with it nothing else; the battery and the statistics follow now and then.
    self.tick = function()
        if os.date("*t").min % 10 == 0 or not Head.minute(self.head, self) then self:refresh() end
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
