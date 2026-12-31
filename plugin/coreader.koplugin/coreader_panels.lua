-- The two sheets of the plugin: the player, opened by a tap in the middle of
-- the page, and the quick settings that take the place of KOReader's own
-- bottom menu: orientation, light, volume, headphones, exit.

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

-- Bluetooth: the Kindle's own screen for it cannot be opened from here
local function headphonesTab(plugin, width, _)
    local bt = plugin:btRead()
    local function device(d, below, callback)
        return ui.row({ {
            widget = ui.text(d.name, 17, true, width - ui.px(24)), text = below, text_size = 14, callback = callback,
        } }, width, ui.px(58), { border = 1 })
    end
    local out = { ui.text(plugin.bt_note or "Bluetooth headphones", 18, true, width), ui.span(10) }
    out[#out + 1] = ui.row({
        { text = "On", selected = bt.on, callback = function() plugin:btSwitch(true) end },
        { text = "Off", selected = not bt.on, callback = function() plugin:btSwitch(false) end },
    }, width, ui.px(48))
    if plugin.bt_busy and not plugin.bt_busy.addr then
        out[#out + 1] = ui.span(10)
        out[#out + 1] = ui.text(plugin.bt_busy.text, 15, false, width)
    end
    if not bt.on then return out end
    for _i, d in ipairs(bt.paired) do
        local busy = plugin.bt_busy and plugin.bt_busy.addr == d.addr and plugin.bt_busy.text
        out[#out + 1] = ui.span(10)
        out[#out + 1] = device(d, busy or d.connected and "Connected. Tap to disconnect" or "Tap to connect",
            function() plugin:btTap(d) end)
    end
    for _i, d in ipairs(bt.found) do
        local busy = plugin.bt_busy and plugin.bt_busy.addr == d.addr and plugin.bt_busy.text
        out[#out + 1] = ui.span(10)
        out[#out + 1] = device(d, busy or "New. Tap to pair", function() plugin:btTap(d) end)
    end
    out[#out + 1] = ui.span(10)
    out[#out + 1] = ui.row({ {
        text = plugin:btScanning() and "Looking… put the headphones in pairing mode" or "Look for new headphones",
        callback = function() plugin:btScan() end,
    } }, width, ui.px(44), { border = 1 })
    return out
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

M.HEADPHONES, M.EXIT = 4, 5

function M.openQuick(plugin, reader, _)
    local sheet
    sheet = ui.Sheet:new{
        name = "coreader_quick",
        on_close = function() plugin.quick_sheet = nil end,
        build = function(this, width)
            -- it never opens on Exit
            if this.fresh ~= false and plugin.quick_tab == M.EXIT then plugin.quick_tab = nil end
            this.fresh = false
            local tab = plugin.quick_tab or 2
            local out
            if tab == 1 then out = orientationTab(this, reader, width, _)
            elseif tab == 2 then out = lightTab(width, _)
            elseif tab == 3 then out = audioTab(this, plugin, width, _)
            elseif tab == M.HEADPHONES then out = headphonesTab(plugin, width, _)
            else out = exitTab(this, plugin, width, _) end
            out[#out + 1] = ui.span(14)
            out[#out + 1] = ui.line(width, 1)
            out[#out + 1] = ui.span(6)
            local tabs = {
                { widget = IconWidget:new{ icon = "appbar.rotation", width = ui.px(32), height = ui.px(32) } },
                { icon = "sun_big" }, { icon = "vol_big" }, { icon = "headphones" }, { icon = "exit" },
            }
            for i, t in ipairs(tabs) do
                t.selected = i == tab
                t.callback = function()
                    if plugin.quick_tab == i then return end
                    plugin.quick_tab = i
                    this:rebuild()
                    if i == M.HEADPHONES then plugin:btWatch() end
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
    if plugin.waiting then return "Checking Audiobookshelf…" end
    if st == "playing" then
        local left = plugin:sleepLeft()
        if left then return T(_("%1 · pauses in %2 min"), clock(t or 0), minutes(left)) end
        return clock(t or 0)
    elseif st == "paused" then
        if plugin:pausedByTimer() then return T(_("%1 · paused by the sleep timer"), clock(t or 0)) end
        return T(_("%1 · paused"), clock(t or 0))
    end
    if plugin.place and plugin.place.from ~= "page" then
        return T("Goes on at %1", clock(plugin:startPlace()))
    end
    return _("Plays from this page")
end

-- how the place and Audiobookshelf get along; nil when it is not set up
function M.syncText(plugin, clock)
    local s = plugin.syncer
    if not s then return nil end
    if s.off then return "Audiobookshelf is switched off" end
    if s.there then return "Audiobookshelf is somewhere else. Go on at:" end
    if s.before and s.status == "ok" then return "Moved here from Audiobookshelf" end
    local texts = {
        new = "Checking Audiobookshelf…",
        -- a look now and then is nobody's business
        checking = s.checked_at and "In step with Audiobookshelf" or "Checking Audiobookshelf…",
        ok = "In step with Audiobookshelf",
        offline = "Audiobookshelf can't be reached; your place is sent later",
        denied = "Audiobookshelf did not accept the key",
        tls = "The connection to Audiobookshelf is not secure",
        setup = "The Audiobookshelf address or key is not right",
        unlinked = "Which Audiobookshelf book is this? See the menu",
    }
    return texts[s.status] or "Audiobookshelf answered with an error" .. (s.error and " (" .. s.error .. ")" or "")
end

-- everything the player shows that can change by itself
function M.shown(plugin, _, clock)
    return M.playerTitle(plugin, _, clock) .. "|" .. (M.syncText(plugin, clock) or "")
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
            this.shown_title = M.shown(plugin, _, clock)
            local out = {
                ui.text(plugin:docStem() or "", 18, true, width),
                ui.span(2),
                ui.text(M.playerTitle(plugin, _, clock), 16, false, width),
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
            -- under the title: how it stands with Audiobookshelf
            local s, extra = plugin.syncer, { ui.span(12) }
            local line = M.syncText(plugin, clock)
            if line then
                extra = { ui.span(2), ui.text(line, 15, false, width), ui.span(10) }
                local boxes
                if s.there then
                    boxes = {
                        { text = clock(s.there) .. " (Audiobookshelf)", callback = function() plugin:chooseAbs("there") end },
                        { text = clock(s.state.here or 0) .. " (Kindle)", callback = function() plugin:chooseAbs("here") end },
                    }
                elseif s.before and s.status == "ok" and not s.off then
                    boxes = { { text = "Back to " .. clock(s.before), callback = function() plugin:undoAbs() end } }
                end
                if not s.off and (s.status == "denied" or s.status == "setup") then
                    boxes = { { text = "Sign in again", callback = function() plugin:showSignIn() end } }
                end
                if boxes then
                    extra[#extra + 1] = ui.row(boxes, width, ui.px(52), { border = 1 })
                    extra[#extra + 1] = ui.span(10)
                end
            end
            if not s and plugin:wantsSignIn() then
                extra = {
                    ui.span(10),
                    ui.row({ { text = "Sign in to Audiobookshelf", callback = function() plugin:showSignIn() end } },
                        width, ui.px(52), { border = 1 }),
                    ui.span(10),
                }
            end
            for i, w in ipairs(extra) do table.insert(out, 3 + i, w) end
            local chapter = plugin:chapter()
            if chapter then
                table.insert(out, 3, ui.text(chapter, 16, false, width))
                table.insert(out, 4, ui.span(2))
            end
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
