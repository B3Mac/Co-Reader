-- The two sheets of the plugin: the player, opened by a tap in the middle of
-- the page, and the quick settings that take the place of KOReader's own
-- bottom menu: orientation, light, volume.

local Device = require("device")
local Event = require("ui/event")
local IconWidget = require("ui/widget/iconwidget")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local Screen = Device.screen

local ui = require("coreader_ui")

local M = {}

local VOL_STEP = 5   -- of 100

------------------------------------------------------------------ volume

-- The player's own volume, 0 (silent) to 100, by loudness: half as loud at 50.
-- The Kindle's volume is not touched; the script says why.
function M.volumeSlider(plugin, width, _)
    local now = tonumber((plugin:askPlayer("volume") or ""):match("%d+")) or 0
    return ui.Slider:new{
        label = _("Volume"), icon_less = "vol_small", icon_more = "vol_big",
        min = 0, max = 100 / VOL_STEP, value = math.floor(now / VOL_STEP + 0.5),
        width = width, live = true,
        format = function(v) return v == 0 and _("Silent") or v * VOL_STEP .. " %" end,
        on_change = function(v) plugin:setSound("volume", tostring(v * VOL_STEP)) end,
    }
end

------------------------------------------------------------------ quick settings

local function orientationTab(sheet, reader, width, _)
    local Options = require("ui/data/creoptions")
    local rotation, columns
    for _i, tab in ipairs(Options) do
        for _j, o in ipairs(tab.options) do
            if o.name == "rotation_mode" then rotation = o end
            if o.name == "visible_pages" then columns = o end
        end
    end
    local out, items = {}, {}
    local icons, current = rotation.item_icons_func(), rotation.current_func()
    for i, icon in ipairs(icons) do
        items[i] = {
            widget = IconWidget:new{ icon = icon, width = ui.px(44), height = ui.px(44) },
            selected = rotation.args[i] == current,
            callback = function()
                sheet:close()
                reader:handleEvent(Event:new(rotation.event, rotation.args[i]))
            end,
        }
    end
    out[#out + 1] = ui.text(_("Orientation"), 18, true)
    out[#out + 1] = ui.span(10)
    out[#out + 1] = ui.row(items, width, ui.px(72))
    local conf = reader.document and reader.document.configurable
    if columns and reader.rolling and conf then
        local function choice(n, label)
            return {
                text = label, selected = (conf.visible_pages or 1) == n,
                callback = function()
                    sheet:close()
                    reader:handleEvent(Event:new("ConfigChange", "visible_pages", n))
                    reader:handleEvent(Event:new(columns.event, n))
                end,
            }
        end
        out[#out + 1] = ui.span(14)
        out[#out + 1] = ui.row({ choice(1, _("One column")), choice(2, _("Two columns")) }, width, ui.px(48))
    end
    return out
end

local function lightTab(width, _)
    local powerd = Device:getPowerDevice()
    local out = {}
    if Device:hasFrontlight() then
        out[#out + 1] = ui.Slider:new{
            label = _("Brightness"), icon_less = "sun_small", icon_more = "sun_big",
            min = powerd.fl_min, max = powerd.fl_max, value = powerd:frontlightIntensity(),
            width = width, live = true,
            on_change = function(v)
                powerd:setIntensity(v)
                if powerd.updateResumeFrontlightState then powerd:updateResumeFrontlightState() end
            end,
        }
    end
    if Device:hasNaturalLight() then
        if #out > 0 then out[#out + 1] = ui.span(14) end
        out[#out + 1] = ui.Slider:new{
            label = _("Warmth"), icon_less = "sun_small", icon_more = "sun_big",
            min = powerd.fl_warmth_min, max = powerd.fl_warmth_max,
            value = powerd:toNativeWarmth(powerd:frontlightWarmth()),
            width = width, live = true,
            on_change = function(v) powerd:setWarmth(powerd:fromNativeWarmth(v)) end,
        }
    end
    return out
end

-- the six bands are pcmgain's
local EQ_NAMES = { "100", "250", "630", "1.6k", "4k", "10k" }
local EQ_SETS = {
    { "Flat", { 0, 0, 0, 0, 0, 0 } },
    { "Warmer", { 4, 3, 0, -1, -4, -3 } },
}

local function audioTab(sheet, plugin, width, _)
    local values = {}
    for n in (plugin:askPlayer("eq") or ""):gmatch("%-?%d+") do values[#values + 1] = tonumber(n) end
    if #values ~= #EQ_NAMES then values = { 0, 0, 0, 0, 0, 0 } end
    local function set(v) plugin:setSound("eq", table.concat(v, " ")) end
    local buttons = {}
    for i, preset in ipairs(EQ_SETS) do
        buttons[i] = { text = preset[1], callback = function() set(preset[2]); sheet:rebuild() end }
    end
    return {
        M.volumeSlider(plugin, width, _),
        ui.span(14),
        ui.line(width, 1),
        ui.span(10),
        ui.Faders:new{ names = EQ_NAMES, values = values, width = width, height = ui.px(210), on_change = set },
        ui.span(8),
        ui.row(buttons, width, ui.px(44), { border = 1 }),
    }
end

local function exitTab(sheet, plugin, width, _)
    return {
        ui.row({ {
            icon = "exit", text = _("Exit to Kindle"), bold = true, text_size = 18,
            callback = function()
                sheet:close()
                plugin:exitReader()
            end,
        } }, width, ui.px(96), { border = 1 }),
    }
end

function M.openQuick(plugin, reader, _)
    local sheet
    sheet = ui.Sheet:new{
        name = "coreader_quick",
        on_close = function() plugin.quick_sheet = nil end,
        build = function(this, width)
            -- it never opens on Exit
            if this.fresh ~= false and plugin.quick_tab == 4 then plugin.quick_tab = nil end
            this.fresh = false
            local tab = plugin.quick_tab or 2
            local out
            if tab == 1 then out = orientationTab(this, reader, width, _)
            elseif tab == 2 then out = lightTab(width, _)
            elseif tab == 3 then out = audioTab(this, plugin, width, _)
            else out = exitTab(this, plugin, width, _) end
            out[#out + 1] = ui.span(14)
            out[#out + 1] = ui.line(width, 1)
            out[#out + 1] = ui.span(6)
            local tabs = {
                { widget = IconWidget:new{ icon = "appbar.rotation", width = ui.px(32), height = ui.px(32) } },
                { icon = "sun_big" }, { icon = "vol_big" }, { icon = "exit" },
            }
            for i, t in ipairs(tabs) do
                t.selected = i == tab
                t.callback = function()
                    if plugin.quick_tab == i then return end
                    plugin.quick_tab = i
                    this:rebuild()
                end
            end
            plugin.quick_tab = tab
            out[#out + 1] = ui.row(tabs, width, ui.px(52))
            return out
        end,
    }
    return sheet:open()
end

------------------------------------------------------------------ player

local function minutes(s) return math.max(1, math.ceil(s / 60)) end

-- a line saying what is going on
function M.playerTitle(plugin, _, clock)
    local st, t = plugin:status(), plugin:audioSeconds()
    if plugin.starting then return _("Starting…") end
    if st == "playing" then
        local left = plugin:sleepLeft()
        if left then return T(_("%1 · pauses in %2 min"), clock(t or 0), minutes(left)) end
        return clock(t or 0)
    elseif st == "paused" then
        if plugin:pausedByTimer() then return T(_("%1 · paused by the sleep timer"), clock(t or 0)) end
        return T(_("%1 · paused"), clock(t or 0))
    end
    return _("Plays from this page")
end

function M.openPlayer(plugin, _, clock, speeds)
    local sheet
    local function choose(field)
        sheet.choosing = sheet.choosing ~= field and field or nil
        sheet:rebuild()
    end
    sheet = ui.Sheet:new{
        name = "coreader_player",
        on_close = function() plugin.player_sheet = nil end,
        build = function(this, width)
            local playing = plugin:status() == "playing" and not plugin.starting
            this.shown_title = M.playerTitle(plugin, _, clock)
            local out = {
                ui.text(plugin:docStem() or "", 18, true, width),
                ui.span(2),
                ui.text(this.shown_title, 16, false, width),
                ui.span(12),
                ui.row({
                    { icon = "back", text = _("30 sec"), callback = function() plugin:panelSeek(-1) end },
                    { icon = playing and "pause" or "play", icon_size = 56,
                        text = playing and _("Pause") or _("Play"), bold = true,
                        callback = function() plugin:panelPlayPause() end },
                    { icon = "forward", text = _("30 sec"), callback = function() plugin:panelSeek(1) end },
                }, width, ui.px(104), { border = 1 }),
                ui.span(16),
                M.volumeSlider(plugin, width, _),
                ui.span(8),
                ui.row({
                    { text = T(_("Speed %1×"), (string.format("%.2f", plugin.speed):gsub("0$", ""))),
                        selected = this.choosing == "speed", callback = function() choose("speed") end },
                    { text = plugin.sleep_min > 0 and T(_("Sleep %1 min"), plugin.sleep_min) or _("Sleep off"),
                        selected = this.choosing == "sleep", callback = function() choose("sleep") end },
                    { text = _("Play this page"), callback = function() plugin:panelPlayPage() end },
                }, width, ui.px(52), { border = 1 }),
            }
            local items = {}
            if this.choosing == "speed" then
                for _i, v in ipairs(speeds) do
                    items[#items + 1] = {
                        text = (string.format("%.2f", v):gsub("0$", "")), selected = math.abs(plugin.speed - v) < 0.001,
                        callback = function() this.choosing = nil; plugin:setSpeed(v); this:rebuild() end,
                    }
                end
            elseif this.choosing == "sleep" then
                for _i, v in ipairs({ 15, 30, 45, 60, 0 }) do
                    items[#items + 1] = {
                        text = v == 0 and _("Off") or tostring(v), selected = plugin.sleep_min == v,
                        callback = function() this.choosing = nil; plugin:setSleep(v); this:rebuild() end,
                    }
                end
            end
            if #items > 0 then
                out[#out + 1] = ui.span(8)
                out[#out + 1] = ui.row(items, width, ui.px(48))
            end
            return out
        end,
    }
    plugin.player_sheet = sheet
    return sheet:open()
end

M.screen = Screen
return M
