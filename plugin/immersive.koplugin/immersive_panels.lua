--[[--
The two panels inside a book, in the look of the home screen: the player (a tap in the middle of the
page) and the menu at the bottom (a swipe up). The plugin of the player, coreader.koplugin, uses these
in place of its own; what they do is all in there.
]]
local Blitbuffer = require("ffi/blitbuffer")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local Device = require("device")
local Event = require("ui/event")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local RightContainer = require("ui/widget/container/rightcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local datetime = require("datetime")
local Actions = require("folyux_actions")
local Parts = require("immersive_parts")
local UI = require("folyux_ui")
local plain = require("coreader_panels")
local Screen = Device.screen

local M = { syncText = plain.syncText, playerTitle = plain.playerTitle, shown = plain.shown }

------------------------------------------------------------------ a panel at the bottom

-- make(self, width) returns what is in it. It is rebuilt in place, and closed by a tap outside or a swipe down.
local Panel = InputContainer:extend{ covers_footer = true, make = nil, on_close = nil }

function Panel:init()
    if Device:hasKeys() then self.key_events = { Close = { { Device.input.group.Back } } } end
    self.ges_events = {
        TapOutside = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
        SwipeAway = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
    }
    self:layout()
end

-- The time, in the corner at the right. The page itself never shows it.
function Panel:clockText()
    self.time_shown = datetime.secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock"))
    return UI.text(self.time_shown, "sans", 13, nil, UI.GRAY)
end

function Panel:clock()
    self.clock_box = RightContainer:new{ dimen = Geom:new{ w = UI.px(64), h = UI.px(20) }, self:clockText() }
    return self.clock_box
end

function Panel:keepTime()
    self.next_minute = function()
        if self.closed then return end
        local box, old = self.clock_box, self.time_shown
        if box then
            local text = self:clockText()
            if self.time_shown ~= old then
                local before = box[1]:getSize()
                local right = box.dimen.x + before.w -- where it was painted
                box[1]:free()
                box[1] = text
                local w = math.max(before.w, text:getSize().w)
                UIManager:setDirty(self, function() return "ui", Geom:new{ x = right - w, y = box.dimen.y, w = w, h = before.h } end)
            else
                text:free()
            end
        end
        UIManager:scheduleIn(61 - tonumber(os.date("%S")), self.next_minute)
    end
    UIManager:scheduleIn(61 - tonumber(os.date("%S")), self.next_minute)
end

function Panel:layout()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.cells = {}
    local margin = UI.px(26)
    self.frame = FrameContainer:new{
        width = self.dimen.w, bordersize = 0, padding = 0, margin = 0,
        VerticalGroup:new{
            align = "left", UI.Edge:new{ width = self.dimen.w },
            FrameContainer:new{
                width = self.dimen.w, bordersize = 0, padding = 0, margin = 0, background = Blitbuffer.COLOR_WHITE,
                HorizontalGroup:new{ HorizontalSpan:new{ width = margin }, self.make(self, self.dimen.w - 2 * margin) },
            },
        },
    }
    -- known before it is painted: a tap can come first, right after a rebuild
    local h = self.frame:getSize().h
    self.frame.dimen = Geom:new{ x = 0, y = self.dimen.h - h, w = self.dimen.w, h = h }
    self[1] = BottomContainer:new{ dimen = self.dimen:copy(), self.frame }
end

function Panel:rebuild()
    if self.closed then return end
    local old = self.frame.dimen:copy()
    self[1]:free()
    self:layout()
    local now = self.frame.dimen
    -- one that got smaller uncovers part of the page
    UIManager:setDirty(now.h < old.h and "all" or self, function() return "ui", old:combine(self.frame.dimen) end)
end
Panel.refresh = Panel.rebuild

function Panel:open()
    UIManager:show(self, "ui")
    return self
end

function Panel:onShow()
    if self.clock_box then self:keepTime() end
    UIManager:setDirty(self, function() return "ui", self.frame.dimen end)
    return true
end

function Panel:close()
    if self.closed then return end
    self.closed = true
    UIManager:close(self)
    if self.on_close then self.on_close() end
end

function Panel:onCloseWidget()
    if self.next_minute then UIManager:unschedule(self.next_minute) end
    UIManager:setDirty(nil, function() return "ui", self.frame.dimen end)
end

function Panel:onClose()
    self:close()
    return true
end

function Panel:onTapOutside(_, ges)
    if ges.pos.y < self.frame.dimen.y then self:close() end
    return true
end

function Panel:onSwipeAway(_, ges)
    if ges.direction == "south" or ges.pos.y < self.frame.dimen.y then self:close() end
    return true
end

function Panel:onScreenResize() self:close() end

------------------------------------------------------------------ the menu at the bottom

local function bookTab(panel, plugin, reader, width)
    local px, pages, page = UI.px, reader.document:getPageCount(), reader:getCurrentPage()
    local function caption(p)
        local chapter = reader.toc and reader.toc:getTocTitleByPage(p)
        if not chapter or chapter == "" then chapter = reader.doc_props and reader.doc_props.display_title or "" end
        local where = UI.text(string.format("%d of %d", p, pages), "sans", 14)
        return UI.between(width, UI.text(chapter, "italic", 16, width - where:getSize().w - px(20)), where)
    end
    local box = UI.center(width, px(30), caption(page))
    panel.cells.progress = UI.Slider:new{
        width = width, value = page, min = 1, max = math.max(2, pages), parent = panel,
        callback = function(p)
            box[1]:free()
            box[1] = caption(p)
            UIManager:setDirty(panel, function() return "ui", box.dimen end)
        end,
        done = function(p)
            if p == reader:getCurrentPage() then return end
            if reader.link and not panel.moved then reader.link:addCurrentLocationToStack() end -- so that Back returns here
            panel.moved = true
            reader:handleEvent(Event:new("GotoPage", p))
        end,
    }
    -- The chapters before and after, by name. From Tindle OS.
    local toc, half = reader.toc, math.floor((width - px(24)) / 2)
    local function chapter(id, p, before)
        local name = p and toc:getTocTitleByPage(p) or ""
        if name == "" then return UI.center(half, px(40), UI.gap(1)) end
        local text = before and "‹  " .. name or name .. "  ›"
        local label = UI.text(text, "sans", 14, half)
        if label:getSize().w >= half then -- what is cut is the name, not the arrow
            label:free()
            label = UI.text(name, "sans", 14, half - px(22))
            label = before and HorizontalGroup:new{ UI.text("‹  ", "sans", 14), label } or HorizontalGroup:new{ label, UI.text("  ›", "sans", 14) }
        end
        local box = require("ui/widget/container/" .. (before and "left" or "right") .. "container"):new{ dimen = Geom:new{ w = half, h = px(40) }, label }
        panel.cells[id] = UI.Tap:new{ id = id, callback = function()
            if reader.link and not panel.moved then reader.link:addCurrentLocationToStack() end
            panel.moved = true
            reader:handleEvent(Event:new("GotoPage", p))
            panel:rebuild()
        end, box }
        return panel.cells[id]
    end
    local chapters
    if toc and toc.getNextChapter then
        local before, after = toc:getPreviousChapter(page), toc:getNextChapter(page)
        if before or after then
            chapters = HorizontalGroup:new{ chapter("chapter_before", before, true), HorizontalSpan:new{ width = width - 2 * half }, chapter("chapter_after", after) }
        end
    end
    local list = {}
    local function add(id, icon, text, action)
        list[#list + 1] = { id, icon, text, function()
            panel:close()
            action()
        end }
    end
    local function send(event) return function() reader:handleEvent(Event:new(event)) end end
    add("contents", "contents", "Contents", send("ShowToc"))
    add("find", "search", "Find", send("ShowFulltextSearchInput"))
    add("notes", "highlight", "Notes", function() require("folyux_highlights").open(reader) end)
    add("text", "text", "Text", function() require("folyux_menu").open(reader, false, "text") end)
    add("settings", "settings", "Settings", function() require("folyux_menu").open(reader) end)
    local row, cell_w = HorizontalGroup:new{}, math.floor(width / #list)
    for i, t in ipairs(list) do
        row[i] = UI.iconCell(t[1], t[2], t[3], cell_w, px(72), t[4])
        panel.cells[t[1]] = row[i]
    end
    return UI.column("left", UI.gap(8), box, panel.cells.progress, chapters, UI.gap(4), row)
end

local function lightTab(panel, width)
    local power, night = Device:getPowerDevice(), G_reader_settings:isTrue("night_mode")
    local rows = { UI.gap(10) }
    if Device:hasFrontlight() then
        rows[#rows + 1] = Parts.slider(panel, width, {
            id = "light", icon = "light", text = "Brightness", value = power:frontlightIntensity(), min = power.fl_min, max = power.fl_max,
            set = function(v)
                if v > power.fl_min and power:isFrontlightOff() then power:turnOnFrontlight() end
                power:setIntensity(v)
                if power.updateResumeFrontlightState then power:updateResumeFrontlightState() end
            end,
        })
    end
    if Device:hasNaturalLight() then
        rows[#rows + 1] = Parts.slider(panel, width, {
            id = "warmth", icon = "warmth", text = "Warmth", value = power:toNativeWarmth(power:frontlightWarmth()),
            min = power.fl_warmth_min, max = power.fl_warmth_max, set = function(v) power:setWarmth(power:fromNativeWarmth(v)) end,
        })
    end
    panel.cells.night = UI.row({ id = "night", text = "Night mode", on = night, callback = function()
        UIManager:broadcastEvent(Event:new("ToggleNightMode"))
        panel:rebuild()
    end }, width, UI.px(56))
    rows[#rows + 1] = panel.cells.night
    return UI.column("left", unpack(rows))
end

local function soundTab(panel, plugin, width)
    return UI.column("left", UI.gap(10), Parts.volume(panel, plugin, width), UI.gap(8), UI.rule(width), UI.gap(8),
        Parts.equalizer(panel, plugin, width, UI.px(200)), UI.gap(8))
end

local function headphonesTab(panel, plugin, width)
    return UI.column("left", UI.gap(6), Parts.headphones(panel, plugin, width, UI.px(58)), UI.gap(6))
end

-- The four ways to hold the Kindle, and one or two columns.
local function turnTab(panel, reader, width)
    local rotation, columns
    for _, tab in ipairs(require("ui/data/creoptions")) do
        for _, o in ipairs(tab.options) do
            if o.name == "rotation_mode" then rotation = o end
            if o.name == "visible_pages" then columns = o end
        end
    end
    local px, current, icons = UI.px, rotation.current_func(), rotation.item_icons_func()
    local row, cell_w = HorizontalGroup:new{}, math.floor(width / #icons)
    for i, icon in ipairs(icons) do
        local on = rotation.args[i] == current
        row[i] = UI.Tap:new{
            id = "turn" .. i,
            callback = function()
                panel:close()
                reader:handleEvent(Event:new(rotation.event, rotation.args[i]))
            end,
            UI.center(cell_w, px(76), UI.column("center", IconWidget:new{ icon = icon, width = px(44), height = px(44) }, UI.gap(4),
                UI.rule(px(44), px(2), on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE))),
        }
        panel.cells["turn" .. i] = row[i]
    end
    local conf, words = reader.document.configurable, nil
    if columns and reader.rolling and conf then
        words = UI.words({ { 1, "One column" }, { 2, "Two columns" } }, conf.visible_pages or 1, function(n)
            panel:close()
            reader:handleEvent(Event:new("ConfigChange", "visible_pages", n))
            reader:handleEvent(Event:new(columns.event, n))
        end, panel.cells, "columns")
    end
    return UI.column("left", UI.gap(10), row, words and UI.gap(4), words, UI.gap(8))
end

-- How thick the line under the sentence being read is: each choice shows its own line.
local function underlineTab(panel, plugin, width)
    local px, row = UI.px, HorizontalGroup:new{}
    local gap = px(10)
    local cell_w = math.floor((width - 2 * gap) / 3)
    for i, w in ipairs({ { "faint", "Faint" }, { "normal", "Normal" }, { "bold", "Bold" } }) do
        local on = plugin.mark_style == "underline" and plugin.mark_weight == w[1]
        local border = px(1.5)
        panel.cells["line_" .. w[1]] = UI.Tap:new{
            id = "line_" .. w[1],
            callback = function()
                plugin:setMarkWeight(w[1])
                panel:rebuild()
            end,
            FrameContainer:new{
                bordersize = border, radius = px(8), padding = 0, margin = 0,
                color = on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE, background = Blitbuffer.COLOR_WHITE,
                UI.center(cell_w - 2 * border, px(76), VerticalGroup:new{
                    align = "center", UI.text(w[2], "serif", 20),
                    UI.rule(math.floor(cell_w * 0.6), plugin:markThickness(w[1]), Blitbuffer.COLOR_BLACK),
                }),
            },
        }
        if i > 1 then row[#row + 1] = HorizontalSpan:new{ width = gap } end
        row[#row + 1] = panel.cells["line_" .. w[1]]
    end
    return UI.column("left", UI.gap(14), row, UI.gap(14))
end

local function leaveTab(panel, plugin, reader, width)
    local gap = UI.px(12)
    local button_w = math.floor((width - gap) / 2)
    panel.cells.home = UI.button("home", "Home", button_w, function()
        panel:close()
        Actions.home(reader)
    end)
    panel.cells.kindle = UI.button("kindle", "Exit to Kindle", button_w, function()
        panel:close()
        plugin:exitReader()
    end)
    return UI.column("left", UI.gap(18), HorizontalGroup:new{ panel.cells.home, HorizontalSpan:new{ width = gap }, panel.cells.kindle }, UI.gap(18))
end

local TABS = {
    { "book", "library", "Book" }, { "light", "light", "Light" }, { "sound", "sound", "Sound" },
    { "headphones", "headphones", "Headphones" }, { "turn", "rotate", "Rotate" },
    { "underline", "underline", "Underline" }, { "leave", "exit", "Exit" },
}
M.HEADPHONES, M.EXIT = 4, 7

function M.openQuick(plugin, reader)
    -- the tab used last, but it never opens on Exit
    plugin.quick_tab = plugin.quick_tab or tonumber(G_reader_settings:readSetting("immersive_tab"))
    if not TABS[plugin.quick_tab] or plugin.quick_tab == M.EXIT then plugin.quick_tab = 1 end
    return Panel:new{
        name = "coreader_quick",
        on_close = function() plugin.quick_sheet = nil end,
        make = function(panel, width)
            local tab = plugin.quick_tab
            local body
            if tab == 1 then body = bookTab(panel, plugin, reader, width)
            elseif tab == 2 then body = lightTab(panel, width)
            elseif tab == 3 then body = soundTab(panel, plugin, width)
            elseif tab == M.HEADPHONES then body = headphonesTab(panel, plugin, width)
            elseif tab == 5 then body = turnTab(panel, reader, width)
            elseif tab == 6 then body = underlineTab(panel, plugin, width)
            else body = leaveTab(panel, plugin, reader, width) end
            local row, cell_w = HorizontalGroup:new{}, math.floor(width / #TABS)
            for i, t in ipairs(TABS) do
                row[i] = UI.iconCell("tab_" .. t[1], t[2], t[3], cell_w, UI.px(70), function()
                    if plugin.quick_tab == i then return end
                    plugin.quick_tab = i
                    if i ~= M.EXIT then G_reader_settings:saveSetting("immersive_tab", i) end
                    panel:rebuild()
                    if i == M.HEADPHONES then plugin:btWatch() end
                end, i == tab)
                panel.cells["tab_" .. t[1]] = row[i]
            end
            return UI.column("left", UI.between(width, UI.space(1), panel:clock()), body, tab ~= M.HEADPHONES and UI.rule(width), UI.gap(2), row) -- its last line is there already
        end,
    }:open()
end

------------------------------------------------------------------ the player

local function speedText(v) return (string.format("%.2f", v):gsub("0$", "")) .. "×" end

-- A round of three: back, play, forward.
local function transport(panel, plugin, width, playing)
    local px = UI.px
    local cell_w = math.floor(width / 3)
    local function cell(id, icon, size, text, callback)
        panel.cells[id] = UI.Tap:new{ id = id, callback = callback, UI.center(cell_w, px(104), UI.column("center", id == "play" and UI.disc("i-" .. icon, 76) or UI.icon(icon, size), UI.gap(4), UI.text(text, "sans", 13))) }
        return panel.cells[id]
    end
    return HorizontalGroup:new{
        cell("rewind", "rewind", 34, "30 sec", function() plugin:panelSeek(-1) end),
        cell("play", playing and "pause" or "play", 62, playing and "Pause" or "Play", function() plugin:panelPlayPause() end),
        cell("forward", "forward", 34, "30 sec", function() plugin:panelSeek(1) end),
    }
end

-- How it stands with Audiobookshelf, with what can be done about it.
local function absRow(panel, plugin, width, clock)
    local s, line = plugin.syncer, plain.syncText(plugin, clock)
    local gap = UI.px(12)
    local function pair(a, b)
        local w = b and math.floor((width - gap) / 2) or width
        panel.cells.abs1 = UI.button("abs1", a[1], w, a[2])
        if not b then return panel.cells.abs1 end
        panel.cells.abs2 = UI.button("abs2", b[1], w, b[2])
        return HorizontalGroup:new{ panel.cells.abs1, HorizontalSpan:new{ width = gap }, panel.cells.abs2 }
    end
    local buttons
    if not s then
        if not plugin:wantsSignIn() then return nil end
        buttons = pair({ "Sign in to Audiobookshelf", function() plugin:showSignIn() end })
    elseif s.there then
        buttons = pair({ clock(s.there) .. "  phone", function() plugin:chooseAbs("there") end },
            { clock(s.state.here or 0) .. "  Kindle", function() plugin:chooseAbs("here") end })
    elseif s.before and s.status == "ok" and not s.off then
        buttons = pair({ "Back to " .. clock(s.before), function() plugin:undoAbs() end })
    elseif not s.off and (s.status == "denied" or s.status == "setup") then
        buttons = pair({ "Sign in again", function() plugin:showSignIn() end })
    end
    return UI.column("left", line and UI.text(line, "sans", 13, width, UI.GRAY), buttons and UI.gap(8), buttons, buttons and UI.gap(8))
end

function M.openPlayer(plugin, _, clock, speeds)
    local panel
    local function choose(what)
        panel.choosing = panel.choosing ~= what and what or nil
        panel:rebuild()
    end
    panel = Panel:new{
        name = "coreader_player",
        on_close = function() plugin.player_sheet = nil end,
        make = function(this, width)
            local px = UI.px
            panel = this
            this.shown_title = plain.shown(plugin, _, clock)
            local playing = plugin:status() == "playing" and not plugin.starting
            local reader = plugin.ui
            local props = reader.doc_props or {}
            local title = require("tindle_shelves").short(props.display_title and props.display_title ~= "" and props.display_title or plugin:docStem() or "")
            local chapter = plugin:chapter()
            if chapter == title then chapter = nil end
            local place, length = plugin:audioSeconds() or plugin.place and plugin.place.t, tonumber(plugin.sync_state and plugin.sync_state.duration)
            local progress
            if place and length and length > 0 then
                progress = UI.column("left", UI.gap(12), UI.Progress:new{ width = width, part = place / length }, UI.gap(4),
                    UI.between(width, UI.text(clock(place), "sans", 13), UI.text("−" .. clock(math.max(0, length - place)), "sans", 13, nil, UI.GRAY)))
            end
            -- speed, sleep timer, and playing from this page
            local cell_w = math.floor((width - 2) / 3)
            local function cell(id, value, label, callback, on)
                this.cells[id] = UI.tapArea(id, VerticalGroup:new{
                    UI.text(value, on and "bold" or "serif", 20, cell_w - px(8)), UI.text(label, "sans", 12, cell_w - px(8), UI.GRAY),
                }, cell_w, px(64), callback)
                return this.cells[id]
            end
            local strip = HorizontalGroup:new{
                align = "center",
                cell("speed", speedText(plugin.speed), "speed", function() choose("speed") end, this.choosing == "speed"), UI.rule(1, px(34)),
                cell("sleep", plugin.sleep_min > 0 and plugin.sleep_min .. " min" or "Off", "sleep timer", function() choose("sleep") end, this.choosing == "sleep"), UI.rule(1, px(34)),
                cell("page", "This page", "play from here", function() plugin:panelPlayPage() end),
            }
            local choices
            if this.choosing then
                local list, current, set = {}, plugin.speed, function(v) plugin:setSpeed(v) end
                if this.choosing == "speed" then
                    for i, v in ipairs(speeds) do list[i] = { v, speedText(v) } end
                else
                    current, set = plugin.sleep_min, function(v) plugin:setSleep(v) end
                    for i, v in ipairs{ 15, 30, 45, 60, 0 } do list[i] = { v, v == 0 and "Off" or v .. " min" } end
                end
                choices = UI.center(width, px(44), UI.words(list, current, function(v)
                    this.choosing = nil
                    set(v)
                    this:rebuild()
                end, this.cells, "choice"))
            end
            return UI.column("left",
                UI.gap(4), UI.between(width, UI.text(title, "bold", 22, width - px(76)), this:clock()), UI.gap(3),
                chapter and UI.text(chapter, "italic", 16, width), chapter and UI.gap(3),
                UI.text(plain.playerTitle(plugin, _, clock), "sans", 14, width), UI.gap(3),
                absRow(this, plugin, width, clock), progress, UI.gap(6),
                transport(this, plugin, width, playing), UI.gap(4),
                Parts.volume(this, plugin, width), UI.gap(6),
                UI.rule(width), strip, choices, UI.gap(6))
        end,
    }
    plugin.player_sheet = panel
    return panel:open()
end

return M
