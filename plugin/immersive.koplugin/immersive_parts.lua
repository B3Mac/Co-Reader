--[[--
Volume, equalizer and headphones, for the panel in a book and for the Sound page of the home screen.

sound: what has askPlayer, setSound and the Bluetooth functions of coreader_sound.lua: the open book's
player, or an object of its own. window: is drawn with them and has cells.
]]
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local LeftContainer = require("ui/widget/container/leftcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local UI = require("folyux_ui")

local Parts = {}

local VOLUME_STEP = 5 -- of 100

-- A name, a slider and its value. o: id, icon, text, value, min, max, set(value), shown(value)
function Parts.slider(window, width, o)
    local px = UI.px
    local label_w, value_w = px(118), px(54)
    local function number(v) return UI.text(o.shown and o.shown(v) or tostring(v), "sans", 15, value_w) end
    local box = UI.center(value_w, px(44), number(o.value))
    local slider = UI.Slider:new{
        width = width - label_w - value_w - px(12), value = o.value, min = o.min, max = o.max, parent = window,
        callback = function(v)
            o.set(v)
            box[1]:free()
            box[1] = number(v)
            UIManager:setDirty(window, function() return "ui", box.dimen end)
        end,
    }
    window.cells[o.id] = slider
    return HorizontalGroup:new{
        align = "center",
        LeftContainer:new{ dimen = Geom:new{ w = label_w, h = px(44) }, HorizontalGroup:new{ UI.icon(o.icon, 22), UI.space(10), UI.text(o.text, "sans", 15) } },
        slider, UI.space(12), box,
    }
end

-- The player's own volume, 0 (silent) to 100. The Kindle's volume is not touched; coreader_player.sh says why.
function Parts.volume(window, sound, width)
    local now = tonumber((sound:askPlayer("volume") or ""):match("%d+")) or 0
    return Parts.slider(window, width, {
        id = "volume", icon = "sound", text = "Volume", value = math.floor(now / VOLUME_STEP + 0.5), min = 0, max = 100 / VOLUME_STEP,
        shown = function(v) return v == 0 and "Silent" or tostring(v * VOLUME_STEP) end,
        set = function(v) sound:setSound("volume", tostring(v * VOLUME_STEP)) end,
    })
end

-- The six bands are pcmgain's.
local BANDS = { "100", "250", "630", "1.6k", "4k", "10k" }
local PRESETS = { { "flat", "Flat", { 0, 0, 0, 0, 0, 0 } }, { "warmer", "Warmer", { 4, 3, 0, -1, -4, -3 } } }

function Parts.equalizer(window, sound, width, height)
    local values = {}
    for n in (sound:askPlayer("eq") or ""):gmatch("%-?%d+") do values[#values + 1] = tonumber(n) end
    if #values ~= #BANDS then values = { 0, 0, 0, 0, 0, 0 } end
    local function set(v) sound:setSound("eq", table.concat(v, " ")) end
    local words, current = {}, nil
    for i, preset in ipairs(PRESETS) do
        words[i] = { preset[1], preset[2] }
        if table.concat(values, " ") == table.concat(preset[3], " ") then current = preset[1] end
    end
    local head = UI.between(width, UI.text("Equalizer", "bold", 17), UI.words(words, current, function(id)
        for _, preset in ipairs(PRESETS) do if preset[1] == id then set(preset[3]) end end
        window:refresh()
    end, window.cells, "eq_"))
    window.cells.equalizer = require("coreader_ui").Faders:new{ names = BANDS, values = values, width = width, height = height, on_change = set }
    return UI.column("left", head, UI.gap(4), window.cells.equalizer)
end

-- Bluetooth: the Kindle's own screen for it can't be opened from here. row_h: the height of a line.
function Parts.headphones(window, sound, width, row_h)
    local bt, rows = sound:btRead(), VerticalGroup:new{ align = "left" }
    local busy = sound.bt_busy
    local function add(row)
        local cell = UI.row(row, width, row_h)
        window.cells[row.id] = cell
        table.insert(rows, cell)
    end
    add{ id = "bt", text = "Bluetooth", note = busy and not busy.addr and busy.text or sound.bt_note, on = bt.on, callback = function() sound:btSwitch(not bt.on) end }
    if not bt.on then return rows end
    for i, d in ipairs(bt.paired) do
        add{ id = "paired" .. i, text = d.name, note = d.connected and "Tap to disconnect" or "Tap to connect",
            value = busy and busy.addr == d.addr and busy.text or d.connected and "Connected" or "", callback = function() sound:btTap(d) end }
    end
    for i, d in ipairs(bt.found) do
        add{ id = "found" .. i, text = d.name, note = "New. Tap to pair", value = busy and busy.addr == d.addr and busy.text or "", callback = function() sound:btTap(d) end }
    end
    add{ id = "scan", text = "Look for new headphones", note = sound:btScanning() and "Looking… put the headphones in pairing mode" or nil,
        value = "", callback = function() sound:btScan() end }
    return rows
end

return Parts
