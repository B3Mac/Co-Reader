--[[--
Immersive Reader's home screen, library, settings and menus, on top of KOReader and next to the player
(coreader.koplugin). Based on Folyux by LuffyxChan, AGPL-3.0: the files named folyux_* are from there.
]]
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Home = require("folyux_home")
local Prefs = require("folyux_prefs")
local TextScope = require("folyux_textscope")

local started = false

local Immersive = WidgetContainer:extend{ name = "immersive" }

function Immersive:init()
    local ui = self.ui
    -- a download goes on with no book open, and it too keeps the Kindle awake
    local found, autosleep = pcall(require, "coreader_autosleep")
    if found then autosleep.guard(ui) end
    ui.menu:registerToMainMenu(self)
    self:replaceTaps()
    if ui.document then
        TextScope.load(ui, ui.doc_settings)
        -- KOReader's signs in the corner for "laying the book out again": it does that without them
        if ui.view and ui.view.flipping then ui.view.flipping.rolling_rendering_state_icons = {} end
    else
        -- The house icon of the file browser. Holding it still offers KOReader's folder menu.
        local go_home = ui.onHome
        ui.onHome = function(...)
            if not Prefs.get("home") then return go_home(...) end
            Home.show(ui)
            return true
        end
        if not started and Prefs.get("home") then
            UIManager:nextTick(function() if not self.closed then Home.show(ui) end end)
        end
    end
    if not started then UIManager:scheduleIn(5, function() require("immersive_server").goOn() end) end
    started = true
end

-- The top of the screen, tapped or swiped down, opens the light and the way to everything else.
function Immersive:replaceTaps()
    local ui = self.ui
    for _, name in ipairs{ "onTapShowMenu", "onSwipeShowMenu" } do
        local original = ui.menu[name]
        if original then
            ui.menu[name] = function(menu, ges)
                if not Prefs.get("short_menu") then return original(menu, ges) end
                if name == "onSwipeShowMenu" and ges and ges.direction ~= "south" then return original(menu, ges) end
                require("folyux_controls").open(ui)
                return true
            end
        end
    end
end

function Immersive:addToMainMenu(menu_items)
    menu_items.folyux = {
        text = "Immersive Reader settings",
        sorting_hint = "main",
        callback = function() require("folyux_menu").open(self.ui) end,
    }
end

-- Under the page: its number at the left, and nothing else. KOReader's own line has a bar, can show
-- the clock, and changes with a tap. Done once, so that what is changed in the settings later stays.
local function plainFooter(footer)
    if Prefs.get("plain_footer") then return end
    local ok, preset = pcall(function() return footer:buildPreset() end)
    if not ok then return end
    local s = preset.footer
    s.align, s.page_progress = "left", true
    s.disable_progress_bar, s.lock_tap = true, true
    s.all_at_once, s.time, s.auto_refresh_time, s.bottom_horizontal_separator = false, false, false, false
    s.container_bottom_padding = 6 -- off the edge of the screen
    footer.bottom_padding = require("device").screen:scaleBySize(6)
    preset.reader_footer_mode = footer.mode_list.page_progress
    footer:loadPreset(preset)
    Prefs.set("plain_footer", true)
end

function Immersive:onReaderReady()
    plainFooter(self.ui.view.footer)
    require("folyux_highlights").attach(self.ui)
    -- A book leaves "Read next" when it is opened.
    local queued = G_reader_settings:readSetting("folyux_next")
    if queued and queued[1] then require("folyux_next").remove(self.ui.document.file) end
    TextScope.start(self.ui)
end

-- KOReader mostly tells only its own window that the screen turns, so this passes it on to our pages.
function Immersive:onSetRotationMode()
    for _, window in ipairs(UIManager._window_stack) do
        if window.widget.follows_screen then window.widget:onSetRotationMode() end
    end
end

-- The file manager under the home screen closes: on exit, for one. Left open, the home screen would
-- keep the app running with nothing behind it.
function Immersive:onCloseWidget()
    self.closed = true
    require("folyux_worker").stop()
    if not self.ui.document and Home.instance and Home.instance.ui == self.ui then Home.instance:close() end
end

-- A new day: the sleeping screen moves on with it.
function Immersive:onResume()
    if self.ui.document or self.closed then return end
    UIManager:scheduleIn(8, function() if not self.closed then require("tindle_sleep").prepare() end end)
end

function Immersive:onSaveSettings()
    if self.ui.document then TextScope.save(self.ui) end
end

-- The chapter's name and how far the book is read, for the home screen and the library.
function Immersive:noteBook()
    local ui, chapter = self.ui, nil
    if ui.toc then chapter = ui.toc:getTocTitleByPage(ui:getCurrentPage()) end
    local summary = ui.doc_settings:readSetting("summary")
    local percent = ui.doc_settings:readSetting("percent_finished")
        or ui:getCurrentPage() / math.max(1, ui.document:getPageCount())
    G_reader_settings:saveSetting("folyux_last_book", { file = ui.document.file, chapter = chapter ~= "" and chapter or nil })
    require("folyux_index").note(ui.document.file, percent, summary and summary.status)
end

function Immersive:onCloseDocument()
    -- KOReader saves the settings after this, when the book is gone already.
    local Menu = package.loaded["folyux_menu"]
    if Menu and Menu.current then Menu.current:commit(true) end -- changes made on a page that is still open
    TextScope.save(self.ui)
    self:noteBook()
end

return Immersive
