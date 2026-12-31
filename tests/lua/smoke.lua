-- Smoke test of main.lua against stand-ins for the KOReader modules it uses
-- and a made-up document of 60 words, 10 per page, 6 per sentence.
-- Run from the repository root: luajit tests/lua/smoke.lua
-- Writes player state to /tmp/coreader (the plugin's fixed path) and removes it.

package.path = "plugin/coreader.koplugin/?.lua;" .. package.path

local failures, count = 0, 0
local function check(name, cond, detail)
    count = count + 1
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL " .. name .. (detail and (": " .. tostring(detail)) or "") .. "\n")
    end
end

local TMP = os.tmpname()
os.remove(TMP)
os.execute("mkdir -p '" .. TMP .. "/coreader' /tmp/coreader")

local function write(path, data)
    local f = assert(io.open(path, "wb"))
    f:write(data)
    f:close()
end

------------------------------------------------------------------ stand-ins
local settings = { coreader_speed = 1.0 }
_G.G_reader_settings = {
    readSetting = function(_, k) return settings[k] end,
    saveSetting = function(_, k, v) settings[k] = v end,
    nilOrTrue = function(_, k) return settings[k] == nil or settings[k] == true end,
}

local shown, events, scheduled, refreshes = {}, {}, 0, {}
local function class()
    local c = {}
    c.__index = c
    function c:extend(o) o = o or {}; o.__index = o; return setmetatable(o, self) end
    function c:new(o) o = o or {}; setmetatable(o, self); if o.init then o:init() end; return o end
    return c
end

local stubs = {
    ["datastorage"] = { getSettingsDir = function() return TMP end },
    ["device"] = { isKindle = function() return true end },
    ["ui/event"] = { new = function(_, name, arg) return { name = name, arg = arg } end },
    ["ui/geometry"] = {
        boundingBox = function(boxes)
            local top, bottom = math.huge, 0
            for _, b in ipairs(boxes) do
                top = math.min(top, b.y or 0)
                bottom = math.max(bottom, (b.y or 0) + (b.h or 0))
            end
            local box = { boxes = boxes, y = top, h = bottom - top, combine = function(self) return self end }
            function box:copy() local c = {}; for k, v in pairs(self) do c[k] = v end; return c end
            return box
        end,
    },
    ["ui/size"] = { line = { thick = 5 } },
    ["ui/widget/infomessage"] = { new = function(_, o) return o end },
    ["ui/widget/inputdialog"] = { new = function(_, o) return o end },
    ["ui/uimanager"] = {
        show = function(_, w) shown[#shown + 1] = w.text end,
        scheduleIn = function(_, _s, f) scheduled = scheduled + 1; _G.last_scheduled = f end,
        nextTick = function(_, f) f() end,
        unschedule = function() end,
        setDirty = function(_, _w, mode, region) refreshes[#refreshes + 1] = mode; _G.last_region = region end,
        broadcastEvent = function(_, e) events[#events + 1] = e.name end,
        close = function() end,
    },
    ["ui/widget/container/widgetcontainer"] = class(),
    ["gettext"] = setmetatable({ current_lang = "C" }, { __call = function(_, s) return s end }),
    ["logger"] = { dbg = function() end, info = function() end, warn = function(...) io.stderr:write("warn ", table.concat({ ... }, " "), "\n") end },
    ["ui/time"] = { now = function() return os.time() end, to_s = function(t) return t end },
    ["libs/libkoreader-lfs"] = {
        mkdir = function() end,
        attributes = function(p)
            local rc = os.execute("test -f '" .. p .. "'")
            return (rc == 0 or rc == true) and "file" or nil
        end,
    },
    ["ffi/util"] = {
        template = function(s, ...)
            local a = { ... }
            return (s:gsub("%%(%d)", function(i) return tostring(a[tonumber(i)]) end))
        end,
    },
    ["dispatcher"] = { registerAction = function() end },
    ["ffi/blitbuffer"] = { COLOR_BLACK = "black" },
    -- the panels draw with KOReader's own widgets: here only that they open
    ["coreader_ui"] = {},
    ["luasettings"] = { open = function(_, path)
        return {
            readSetting = function() return (_G.kept_places or {})[path] end,
            saveSetting = function(_, _k, v) _G.kept_places = _G.kept_places or {}; _G.kept_places[path] = v end,
            flush = function() end,
        }
    end },
    ["coreader_panels"] = {
        openPlayer = function(p)
            _G.opened = (_G.opened or 0) + 1
            p.player_sheet = { rebuild = function() end, close = function() p.player_sheet = nil end }
            return p.player_sheet
        end,
        HEADPHONES = 4, EXIT = 5,
        openQuick = function(p)
            _G.quick_opened = (_G.quick_opened or 0) + 1
            return { rebuild = function() _G.quick_drawn = (_G.quick_drawn or 0) + 1 end, close = function() p.quick_sheet = nil end }
        end,
        playerTitle = function() return "" end,
        shown = function() return "" end,
        syncText = function() return "" end,
    },
}
for name, mod in pairs(stubs) do package.loaded[name] = mod end

------------------------------------------------------------------ made-up book
local WORDS = {}
for i = 1, 60 do
    WORDS[i] = (i % 6 == 0) and ("word" .. i .. ".") or ("Word" .. i)
end
local function idx(xp) return tonumber(xp:match("%d+")) end
local function pageOf(i) return math.floor((i - 1) / 10) + 1 end

local current = 1
local doc = {
    file = "/mnt/us/documents/Made Up.epub",
    getPageCount = function() return 6 end,
    getPageXPointer = function(_, p) return "w" .. ((p - 1) * 10 + 1) end,
    getTextFromXPointers = function(_, a, b)
        local last = b:sub(1, 1) == "e" and idx(b) or idx(b) - 1
        return table.concat(WORDS, " ", idx(a), last)
    end,
    getTextFromXPointer = function(_, a) return table.concat(WORDS, " ", idx(a), #WORDS) end,
    getNextVisibleWordStart = function(_, xp) local i = idx(xp) + 1; return i <= #WORDS and ("w" .. i) or nil end,
    getNextVisibleWordEnd = function(_, xp) return "e" .. idx(xp) end,
    isXPointerInCurrentPage = function(_, xp) return pageOf(idx(xp)) == current end,
    getScreenBoxesFromPositions = function(_, a, b) return { { from = idx(a), to = idx(b), x = 10, y = 100, w = 300, h = 40 } } end,
    compareXPointers = function(_, a, b)
        local d = idx(b) - idx(a)
        return d > 0 and 1 or (d < 0 and -1 or 0)
    end,
}

local drawn = {}
local screen = { paintRect = function(_, x, y, w, h, color) drawn[#drawn + 1] = { x = x, y = y, w = w, h = h, color = color } end }
local view = {
    highlight = { temp = {} },
    view_modules = {},
    registerViewModule = function(self, name, m) m.view = self; m.ui = self.ui; self.view_modules[name] = m end,
    pageToScreenTransform = function(_, _page, box) return box end,
}
local ui = {
    document = doc,
    rolling = {},
    registerTouchZones = function(_, z) _G.zones = z end,
    menu = { registerToMainMenu = function(_, p) _G.registered = p end },
    crelistener = {
        addAdditionalHeaderContent = function() end,
        removeAdditionalHeaderContent = function() end,
    },
    getCurrentPage = function() return current end,
    handleEvent = function(_, e) if e.name == "GotoPage" then current = e.arg end end,
    highlight = {
        buttons = {},
        addToHighlightDialog = function(self, idx, fn) self.buttons[idx] = fn end,
    },
}

view.ui = ui

-- word i is heard at i seconds
local txt, bin = {}, {}
for i = 1, #WORDS do
    txt[i] = WORDS[i]
    local ms = i * 1000
    bin[i] = string.char(ms % 256, math.floor(ms / 256) % 256, math.floor(ms / 65536) % 256, 0)
end
write(TMP .. "/coreader/Made Up.words.txt", table.concat(txt, "\n") .. "\n")
write(TMP .. "/coreader/Made Up.words.bin", table.concat(bin))

------------------------------------------------------------------ run
local CoReader = dofile("plugin/coreader.koplugin/main.lua")
local calls = {}
CoReader.runPlayer = function(_, ...) calls[#calls + 1] = table.concat({ ... }, " ") end
local radios_answer = "wifi=1 cm=CONNECTED bt=2\n"
local headphones_answer = "connected\n"
CoReader.askPlayer = function(_, cmd)
    if cmd == "radios" then return radios_answer end
    if cmd == "headphones" then return headphones_answer end
    if cmd == "btlist" then return _G.bt_answer or "state 0\n" end
    return ""
end

local plugin = CoReader:new{ ui = ui, view = view, dialog = {}, path = "/plugin" }
check("active on a Kindle with a reflowable book", plugin.active)
check("menu registered", _G.registered == plugin)
local menu = {}
plugin:addToMainMenu(menu)
local items = menu.coreader.sub_item_table
local labels = {}
for i, item in ipairs(items) do labels[i] = item.text or item.text_func() end
check("menu items", table.concat(labels, "|") == table.concat({
    "Player", "Audiobookshelf", "Play / pause", "Stop", "Back 30 seconds", "Forward 30 seconds", "Speed (voice pitch kept)",
    "Follow the text", "Mark the sentence being read", "Wi-Fi (Bluetooth stays on)",
    "Show Wi-Fi and Bluetooth in the top status bar", "Audiobook path",
}, "|"), table.concat(labels, "|"))
local function item(label)
    for i, it in ipairs(items) do if labels[i] == label then return it end end
end
check("header shows the radios", plugin.radio_header() == "Wi-Fi: connected · BT: connected  ",
    plugin.radio_header())
-- Bluetooth on with the headphones dropped reads differently from connected
radios_answer = "wifi=1 cm=CONNECTED bt=1\n"
plugin:refreshRadios()
check("header shows dropped headphones", plugin.radio_header() == "Wi-Fi: connected · BT: on  ",
    plugin.radio_header())
radios_answer = "wifi=1 cm=CONNECTED bt=2\n"
plugin:refreshRadios()
local wifi = item("Wi-Fi (Bluetooth stays on)")
check("Wi-Fi shown on", wifi.checked_func() == true)
wifi.callback()
check("Wi-Fi item turns it off", calls[#calls] == "wifioff", calls[#calls])
calls = {}
check("play from here in the selection popup", ui.highlight.buttons["12_coreader_play"] ~= nil)

local function playerState(status, start, out_s, book)
    write("/tmp/coreader/book", (book or "Made Up") .. "\n")
    write("/tmp/coreader/status", status .. "\n")
    write("/tmp/coreader/start", start .. "\n")
    write("/tmp/coreader/progress", string.format("out_time_us=%d\nprogress=continue\n", out_s * 1e6))
end

-- speed 0.8: 25 s of output after the 1.15 s buffer is 20 s of book: word 20, page 2
playerState("playing", "0 0.8", 25 + 1.15)
local msg = plugin:step()
check("follow moves to the heard page", current == 2, current)
check("follow message", msg == "Page 1 → 2", msg)
-- default mark: a black underline in the plugin's own view layer, refreshed
-- black-and-white ("fast"), the reader's grey selection layer untouched
local layer = view.view_modules.coreader_mark
check("mark layer registered", layer ~= nil)
check("underline does not use the grey selection", next(view.highlight.temp) == nil)
drawn = {}
layer:paintTo(screen, 0, 0)
local marked = layer.boxes and layer.boxes[1]
-- the sentence is words 19..24; this page ends at word 20
check("sentence of word 20 underlined on its page", marked and marked.from == 19 and marked.to == 20,
    marked and (marked.from .. ".." .. marked.to))
check("underline drawn black, under the text", #drawn == 1 and drawn[1].color == "black" and drawn[1].x == 10 and drawn[1].w == 300
    and drawn[1].y == 139 and drawn[1].h == 5)
check("underline refreshed black-and-white", refreshes[#refreshes] == "fast", refreshes[#refreshes])
local function wholeLine() -- what was last refreshed holds all of the line as painted now
    drawn = {}
    layer:paintTo(screen, 0, 0)
    local r, d = _G.last_region, drawn[1]
    return r.y <= d.y and r.y + r.h >= d.y + d.h
end
check("the last line's underline is refreshed whole", wholeLine())

-- three thicknesses, changed while the mark is on the page
check("normal is the default", plugin.mark_weight == "normal")
plugin:setMarkWeight("bold")
check("bold: twice as thick, at once", wholeLine() and drawn[1].h == 10 and drawn[1].y == 139 and refreshes[#refreshes] == "fast")
check("thickness saved", settings.coreader_mark_weight == "bold")
plugin:setMarkWeight("faint")
check("faint: half, and still black", wholeLine() and drawn[1].h == 2 and drawn[1].color == "black")
check("what is left of the bold line is refreshed too", _G.last_region.y + _G.last_region.h >= 139 + 10)
check("next time only the thin line", plugin.marked.box.h == 42, plugin.marked.box.h)
plugin:setMarkWeight("huge")
check("only the three", plugin.mark_weight == "faint" and settings.coreader_mark_weight == "faint")
plugin:setMarkWeight("normal")
check("back to normal", wholeLine() and drawn[1].h == 5 and plugin.marked.box.h == 45)
check("in sync on same page", plugin:step() == "In sync (page 2)")

-- the layer draws nothing on another page
current = 3
drawn = {}
layer:paintTo(screen, 0, 0)
check("no underline on another page", #drawn == 0)
current = 2

-- grey background, chosen in the menu
local style_menu = item("Mark the sentence being read").sub_item_table
check("mark style menu", #style_menu == 3 and style_menu[1].text == "Underline"
    and style_menu[2].text == "Grey background" and style_menu[3].text == "Off")
check("underline is the default", style_menu[1].checked_func() and not style_menu[2].checked_func())
style_menu[2].callback()
check("style saved", settings.coreader_mark_style == "grey")
check("switching style clears the old mark", layer.boxes == nil)
plugin:step()
local grey = view.highlight.temp[2] and view.highlight.temp[2][1]
check("grey mark in the selection layer", grey and grey.from == 19 and grey.to == 20)
check("grey mark refreshed as ui", refreshes[#refreshes] == "ui", refreshes[#refreshes])
plugin:clearMark()
check("grey mark cleared", next(view.highlight.temp) == nil)
style_menu[3].callback()
check("mark off", settings.coreader_mark_style == "off" and plugin:step() == "In sync (page 2)"
    and next(view.highlight.temp) == nil and layer.boxes == nil)
plugin:setMarkWeight("bold")
check("a thickness chosen while the mark is off turns the underline on", settings.coreader_mark_style == "underline" and plugin.mark_style == "underline")
plugin:setMarkWeight("normal")
plugin:step()
check("and it is back on the page", layer.boxes ~= nil)

-- play/pause from the headphones
plugin:onBluetoothLine("BTavrcpCommand 0")
check("headphone tap pauses", calls[#calls] == "pause", calls[#calls])
plugin:onBluetoothLine("BTavrcpCommand 1")
check("second tap within debounce ignored", #calls == 1, #calls)

-- stopped: play starts at the current page's first word
playerState("stopped", "0 1.0", 0)
write(TMP .. "/book.m4b", "x")
settings["coreader_audio_Made Up"] = TMP .. "/book.m4b"
current = 3
plugin.place = nil
msg = plugin:onPlayPause()
check("play from page start", calls[#calls] == "play " .. TMP .. "/book.m4b 21.00 1.00 Made Up 900 new", calls[#calls])
check("play message", msg == "Playing from 0:00:21", msg)

-- a folder saved as the audio path is not taken
settings["coreader_audio_Made Up"] = TMP
plugin.audio_path = nil
check("folder is not an audiobook", plugin:audioFile() == nil)
settings["coreader_audio_Made Up"] = TMP .. "/book.m4b"

-- selected word, from the selection popup
current = 4
local closed
local this = {
    selected_text = { pos0 = "w33" },
    highlightFromHoldPos = function() end,
    onClose = function() closed = true end,
}
ui.highlight.selected_text = this.selected_text
local button = ui.highlight.buttons["12_coreader_play"](this)
check("popup button label", button.text == "Play from here", button.text)
button.callback()
check("play from selected word", calls[#calls] == "play " .. TMP .. "/book.m4b 32.70 1.00 Made Up 900 new", calls[#calls])
check("popup closed", closed)
ui.highlight.selected_text = nil

-- seek while paused at book second 40
playerState("paused", "30 1.0", 10 + 1.15)
plugin:seekBy(30)
check("seek forward from heard position", calls[#calls]:match(" 70%.00 ") ~= nil, calls[#calls])
check("a skip leaves the running sleep timer", calls[#calls]:match(" 900 keep$") ~= nil, calls[#calls])

-- resume from pause starts again at the sentence that was being heard:
-- book second 40 is word 40, in the sentence of words 37..42, played from
-- a little before word 37; the player reconnects dropped headphones itself
playerState("paused", "30 1.0", 10 + 1.15)
msg = plugin:onPlayPause()
check("resume from the sentence start", calls[#calls] == "play " .. TMP .. "/book.m4b 36.70 1.00 Made Up 900 new",
    calls[#calls])
check("resume message", msg == "Playing from 0:00:36", msg)
-- before the first word: from the start; after the last: its sentence
playerState("paused", "0 1.0", 0.5 + 1.15)
plugin:onPlayPause()
check("resume before the first word", calls[#calls] == "play " .. TMP .. "/book.m4b 0.70 1.00 Made Up 900 new",
    calls[#calls])
playerState("paused", "90 1.0", 10 + 1.15)
plugin:onPlayPause()
check("resume after the last word", calls[#calls] == "play " .. TMP .. "/book.m4b 54.70 1.00 Made Up 900 new",
    calls[#calls])
-- audio paused in another book is not this book's: play starts here
current = 3
playerState("paused", "30 1.0", 10 + 1.15, "Another Book")
check("audio of another book is not this book's position", plugin:audioSeconds() == nil)
plugin.place = nil
plugin:onPlayPause()
check("play over another book's paused audio starts at this page",
    calls[#calls] == "play " .. TMP .. "/book.m4b 21.00 1.00 Made Up 900 new", calls[#calls])
headphones_answer = "not connected\n"
-- without a known position it plays from the page shown
write("/tmp/coreader/start", "")
current = 3
calls = {}
plugin.place = nil
plugin:onPlayPause()
check("resume without a position plays from the page", calls[#calls] == "play " .. TMP .. "/book.m4b 21.00 1.00 Made Up 900 new",
    calls[#calls])
headphones_answer = "connected\n"

-- a player error, at the start or later, is shown once
plugin.closed = false
playerState("playing", "0 1.0", 5)
plugin:tick()
write("/tmp/coreader/status", "error\n")
write("/tmp/coreader/error", "audio_missing\n")
check("error status is not playing", plugin:audioSeconds() == nil)
local before = #shown
plugin:tick()
check("player error shown", shown[#shown] == "The audiobook file is missing", shown[#shown])
plugin:tick()
check("player error shown once", #shown == before + 1, #shown - before)
-- another book's audio failing is not this book's error
playerState("playing", "0 1.0", 5)
plugin:tick()
write("/tmp/coreader/book", "Another Book\n")
write("/tmp/coreader/status", "error\n")
before = #shown
plugin:tick()
check("another book's error not shown", #shown == before, shown[#shown])
playerState("playing", "0 1.0", 5)
plugin:tick()
write("/tmp/coreader/status", "error\n")
write("/tmp/coreader/error", "no_headphones\n")
plugin:tick()
check("no headphones: said in their tab", plugin.bt_note == "The headphones are not connected" and _G.quick_opened == 1)
plugin:onCloseConfigMenu(); plugin.quick_tab, plugin.bt_note = nil, nil

-- the mark goes when the audiobook ends
current = 2
playerState("playing", "0 1.0", 20 + 1.15)
plugin:step()
check("marked while playing", plugin.marked ~= nil)
plugin:tick()
write("/tmp/coreader/status", "ended\n")
plugin:tick()
check("mark cleared at the end", plugin.marked == nil)

-- sound settings go straight to the player's files
plugin:setSound("volume", "35")
plugin:setSound("eq", "1 2 3 4 5 -6")
local function slurp(p) local f = io.open(p); local v = f and f:read("*a"); if f then f:close() end; return v end
check("volume written", slurp("/tmp/coreader/volume") == "35\n")
check("equalizer written", slurp("/tmp/coreader/eq") == "1 2 3 4 5 -6\n")

-- the tap in the middle of the page
local zone = _G.zones and _G.zones[1]
check("middle tap goes before the page turn", zone and zone.overrides[1] == "tap_forward")
current = 2
plugin.has_audio = nil
playerState("playing", "0 1.0", 20 + 1.15)
local asked = {}
local old_ask = plugin.askPlayer
plugin.askPlayer = function(self, cmd, ...) asked[#asked + 1] = cmd; return old_ask(self, cmd, ...) end
_G.opened = 0
check("middle tap is taken", zone.handler() == true)
check("middle tap pauses and opens the player", asked[#asked] == "pause" and _G.opened == 1, asked[#asked])
plugin:closePlayer()
playerState("paused", "0 1.0", 20 + 1.15)
calls = {}
do  -- sync never opens the player
    local before, real = _G.opened, plugin.syncer
    plugin.player_sheet, plugin.syncer = nil, { there = 4000, status = "ask" }
    plugin:syncChanged()
    check("sync stays in the background", _G.opened == before and plugin.player_sheet == nil)
    plugin.syncer = real
end
plugin:showPlayer()
plugin:panelPlayPause()
check("Play goes on from the sentence, with a new timer", calls[#calls]:match(" 18%.70 1%.00 Made Up 900 new$") ~= nil, calls[#calls])
check("a second tap while it starts does nothing", (function() local n = #calls; plugin:panelPlayPause(); return #calls == n end)())
plugin.starting = nil
plugin:closePlayer()
-- the sleep timer pausing brings the player up by itself
playerState("playing", "0 1.0", 20 + 1.15); plugin:tick()
_G.opened = 0
playerState("paused", "0 1.0", 20 + 1.15); write("/tmp/coreader/paused_by", "timer\n")
plugin:tick()
check("the player shows after the sleep timer", _G.opened == 1)
plugin:closePlayer()
os.remove("/tmp/coreader/paused_by")
plugin:setSleep(30)
check("another timer length", calls[#calls] == "sleep 1800", calls[#calls])
plugin:setSleep(15)
plugin.has_audio = false
check("without an audiobook the tap turns the page", zone.handler() == false)
plugin.has_audio = nil
plugin.askPlayer = old_ask

------------------------------------------------------------------ the place
playerState("stopped", "0 1.0", 0)
plugin.player_sheet, plugin.quick_sheet, plugin.waiting, plugin.starting = nil, nil, nil, nil
-- the page shown and when its words are heard
local t2, t2b = plugin:pageTimes(2)
local t3 = plugin:pageTimes(3)
check("page times", t2 and t2b >= t2 and t3 > t2b, tostring(t2) .. " " .. tostring(t2b) .. " " .. tostring(t3))
-- reading on without the audio moves the place, once the page has been read a while
plugin.place, plugin.read_row, plugin.read_page = { t = t2, from = "audio" }, nil, nil
current = 3
plugin:onPageUpdate(3)
check("not at once", plugin.place.t == t2)
_G.last_scheduled()
check("after a while the place is the page read", plugin.place.t == t3 and plugin.place.from == "page", plugin.place.t)
calls = {}
plugin:onPlayPause()
check("and Play goes on from there", calls[#calls]:match("^play %S+ " .. string.format("%.2f", t3):gsub("%.", "%%.") .. " ") ~= nil, calls[#calls])
-- leafed past: nothing
plugin.place = { t = t2, from = "audio" }
plugin:onPageUpdate(3); local first = _G.last_scheduled
plugin:onPageUpdate(4); first()
check("a page only passed does not count", plugin.place.t == t2)
-- back again, or far away: only after several pages in a row
plugin.place, plugin.read_row, plugin.read_page = { t = 100000, from = "audio" }, nil, nil
plugin:pageRead(2); plugin:pageRead(3)
check("a look elsewhere does not count", plugin.place.t == 100000)
plugin:pageRead(4)
check("reading on there does", plugin.place.from == "page" and plugin.place.t < 100000)
-- on the page of the place already
plugin.place = { t = t2 + 0.1, from = "abs" }
plugin:pageRead(2)
check("the place on this page stays exact", plugin.place.t == t2 + 0.1 and plugin.place.from == "abs")
-- a paused stream is of the old place
playerState("paused", "0 1.0", t2 + 1.15)
plugin.place = { t = t2, from = "audio" }
calls = {}; plugin:pageRead(3)
check("reading on takes the paused audio away", calls[#calls] == "stop", calls[#calls])
playerState("stopped", "0 1.0", 0)

-- with Audiobookshelf: Play asks it first
local answer, asked
plugin.syncer = {
    state = {}, moved = function(self, t) self.state.here = t end, soon = function() end, tick = function() end,
    worthAsking = function() return true end, sendOff = function() _G.sent_off = true end, close = function() end,
    check = function(_, f) asked = (asked or 0) + 1; answer = f end,
}
plugin.place = { t = t2, from = "audio" }
calls = {}; plugin:onPlayPause()
check("Play waits for the answer", asked == 1 and #calls == 0)
plugin.place = { t = t3, from = "abs" }        -- it said: over there
answer("adopt")
check("then plays from where it says", #calls == 1 and calls[1]:match("^play ") ~= nil, calls[1])
calls = {}; plugin:onPlayPause(); plugin:onPlayPause()
check("a second press does not wait", #calls == 1 and calls[1]:match("^play ") ~= nil, #calls)
answer("adopt"); check("and the late answer starts nothing", #calls == 1, #calls)
calls = {}; plugin:onPlayPause(); local waited = _G.last_scheduled
_G.opened = 0; answer("ask")
check("a question: no audio, the player opens", #calls == 0 and _G.opened == 1)
waited(); check("nor after the wait", #calls == 0)
plugin:closePlayer()
calls = {}; plugin:onPlayPause(); _G.last_scheduled()
check("no answer in time: plays anyway", #calls == 1, #calls)
plugin.syncer.status = "offline"; plugin.syncer.worthAsking = function() return false end
calls = {}; asked = 0; plugin:onPlayPause()
check("offline: plays at once", #calls == 1 and asked == 0)
-- going to sleep and closing send the place off
_G.sent_off = nil; plugin:onSuspend(); check("sent when the Kindle sleeps", _G.sent_off)
plugin.asleep = nil
plugin.syncer, plugin.place = nil, nil

-- the headphones tab
local MINE, NEW = "AA:BB:CC:6A:37:11", "11:22:33:44:55:66"
_G.bt_answer = "state 2\npaired " .. MINE .. " connected My Buds 3\nfound " .. NEW .. " - New Ones\nfound 11:22:33:44:55:77 - ?\n"
local bt = plugin:btRead()
check("devices read", bt.on and #bt.paired == 1 and bt.paired[1].name == "My Buds 3" and bt.paired[1].connected
    and #bt.found == 1 and bt.found[1].name == "New Ones" and not bt.found[1].connected)
playerState("stopped", "0 1.0", 0)
calls = {}; plugin:btTap(bt.paired[1])
check("tap: disconnect", calls[1] == "btdisconnect " .. MINE and plugin.bt_busy.text == "Disconnecting…", calls[1])
calls = {}; plugin:btTap(bt.found[1]); check("one thing at a time", #calls == 0)
_G.bt_answer = "state 1\npaired " .. MINE .. " - My Buds 3\n"
bt = plugin:btRead(); check("and done", plugin.bt_busy == nil and not bt.paired[1].connected)
calls = {}; plugin:btTap(bt.paired[1]); check("tap: connect", calls[1] == "btconnect " .. MINE and plugin.bt_busy, calls[1])
plugin.bt_busy.till = 0; plugin:btRead(); check("patience ends", plugin.bt_busy == nil)
calls = {}; plugin:btTap({ addr = NEW, name = "New Ones", new = true }); check("tap: pair", calls[1] == "btpair " .. NEW, calls[1])
plugin.bt_busy = nil
calls = {}; plugin:btScan(); plugin:btScan(); check("looking once", #calls == 1 and calls[1] == "btscan 1" and plugin:btScanning())
calls = {}; plugin:btSwitch(false); check("off", calls[1] == "btoff" and not plugin:btScanning(), calls[1])
_G.bt_answer = "state 0\n"; plugin:btRead(); check("off is seen", plugin.bt_busy == nil)
-- the headphones go while it plays: the book waits
playerState("playing", "0 1.0", 5); calls = {}
plugin:onBluetoothLine("BTstateChanged 2 "); check("connected: nothing to do", #calls == 0)
plugin:onBluetoothLine("BTstateChanged 1 "); check("disconnected: paused", calls[1] == "pause", calls[1])
playerState("stopped", "0 1.0", 0); calls = {}
plugin:onBluetoothLine("BTstateChanged 0 "); check("not playing: nothing to do", #calls == 0)
-- Play without headphones leads to the tab
write("/tmp/coreader/error", "no_headphones\n"); _G.quick_opened = 0
plugin:onPlayerStatus("error"); check("no headphones: the tab opens", _G.quick_opened == 1 and plugin.quick_tab == 4 and plugin.bt_note ~= nil)
plugin:onCloseConfigMenu(); plugin.quick_tab, plugin.bt_note = nil, nil

-- the chapter for the player
plugin.ui.toc = { getTocTitleByPage = function(_, p) return p >= 4 and "Four on" or p >= 2 and "Two" or "" end }
playerState("stopped", "0 1.0", 0)
current, plugin.place = 2, nil
check("chapter of the page", plugin:chapter() == "Two", plugin:chapter())
plugin.place = { t = 45, from = "abs" }
check("chapter of the place", plugin:chapter() == "Four on", plugin:chapter())
current, plugin.place = 1, nil
check("no chapter before the first", plugin:chapter() == nil)
plugin.ui.toc = nil
check("no contents, no chapter", plugin:chapter() == nil)

-- Audiobookshelf's place came in while the book was closed
do
    local path = TMP .. "/coreader/Made Up.place.lua"
    _G.kept_places = { [path] = { here = 45, base = 45, from = "abs", item = "i", turn = true, was = 12 } }
    playerState("paused", "0 1.0", 12 + 1.15)
    local stopped
    local again = CoReader:new{ ui = ui, view = view, dialog = {}, path = "/plugin",
        askPlayer = function(_, cmd) if cmd == "stop" then stopped = true; playerState("stopped", "0 1.0", 0) end return "" end }
    check("audio paused at the old place is put away", stopped and again.place.t == 45 and again.place.from == "abs", again.place.t)
    current = 2
    again:turnToPlace()
    check("the book opens at the new place", current == pageOf(45), current)
    check("only once", again.sync_state.turn == nil and again.turn_to == nil and again.came_from == 12)
    again.closed = true
    current = 1
end

-- a book without data, and data copied in while it is open
doc.file = "/mnt/us/documents/Other.epub"
check("no data message", plugin:step() == "No word data for this book")
settings["coreader_audio_Other"] = TMP .. "/book.m4b"
-- without data there is no sentence: the paused stream goes on, or, once
-- the headphones were dropped, starts again from the heard position
playerState("paused", "30 1.0", 10 + 1.15, "Other")
check("resume without data", plugin:onPlayPause() == "Playing" and calls[#calls] == "resume 900", calls[#calls])
headphones_answer = "not connected\n"
plugin:onPlayPause()
check("resume without data after the headphones dropped",
    calls[#calls] == "play " .. TMP .. "/book.m4b 40.00 1.00 Other 900 new", calls[#calls])
headphones_answer = "connected\n"
playerState("stopped", "0 1.0", 0)
msg = plugin:onPlayPause()
check("playing without data says the page will not follow",
    msg == "Playing from 0:00:00. No word data for this book: the page will not follow", msg)
write(TMP .. "/coreader/Other.words.txt", table.concat(txt, "\n") .. "\n")
write(TMP .. "/coreader/Other.words.bin", table.concat(bin))
check("data copied later is found", plugin:loadWords() == true)

plugin:onCloseDocument()
check("closed", plugin.closed)

os.execute("rm -rf '" .. TMP .. "' /tmp/coreader")
print(string.format("smoke: %d checks, %d failed", count, failures))
os.exit(failures == 0 and 0 or 1)
