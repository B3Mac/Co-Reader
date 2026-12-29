-- coreader: the audiobook plays inside KOReader on a Kindle and the page
-- follows the voice.
--
-- coreader_player.sh plays the audiobook (ffmpeg into the Kindle's GStreamer).
-- build_sync.py makes two files per book: words.txt, the book's words one per
-- line, and words.bin, when each of them is heard. Following works on the text
-- itself, not on percentages: the book's words are joined into one string of
-- letters and digits, the first letters of a page are found in that string, so
-- every page knows which word it starts with, and the heard word names its
-- page whatever the font, images or margins.

local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local gettext = require("gettext")
local logger = require("logger")
local time = require("ui/time")
local lfs = require("libs/libkoreader-lfs")
local T = require("ffi/util").template

local clock = require("coreader_clock")
local text = require("coreader_text")
local ui_parts = require("coreader_ui")
local sound = require("coreader_sound")
-- The panels: those of immersive.koplugin where that is installed. It is loaded
-- after this plugin, so they are only looked for when first needed.
local panels = setmetatable({}, { __index = function(this, key)
    local found, shell = pcall(require, "immersive_panels")
    local use = found and shell or require("coreader_panels")
    for k, v in pairs(use) do rawset(this, k, v) end
    return use[key]
end })
local sync = require("coreader_sync")
local _ = require("coreader_l10n").translator(gettext.current_lang, gettext)

local BASE = "/tmp/coreader/"   -- the player's state, see coreader_player.sh
local SYNC_DIR = DataStorage:getSettingsDir() .. "/coreader/"
local TICK_PLAYING = 1           -- seconds between follow checks while audio plays
local TICK_IDLE = 3              -- seconds between checks otherwise
local PROBE_LEN = 40             -- letters taken from a page to find it in the book
local MIN_PROBE = 12             -- fewer letters than this cannot place a page
local PROBE_OFFSETS = { 0, 20, 60, 120, 240 }
local MAX_PAGE_WORDS = 600       -- bound when walking the words of a page
local READ_DWELL = 12            -- seconds on a page before it counts as being read
local READ_AHEAD = 600           -- seconds of audio: reading on this far is simply reading on
local READ_PAGES = 3             -- pages read in a row that make a place elsewhere the new one
local SYNC_WAIT = 4              -- seconds Play waits for Audiobookshelf
local WAKE_WAIT = 10             -- the same just after waking, when Wi-Fi is still coming back
local BUTTON_POLL = 0.5          -- seconds between reads of the Bluetooth event file
local BUTTON_DEBOUNCE = 0.8      -- seconds: one press can arrive twice
local RADIO_POLL = 20            -- seconds between Wi-Fi/Bluetooth state reads
local SEEK_STEP = 30             -- seconds for back/forward
local SLEEP_MINUTES = 15         -- the sleep timer each time a book is opened; every play starts it anew
local START_WAIT = 20            -- seconds the player may take to start (headphones reconnecting)
-- a tap here opens the player; the sides still turn pages
local PLAYER_ZONE = { ratio_x = 1/4, ratio_y = 1/4, ratio_w = 1/2, ratio_h = 1/2 }
local WORD_LEAD_IN = 0.3         -- seconds of audio played before a word started at
-- How the sentence being read is shown, and the screen refresh for it.
-- A grey background passes through black on e-ink before it settles, in
-- every refresh mode (seen on a Paperwhite 5; the framebuffer itself is grey
-- throughout). A black underline is black and white only and appears cleanly.
local MARK_STYLES = {
    underline = { refresh = "fast" },
    grey = { refresh = "ui" },
    off = {},
}
local DEFAULT_MARK_STYLE = "underline"
-- how thick the underline is, in pixels; always black, as grey would not come out clean (see above)
local MARK_WEIGHTS = {
    faint = math.max(1, math.floor(Size.line.thick / 2)),
    normal = Size.line.thick,
    bold = Size.line.thick * 2,
}
local SPEEDS = { 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0 }
-- AVRCP play and pause as the Kindle's btfd reports them; both toggle, as the
-- headphones only know that a tap means "play/pause"
local AVRCP_PLAYPAUSE = { ["0"] = true, ["1"] = true }


local PLAYER_ERRORS = {
    ffmpeg_missing = _("ffmpeg is missing: copy ffmpeg-armhf to /mnt/us/co-reader/bin/"),
    audio_missing = _("The audiobook file is missing"),
    no_gstreamer = _("This Kindle has no GStreamer player (gst-launch)"),
    no_headphones = _("The headphones are not connected"),
    part_missing = "This part of the audiobook is not on the Kindle",
    no_volume = "The volume control does not work, so nothing was played",
    no_sound = "No sound came out. Tap Play to try again",
    ffmpeg_failed = _("The audiobook stopped with an error"),
}

local function isFile(path)
    return path ~= nil and lfs.attributes(path, "mode") == "file"
end

-- The underline is drawn by a view module of the plugin's own: the reader's
-- temporary highlight layer is shared with the reader's text selection.
local MarkLayer = {}
MarkLayer.__index = MarkLayer

function MarkLayer:set(page, boxes)
    self.page, self.boxes = page, boxes
end

function MarkLayer:paintTo(bb)
    if not self.boxes or self.ui:getCurrentPage() ~= self.page then return end
    for _i, box in ipairs(self.boxes) do
        local rect = self.view:pageToScreenTransform(self.page, box)
        if rect then
            bb:paintRect(rect.x, rect.y + rect.h - 1, rect.w, self.thick, Blitbuffer.COLOR_BLACK)
        end
    end
end

local function readAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function shq(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function notify(msg)
    UIManager:show(InfoMessage:new{ text = msg, timeout = 3 })
end

local function nowSeconds()
    return time.to_s(time.now())
end

local CoReader = WidgetContainer:extend{
    name = "coreader",
    is_doc_only = true,
}
for name, f in pairs(sound) do
    if type(f) == "function" and name ~= "new" then CoReader[name] = f end
end

function CoReader:init()
    -- the player needs the Kindle's lipc and GStreamer; following needs a
    -- reflowable document (EPUB, FB2, ...)
    if not Device:isKindle() then return end
    self.player = self.path .. "/coreader_player.sh"
    ui_parts.icon_dir = self.path .. "/icons/"
    self:replaceBottomMenu()
    if not self.ui.rolling then return end
    self.active = true
    self.sleep_min = SLEEP_MINUTES
    self.follow = G_reader_settings:nilOrTrue("coreader_follow")
    self.mark_style = G_reader_settings:readSetting("coreader_mark_style")
    if not MARK_STYLES[self.mark_style] then self.mark_style = DEFAULT_MARK_STYLE end
    -- KOReader opens the book anew by itself after a change of font or margins: not the listener's doing
    self.reloaded = self.ui.reloading
    self.mark_weight = G_reader_settings:readSetting("coreader_mark_weight")
    if not MARK_WEIGHTS[self.mark_weight] then self.mark_weight = "normal" end
    self.mark_layer = setmetatable({ thick = MARK_WEIGHTS[self.mark_weight] }, MarkLayer)
    self.view:registerViewModule("coreader_mark", self.mark_layer)
    self.show_radios = G_reader_settings:nilOrTrue("coreader_show_radios")
    -- those who come from aloudsync keep their speed and paths
    self.speed = tonumber(G_reader_settings:readSetting("coreader_speed")
        or G_reader_settings:readSetting("aloudsync_speed")) or 1.0
    self.audio_path = nil
    -- a state left from before this document was opened is not news
    self.last_status = self:status()
    self:openPlace()
    self:resetLayout()
    self:onDispatcherRegisterActions()
    -- "Play from here" in the popup shown for selected text; the key sorts it
    -- just before KOReader's own last item, 12_search
    self.ui.highlight:addToHighlightDialog("12_coreader_play", function(this)
        return {
            text = _("Play from here"),
            callback = function()
                this:highlightFromHoldPos()
                local msg = self:playSelectedWord()
                this:onClose()
                notify(msg)
            end,
        }
    end)
    self.ui.menu:registerToMainMenu(self)
    self.ui:registerTouchZones({ {
        id = "coreader_player_tap", ges = "tap", screen_zone = PLAYER_ZONE,
        overrides = { "tap_forward", "tap_backward" },
        handler = function() return self:onMiddleTap() end,
    } })
    UIManager:scheduleIn(TICK_IDLE, function() self:tick() end)
    self:startButtons()
    self.radio_text = nil
    -- shown in the top status bar (crengine's header)
    self.radio_header = function()
        if self.show_radios and self.radio_text then return self.radio_text .. "  " end
    end
    if self.ui.crelistener then
        self.ui.crelistener:addAdditionalHeaderContent(self.radio_header)
    end
    self:pollRadios()
end

------------------------------------------------------------------ the bottom menu

-- A swipe up shows five tabs (orientation, light, volume, headphones, exit) in place of
-- KOReader's own bottom menu; that one stays in the top menu, under the
-- document settings tab.
function CoReader:replaceBottomMenu()
    local config = self.ui.config
    if not config or not config.onShowConfigMenu then return end
    self.quick_on = G_reader_settings:nilOrTrue("coreader_quick")
    local original = config.onShowConfigMenu
    self.fullBottomMenu = function() original(config) end
    config.onShowConfigMenu = function(this)
        if not self.quick_on then return original(this) end
        -- KOReader asks for this menu along with its top menu too, just before
        -- that one opens: one menu is enough
        UIManager:nextTick(function()
            if self.ui.menu.menu_container or self.quick_sheet or not self.ui.document then return end
            self:showQuick()
        end)
        self.ui:handleEvent(Event:new("HandledAsSwipe")) -- cancel any pan scroll made
        return true
    end
    self.ui.menu:registerToMainMenu({
        addToMainMenu = function(_this, menu_items)
            menu_items.coreader_full_settings = {
                text = "Font, margins and all other book settings",
                sorting_hint = "typeset",
                callback = function() self.fullBottomMenu() end,
            }
            menu_items.coreader_quick = {
                text = "Simple swipe-up menu",
                sorting_hint = "typeset",
                checked_func = function() return self.quick_on end,
                callback = function()
                    self.quick_on = not self.quick_on
                    G_reader_settings:saveSetting("coreader_quick", self.quick_on)
                end,
            }
        end,
    })
end

function CoReader:btSheet()
    return not self.closed and self.quick_sheet and self.quick_tab == panels.HEADPHONES and self.quick_sheet or nil
end

function CoReader:showQuick(tab)
    self:closePlayer()
    if self.quick_sheet then self.quick_sheet:close() end
    self.quick_tab = tab or self.quick_tab
    self.quick_sheet = panels.openQuick(self, self.ui, _)
    if self.quick_tab == panels.HEADPHONES then self:btWatch() end
end

-- Before the book is left: the audio is paused, as nothing out there controls it;
-- the place is kept, and Play goes on from it.
function CoReader:leave()
    if self.keep_sound then
        UIManager:unschedule(self.keep_sound)
        self:askPlayer("keep")
    end
    if self.active and self:status() == "playing" then
        self:heard()
        self:askPlayer("pause")
    end
end

-- Out of KOReader.
function CoReader:exitReader()
    self:leave()
    self.ui.menu:exitOrRestart()   -- closing the document sends the place off
end

------------------------------------------------------------------ the player panel

-- does this book have an audiobook? looked up once per document, as it
-- searches the disk
function CoReader:hasAudio()
    if self.has_audio == nil then self.has_audio = self:audioFile() ~= nil end
    return self.has_audio
end

-- with the book open, the player is there: one tap on Play and it reads
function CoReader:onReaderReady()
    if not self.active then return end
    UIManager:scheduleIn(1, function()
        if self.closed then return end
        local play = sound.play_next == self.ui.document.file
        sound.play_next = nil
        if self:hasAudio() and self:status() ~= "playing" and not self.reloaded then self:showPlayer() end
        self:startSync()
        if play and self.player_sheet then self:panelPlayPause() end
    end)
end

function CoReader:showPlayer()
    if self.player_sheet or self.closed then return end
    self:onCloseConfigMenu()
    panels.openPlayer(self, _, text.clock, SPEEDS)
    self:pollPlayer()
end

function CoReader:onCloseConfigMenu()
    if self.quick_sheet then self.quick_sheet:close() end
end

function CoReader:closePlayer()
    if self.player_sheet then self.player_sheet:close() end
end

-- a tap in the middle of the page: pause and show the player. Without an
-- audiobook the tap turns the page as it always did.
function CoReader:onMiddleTap()
    if not self.active or not self:hasAudio() then return false end
    if self:status() == "playing" then self:pauseNow() end
    self:showPlayer()
    return true
end

-- the player answers from the background: keep the panel in step with it, and
-- put it away once the audio it was asked for is heard
function CoReader:pollPlayer()
    local sheet = self.player_sheet
    if not sheet or self.closed then return end
    local st = self:status()
    if self.starting then
        local waited = nowSeconds() - self.starting
        if st == "playing" and waited >= 1 then
            self.starting = nil
            sheet:close()
            return
        elseif (st == "error" and waited >= 1) or waited > START_WAIT then
            self.starting = nil
        end
    end
    if sheet.shown_title ~= panels.shown(self, _, text.clock) and not sheet.choosing then
        sheet:rebuild()
    end
    UIManager:scheduleIn(1, function() self:pollPlayer() end)
end

-- the player's old state must not be taken for the new one
function CoReader:startFromPanel(start)
    os.remove(BASE .. "status")
    self.starting = nowSeconds()
    start()
    if self.player_sheet then
        if self:audioFile() then self.player_sheet:rebuild() else self.starting = nil end
    end
end

function CoReader:pauseNow()
    self:askPlayer("pause")   -- waits, so that the panel shows the pause
end

function CoReader:panelPlayPause()
    if self.starting then return end
    if self:status() == "playing" then
        self:pauseNow()
        self.player_sheet:rebuild()
        return
    end
    self:withLatest(function()
        local from = self:startPlace()
        self:startFromPanel(function() self:startAt(from) end)
    end)
end

function CoReader:panelSeek(direction)
    if self.starting then return end
    local t = self:audioSeconds() or self.place and self.place.t or self:timeForCurrentPage()
    self:startFromPanel(function() self:startAt(t + direction * SEEK_STEP, "keep") end)
end

function CoReader:panelPlayPage()
    if self.starting then return end
    local from = self:timeForCurrentPage()
    self:startFromPanel(function() self:startAt(from) end)
end

------------------------------------------------------------------ the place

-- Where the listener is in the book, in seconds of the audiobook, however they
-- got there: { t =, from = "audio" | "page" | "abs" }. It is kept over a restart,
-- and given to Audiobookshelf when that is set up.

function CoReader:placeFile()
    return SYNC_DIR .. (self:docStem() or "") .. ".place.lua"
end

function CoReader:openPlace()
    lfs.mkdir(SYNC_DIR)
    self.place_store = LuaSettings:open(self:placeFile())
    self.sync_state = self.place_store:readSetting("place") or {}
    local here = tonumber(self.sync_state.here)
    if here then self.place = { t = here, from = self.sync_state.from or "audio" } end
    -- the player may have gone on since, with the book closed
    self:heard()
end

function CoReader:keepPlace(state)
    state.from = self.place and self.place.from
    self.place_store:saveSetting("place", state)
    self.place_store:flush()
end

function CoReader:setPlace(t, from)
    self.place = { t = t, from = from }
    if self.syncer then
        self.syncer:moved(t)
    else
        self.sync_state.here = t
        local now = nowSeconds()
        if not self.place_kept or now - self.place_kept >= sync.SAVE_EVERY then
            self.place_kept = now
            self:keepPlace(self.sync_state)
        end
    end
end

-- take the place from the player
function CoReader:heard()
    local t = self:audioSeconds()
    if t then self:setPlace(t, "audio") end
end

-- where Play goes on: at the start of the sentence that was heard, or at the page
-- that was being read
function CoReader:startPlace()
    local t = self:audioSeconds()
    if t then return self:sentenceStartTime(t) or t end
    local place = self.place
    if place and place.from == "page" then return place.t end
    if place then return self:sentenceStartTime(place.t) or place.t end
    return self:timeForCurrentPage()
end

-- when the words of page p are heard: from, to; nil when that is not known
function CoReader:pageTimes(p)
    if not self:loadWords() then return nil end
    local a, b = self:pageStart(p), p < self:pageCount() and self:pageStart(p + 1) or #self.words.book + 1
    if a >= b then return nil end
    local times, starts = self.words.times, self.words.starts
    return times[text.lastAtOrBelow(starts, a)], times[text.lastAtOrBelow(starts, b - 1)]
end

-- Reading without the audio moves the place too, so that the audiobook goes on
-- where the reader stopped. Leafing about does not: a page counts after READ_DWELL
-- seconds, and one that is not simply the next bit of the book only as the last of
-- several read in a row.
function CoReader:pageOpened(p)
    self.page_serial = (self.page_serial or 0) + 1
    local serial = self.page_serial
    if self:status() == "playing" then return end
    UIManager:scheduleIn(READ_DWELL, function()
        if self.closed or serial ~= self.page_serial or self.asleep or self.starting then return end
        if self:status() == "playing" or self.player_sheet or self.quick_sheet then return end
        local ok, err = pcall(self.pageRead, self, p)
        if not ok then logger.warn("coreader: reading place failed:", err) end
    end)
end

function CoReader:pageRead(p)
    local from, to = self:pageTimes(p)
    if not from then return end
    local step = self.read_page and p - self.read_page
    self.read_row = (step == 1 or step == 2) and self.read_row + 1 or 1
    self.read_page = p
    local place = self.place
    if place and place.t >= from - 1 and place.t <= to + 1 then return end
    local on = place and from > place.t and from - place.t <= READ_AHEAD
    if not on and self.read_row < READ_PAGES then return end
    -- a paused stream belongs to the old place
    if self:status() == "paused" then self:runPlayer("stop") end
    self:setPlace(from, "page")
    if self.syncer then self.syncer:soon() end
end

-- show the page that holds second t
function CoReader:goToTime(t)
    if not self:loadWords() then return end
    local cur = self.ui:getCurrentPage()
    local p = self:pageOfChar(self.words.starts[text.lastAtOrBelow(self.words.times, t)], cur)
    if not p or p == cur then return end
    if self.ui.link and self.ui.link.addCurrentLocationToStack then self.ui.link:addCurrentLocationToStack() end
    self.ui:handleEvent(Event:new("GotoPage", p))
end

------------------------------------------------------------------ Audiobookshelf

local ABS_CONF = SYNC_DIR .. "audiobookshelf.txt"

-- the address and the key in the file, "" for what is missing; nil without a file
local function absConf()
    local s = readAll(ABS_CONF)
    if not s then return nil end
    local function setting(name)
        return (("\n" .. s):match("\n[^a-z\n]*" .. name .. "[ \t]*=[ \t]*([^\n]*)") or ""):gsub("%s", "")
    end
    return (setting("server")), (setting("key"))
end

-- a server is known, but not who listens
function CoReader:wantsSignIn()
    local server, key = absConf()
    return server ~= nil and key == ""
end

function CoReader:startSync()
    local _server, key = absConf()
    if self.syncer or not key or key == "" then return end
    if not self:hasAudio() and not self:loadWords() then return end
    local props = self.ui.doc_props or {}
    local rapidjson = require("rapidjson")
    self.syncer = sync.new{
        state = self.sync_state,
        titles = { props.title or self:docStem() or "", self:docStem() or "" },
        last_word = self:loadWords() and self.words.times[#self.words.times] or nil,
        out_base = BASE .. "abs.",
        run = function(...)
            local args = { "sh", shq(self.path .. "/coreader_abs.sh") }
            for _i, a in ipairs({ ... }) do args[#args + 1] = shq(a) end
            os.execute("ABS_CONF=" .. shq(ABS_CONF) .. " " .. table.concat(args, " ") .. " >/dev/null 2>&1 &")
        end,
        read = readAll,
        remove = os.remove,
        later = function(s, f) UIManager:scheduleIn(s, f) end,
        now = nowSeconds,
        decode = function(s)
            local ok, v = pcall(rapidjson.decode, s)
            return ok and v or nil
        end,
        keep = function(state) self:keepPlace(state) end,
        playing = function() return self:status() == "playing" or self.starting ~= nil end,
        samePage = function(there)
            local from, to = self:pageTimes(self.ui:getCurrentPage())
            local here = self.place and self.place.t
            return from and here and self.place.from ~= "audio"
                and here >= from - 1 and here <= to + 1 and there >= from - 1 and there <= to + 1
        end,
        adopt = function(t) self:followAbs(t) end,
        changed = function() self:syncChanged() end,
    }
    self.syncer.off = G_reader_settings:isTrue("coreader_abs_off")
    -- the first time there may be a place in KOReader, but none of ours
    if not self.sync_state.here and self.ui:getCurrentPage() > 1 then
        self:setPlace(self:timeForCurrentPage(), "page")
    end
    if not self.syncer.off then self.syncer:check() end
end

-- One request while signing in. The key and the password go to the script
-- through a pipe: no file, no command line.
function CoReader:absPost(server, key, path, tbl, done)
    local rapidjson = require("rapidjson")
    local out = BASE .. "abs.signin"
    os.remove(out)
    local p = io.popen("sh " .. shq(self.path .. "/coreader_abs.sh") .. " post " .. shq(server) .. " " .. shq(path)
        .. " " .. shq(out) .. " >/dev/null 2>&1", "w")
    if not p then return done("error", "pipe") end
    p:write(key, "\n", rapidjson.encode(tbl), "\n")
    p:close()
    local asked = nowSeconds()
    local function look()
        local s = readAll(out)
        if not s and nowSeconds() - asked < sync.ANSWER_WAIT then return UIManager:scheduleIn(0.2, look) end
        os.remove(out)
        local line, body = (s or "offline\n"):match("^([^\n]*)\n?(.*)$")
        local word, rest = line:match("^(%S*)%s*(.*)$")
        local ok, answer = pcall(rapidjson.decode, body)
        done(word, rest, ok and answer or nil)
    end
    UIManager:scheduleIn(0.2, look)
end

local SIGN_IN_TROUBLE = {
    denied = "Audiobookshelf did not accept this name and password.",
    offline = "Nothing answers at this address. Is Wi-Fi on?",
    none = "There is no Audiobookshelf at this address.",
    setup = "This address is not right.",
    tls = "The connection to this address is not secure.",
    nokey = "This account can't make a key. Ask for one in Audiobookshelf, under Settings, API Keys.",
}

function CoReader:signIn(server, name, password)
    local busy = InfoMessage:new{ text = "Signing in…", dismissable = false }
    UIManager:show(busy)
    UIManager:forceRePaint()
    sync.signIn(function(key, path, tbl, f) self:absPost(server, key, path, tbl, f) end, name, password,
        function(key, word, rest)
            UIManager:close(busy)
            if self.closed then return end
            if not key then
                local why = rest == "http 429" and "Too many tries. Wait a few minutes."
                    or SIGN_IN_TROUBLE[word] or "Audiobookshelf answered with an error (" .. tostring(rest) .. ")."
                return self:showSignIn(why, server, name, password)
            end
            local f = io.open(ABS_CONF .. ".new", "wb")
            local ok = f and f:write("server = ", server, "\nkey = ", key, "\n")
            if f then ok = f:close() and ok end
            if not ok or not os.rename(ABS_CONF .. ".new", ABS_CONF) then
                return notify("The key could not be saved on the Kindle.")
            end
            if self.syncer then self.syncer:close(); self.syncer = nil end
            G_reader_settings:saveSetting("coreader_abs_off", false)
            self:startSync()
            if self.syncer then self:showPlayer() else notify("Signed in to Audiobookshelf") end
        end)
end

function CoReader:showSignIn(why, server, name, password)
    self:closePlayer()
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local known = absConf()
    local dlg
    dlg = MultiInputDialog:new{
        title = "Sign in to Audiobookshelf",
        fields = {
            { description = why or "Server", text = server or known or "", hint = "http://192.168.1.10:13378" },
            { text = name or "", hint = "User name" },
            { text = password or "", hint = "Password", text_type = "password" },
        },
        -- the address is there already: go on with the name
        focused_field_idx = (server or known or "") == "" and 1 or (name or "") == "" and 2 or 3,
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function() UIManager:close(dlg) end,
            },
            {
                text = "Sign in",
                callback = function()
                    local f = dlg:getFields()
                    local address = sync.address(f[1])
                    local user = f[2]:gsub("^%s+", ""):gsub("%s+$", "")
                    if not address then return notify(SIGN_IN_TROUBLE.setup) end
                    if user == "" then return notify("Type your Audiobookshelf user name.") end
                    UIManager:close(dlg)
                    self:signIn(address, user, f[3])
                end,
            },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

-- the Kindle goes where Audiobookshelf is (or back)
function CoReader:followAbs(t)
    if self:status() == "paused" then self:askPlayer("stop") end
    self.place = { t = t, from = "abs" }
    self:keepPlace(self.sync_state)
    self:goToTime(t)
end

-- What the syncer has to say is in the player, for when it is opened. It never opens it.
function CoReader:syncChanged()
    local sheet = self.player_sheet
    if self.closed or not sheet or sheet.choosing then return end
    if sheet.shown_title ~= panels.shown(self, _, text.clock) then sheet:rebuild() end
end

-- Audio is about to start: hear from Audiobookshelf first, for a moment at most.
-- Pressing Play again does not wait.
function CoReader:withLatest(go)
    if self.waiting then
        self.waiting = nil
        return go()
    end
    local s = self.syncer
    if not s or s.there or not s:worthAsking() then return go() end
    local began, token = nowSeconds(), {}
    self.waiting = token
    local function finish(play)
        if self.waiting ~= token or self.closed then return end
        self.waiting = nil
        if play then go() elseif not self.player_sheet then self:showPlayer() end
    end
    local function patience()
        return self.woke_at and began - self.woke_at < 15 and WAKE_WAIT or SYNC_WAIT
    end
    local function ask()
        s:check(function(outcome)
            if self.waiting ~= token then return end
            if outcome == "failed" and s.status == "offline" and patience() == WAKE_WAIT
                    and nowSeconds() - began < WAKE_WAIT then
                return UIManager:scheduleIn(1, ask)
            end
            finish(outcome ~= "ask")
        end)
    end
    UIManager:scheduleIn(patience(), function() finish(true) end)
    ask()
    if self.waiting == token and self.player_sheet then self.player_sheet:rebuild() end
end

-- the listener answers the question which place is right
function CoReader:chooseAbs(which)
    local playing = self:status() == "playing"
    if playing and which == "there" then self:askPlayer("pause") end
    self.syncer:choose(which)
    if playing and which == "there" then
        self:startFromPanel(function() self:startAt(self:startPlace()) end)
    elseif self.player_sheet then
        self.player_sheet:rebuild()
    end
end

function CoReader:undoAbs()
    self.syncer:undo()
    if self.player_sheet then self.player_sheet:rebuild() end
end

-- the Kindle goes to sleep, or wakes up
function CoReader:onSuspend()
    self.asleep = true
    if self.active and self.syncer then self.syncer:sendOff() end
end

function CoReader:onResume()
    self.asleep = nil
    self.woke_at = nowSeconds()
    if not self.active or not self.syncer or self.syncer.off then return end
    if self:status() ~= "playing" then self.syncer:check() end
end

------------------------------------------------------------------ sleep timer

-- The timer itself is the player's; every play and resume starts it.
function CoReader:sleepSeconds()
    return tostring((self.sleep_min or 0) * 60)
end

-- another length, until the book is closed
function CoReader:setSleep(min)
    self.sleep_min = min
    self:runPlayer("sleep", self:sleepSeconds())
end

-- seconds until the timer pauses the audio, or nil without a timer
function CoReader:sleepLeft()
    local at = tonumber((readAll(BASE .. "sleep.at") or ""):match("%d+"))
    local up = tonumber((readAll("/proc/uptime") or ""):match("^[%d%.]+"))
    if not at or not up then return nil end
    return math.max(0, at - up)
end

function CoReader:pausedByTimer()
    return readAll(BASE .. "paused_by") ~= nil
end

------------------------------------------------------------------ radios

-- Wi-Fi and Bluetooth state, as the Kindle's own daemons report it
function CoReader:refreshRadios()
    local out = self:askPlayer("radios")
    local wifi, cm, bt = out:match("wifi=(%S*) cm=(%S*) bt=(%S*)")
    self.wifi_on = wifi == "1"
    local w
    if wifi == "0" then w = _("off")
    elseif wifi == "1" and cm == "CONNECTED" then w = _("connected")
    elseif wifi == "1" then w = _("on")
    else w = "?" end
    local b
    if bt == "2" then b = _("connected")
    elseif bt == "1" then b = _("on")
    elseif bt == "0" then b = _("off")
    else b = "?" end
    local msg = T(_("Wi-Fi: %1 · BT: %2"), w, b)
    if msg ~= self.radio_text then
        self.radio_text = msg
        UIManager:broadcastEvent(Event:new("UpdateHeader"))
    end
end

function CoReader:pollRadios()
    if self.closed then return end
    self:refreshRadios()
    UIManager:scheduleIn(RADIO_POLL, function() self:pollRadios() end)
end

-- read the radios again a little after something changed them
function CoReader:refreshRadiosSoon()
    for _i, d in ipairs({ 2, 6, 12 }) do
        UIManager:scheduleIn(d, function()
            if not self.closed then self:refreshRadios() end
        end)
    end
end

------------------------------------------------------------------ headphone buttons

-- The player runs one lipc listener that writes every Bluetooth event to
-- BASE/bt; the new lines are read a few times a second.
function CoReader:startButtons()
    self:askPlayer("listen")
    local f = io.open(BASE .. "bt", "r")
    self.bt_offset = f and f:seek("end") or 0
    if f then f:close() end
    self.last_button = 0
    UIManager:scheduleIn(BUTTON_POLL, function() self:pollButtons() end)
end

function CoReader:pollButtons()
    if self.closed then return end
    local f = io.open(BASE .. "bt", "r")
    if f then
        local size = f:seek("end")
        if size < self.bt_offset then self.bt_offset = 0 end -- listener restarted
        if size > self.bt_offset then
            f:seek("set", self.bt_offset)
            local chunk = f:read(size - self.bt_offset) or ""
            -- a partial last line waits for the next read
            local last_nl = chunk:match(".*()\n")
            if last_nl then
                self.bt_offset = self.bt_offset + last_nl
                for line in chunk:sub(1, last_nl):gmatch("[^\n]+") do
                    self:onBluetoothLine(line)
                end
            end
        end
        f:close()
    end
    UIManager:scheduleIn(BUTTON_POLL, function() self:pollButtons() end)
end

function CoReader:onBluetoothLine(line)
    local code = line:match("^BTavrcpCommand%s+(%d+)")
    if code and AVRCP_PLAYPAUSE[code] then
        local now = nowSeconds()
        if now - self.last_button < BUTTON_DEBOUNCE then return end
        self.last_button = now
        self:onPlayPause()
    elseif line:find("^BTstateChanged") then
        -- the headphones are gone: the book waits, as nobody would hear it
        if not line:find("^BTstateChanged%s+2") and self:status() == "playing" then
            self:runPlayer("pause")
            notify("The headphones disconnected, so the book is paused")
        end
        self:refreshRadiosSoon()
    elseif line:find("^Connect_Result")
            or line:find("^Disconnect_Result") then
        self:refreshRadiosSoon()
    end
end

------------------------------------------------------------------ document events

-- page starts depend on font, margins and screen: forget them on any re-layout
function CoReader:resetLayout()
    self.page_start = {}
    self.page_count = nil
    self.page_words = nil
    self.marked = nil
end

function CoReader:onDocumentRerendered()
    if self.active then self:resetLayout() end
end

function CoReader:onUpdatePos()
    if self.active then self:resetLayout() end
end

-- the view drops temporary marks on every page change; the underline goes too
function CoReader:onPageUpdate(page)
    if not self.active then return end
    self:pageOpened(page or self.ui:getCurrentPage())
    self.marked = nil
    self.mark_layer:set(nil, nil)
end

function CoReader:onCloseDocument()
    self:closePlayer()
    self:onCloseConfigMenu()
    if not self.active then return end
    if self:status() == "playing" then self:heard() end
    if self.syncer then
        self.syncer:sendOff()
        self.syncer:close()
    elseif self.place then
        self:keepPlace(self.sync_state)
    end
    self.closed = true
    self:askPlayer("unlisten")
    if self.ui.crelistener then
        self.ui.crelistener:removeAdditionalHeaderContent(self.radio_header)
    end
end

function CoReader:tick()
    if self.closed or not self.ui.document then return end
    local st = self:status()
    if st ~= self.last_status then self:onPlayerStatus(st) end
    local playing = st == "playing"
    if self.follow and playing then
        local ok, err = pcall(self.step, self)
        if not ok then logger.warn("coreader: follow failed:", err) end
    end
    if playing then self:heard() end
    if self.syncer then self.syncer:tick() end
    UIManager:scheduleIn(playing and TICK_PLAYING or TICK_IDLE, function() self:tick() end)
end

------------------------------------------------------------------ player state

function CoReader:docStem()
    local file = self.ui.document and self.ui.document.file
    local name = file and file:match("([^/]+)$")
    return name and (name:gsub("%.[^%.]+$", "")) or nil
end

-- The player's status, for this book: the player's state is shared by all
-- books, and audio started from another book (playing, paused, ended or
-- failed) is nothing to this one. Stop still stops any audio.
function CoReader:status()
    local s = readAll(BASE .. "status")
    s = s and s:match("(%a+)") or "stopped"
    local book = (readAll(BASE .. "book") or ""):match("^([^\n]*)")
    if book ~= (self:docStem() or "") then return "stopped" end
    return s
end

-- the book position heard now, in seconds, or nil when nothing plays
function CoReader:audioSeconds()
    local st = self:status()
    if st ~= "playing" and st ~= "paused" then return nil end
    local start, speed = clock.parseStart(readAll(BASE .. "start"))
    if not start then return nil end
    return clock.position(start, speed or 1.0, clock.outSeconds(readAll(BASE .. "progress")),
        clock.OUTPUT_LATENCY)
end

-- the player's status changed: say why it failed, and take the mark away
-- when nothing plays any more
function CoReader:onPlayerStatus(st)
    self.last_status = st
    if st == "error" then
        local reason = (readAll(BASE .. "error") or ""):match("(%S+)")
        logger.warn("coreader: player error:", reason)
        if reason == "no_headphones" then
            self.bt_note = PLAYER_ERRORS.no_headphones
            self:showQuick(panels.HEADPHONES)
        else
            notify(PLAYER_ERRORS[reason] or PLAYER_ERRORS.ffmpeg_failed)
        end
    end
    if st ~= "playing" and st ~= "paused" then self:clearMark() end
    if st == "paused" then self:heard() end
    -- ended also comes when the next part of a long audiobook is not on the
    -- Kindle: only near its end is the book over
    local long = self.sync_state.duration
    if st == "ended" and long and self.place and long - self.place.t < 120 then self:setPlace(long, "audio") end
    if self.syncer and st ~= "playing" then self.syncer:soon() end
    -- after the sleep timer one tap goes on
    if st == "paused" and self:pausedByTimer() then self:showPlayer() end
end

------------------------------------------------------------------ book words

-- the book's word data, read once; while it is missing it is looked for again
-- on every call, so files copied in with the book open are found
function CoReader:loadWords()
    local stem = self:docStem()
    if not stem then return false end
    if self.words and self.words_stem == stem then return true end
    self.words_stem = stem
    self.words = nil
    local txt = readAll(SYNC_DIR .. stem .. ".words.txt")
    local bin = readAll(SYNC_DIR .. stem .. ".words.bin")
    if not txt or not bin then return false end
    local words = text.parseWords(txt, bin)
    if #words.times == 0 then return false end
    self.words = words
    logger.dbg("coreader: words loaded:", #words.times)
    return true
end

function CoReader:pageCount()
    local n = self.ui.document:getPageCount()
    if self.page_count ~= n then
        self.page_start = {}
        self.page_words = nil
        self.page_count = n
    end
    return n
end

-- letters of page p, normalised
function CoReader:pageLetters(p)
    local doc = self.ui.document
    local xp0 = doc:getPageXPointer(p)
    if not xp0 then return "" end
    local xp1 = p < self:pageCount() and doc:getPageXPointer(p + 1) or nil
    local ok, txt
    if xp1 then
        ok, txt = pcall(doc.getTextFromXPointers, doc, xp0, xp1, false)
    else
        ok, txt = pcall(doc.getTextFromXPointer, doc, xp0)
    end
    if not ok or type(txt) ~= "string" then return "" end
    return text.norm(txt)
end

-- where page p starts in the book string; false for a page without text we
-- know (picture, blank)
function CoReader:pageStartRaw(p)
    local cached = self.page_start[p]
    if cached ~= nil then return cached end
    local book = self.words.book
    local pages = self:pageCount()
    local letters = self:pageLetters(p)
    local found = false
    if #letters >= MIN_PROBE then
        local guess
        if self.page_start[p - 1] then
            guess = self.page_start[p - 1] + math.floor(#book / pages)
        else
            guess = math.floor(#book * (p - 1) / pages) + 1
        end
        -- a page can start with letters the book data does not have (a
        -- header, a footnote mark): try a few probes further in
        for _i, off in ipairs(PROBE_OFFSETS) do
            local probe = letters:sub(off + 1, off + PROBE_LEN)
            if #probe < MIN_PROBE then break end
            local hit = text.findNear(book, probe, guess + off)
            if hit then
                found = math.max(1, hit - off)
                break
            end
        end
    end
    self.page_start[p] = found
    return found
end

-- start of page p; a page without known text takes the next page's start
function CoReader:pageStart(p)
    local pages = self:pageCount()
    for q = p, math.min(pages, p + 5) do
        local s = self:pageStartRaw(q)
        if s then return s end
    end
    return #self.words.book + 1
end

-- the page that holds book letter c, searched from from_page
function CoReader:pageOfChar(c, from_page)
    local book_len = #self.words.book
    local pages = self:pageCount()
    local per_page = math.max(1, book_len / pages)
    local p = math.max(1, math.min(pages, from_page))
    for _i = 1, 40 do
        local s = self:pageStart(p)
        if c < s then
            if p == 1 then return 1 end
            p = math.max(1, p - math.max(1, math.floor((s - c) / per_page)))
        else
            local s2 = p < pages and self:pageStart(p + 1) or (book_len + 1)
            if c < s2 then return p end
            p = math.min(pages, p + math.max(1, math.floor((c - s2) / per_page) + 1))
        end
    end
    return nil
end

-- the words on the current page, each with its xpointers and its letters in
-- the book string; built once per page
function CoReader:currentPageWords()
    local doc = self.ui.document
    local page = self.ui:getCurrentPage()
    if self.page_words and self.page_words.page == page then return self.page_words end
    local list = { page = page }
    self.page_words = list
    local c = self:pageStartRaw(page)
    if not c then return list end
    local book = self.words.book
    local ws = doc:getPageXPointer(page)
    local first = true
    for _i = 1, MAX_PAGE_WORDS do
        if not ws then break end
        if not first then
            local nx = doc:getNextVisibleWordStart(ws)
            if not nx or nx == ws then break end
            ws = nx
        end
        first = false
        if not doc:isXPointerInCurrentPage(ws) then break end
        local we = doc:getNextVisibleWordEnd(ws)
        if not we then break end
        local w = text.norm(doc:getTextFromXPointers(ws, we) or "")
        if w ~= "" then
            -- keep the letter count honest: if the book string does not have
            -- this word here, look for it a little further on
            if #w >= 4 and book:sub(c, c + #w - 1) ~= w then
                local h = book:find(w, math.max(1, c - 10), true)
                if h and h - c < 200 then c = h end
            end
            list[#list + 1] = { ws = ws, we = we, c0 = c, c1 = c + #w - 1 }
            c = c + #w
        end
    end
    return list
end

-- index in the page word list of the word holding book letter c; a letter in
-- a gap gives the next word
local function pageWordAt(list, c)
    for i = 1, #list do
        if c <= list[i].c1 then return i end
    end
    return nil
end

------------------------------------------------------------------ marking and following

-- put the mark on the page in the current style; region is what to refresh
function CoReader:showMark(page, boxes, region)
    if self.mark_style == "underline" then
        self.mark_layer:set(page, boxes)
    else
        self.view.highlight.temp = { [page] = boxes }
    end
    UIManager:setDirty(self.dialog, MARK_STYLES[self.mark_style].refresh, region)
end

function CoReader:clearMark()
    if not self.marked then return end
    if self.mark_style == "underline" then
        self.mark_layer:set(nil, nil)
    else
        self.view.highlight.temp = {}
    end
    UIManager:setDirty(self.dialog, MARK_STYLES[self.mark_style].refresh, self.marked.box)
    self.marked = nil
end

function CoReader:setMarkStyle(style)
    self:clearMark()
    self.mark_style = style
    G_reader_settings:saveSetting("coreader_mark_style", style)
end

function CoReader:markThickness(weight) return MARK_WEIGHTS[weight] end

-- weight: "faint", "normal" or "bold". A mark on the page changes at once.
function CoReader:setMarkWeight(weight)
    if not MARK_WEIGHTS[weight] then return end
    if self.mark_style ~= "underline" then self:setMarkStyle("underline") end
    local old, new = self.mark_layer.thick, MARK_WEIGHTS[weight]
    self.mark_weight, self.mark_layer.thick = weight, new
    G_reader_settings:saveSetting("coreader_mark_weight", weight)
    if not self.marked then return end
    local box = self.marked.box:copy()
    box.h = box.h - old + math.max(old, new) -- a line that got thinner has to go as well
    self.marked.box.h = self.marked.box.h - old + new
    UIManager:setDirty(self.dialog, MARK_STYLES.underline.refresh, box)
end

-- mark the sentence that holds word k on the current page
function CoReader:markSentence(k)
    local view = self.view
    if not view or not view.highlight then return end
    -- the reader's own selection wins
    if self.ui.highlight and self.ui.highlight.selected_text then return end
    local words = self.words
    local a, b = text.sentenceOf(words.sent_end, k)
    local list = self:currentPageWords()
    if #list == 0 then return end
    local page = list.page
    if self.marked and self.marked.page == page and self.marked.a == a then return end
    local ca = words.starts[a]
    local cb = (b < #words.starts) and (words.starts[b + 1] - 1) or #words.book
    local i0 = (ca <= list[1].c0) and 1 or pageWordAt(list, ca)
    local i1
    for i = #list, 1, -1 do
        if list[i].c0 <= cb then i1 = i break end
    end
    if not i0 or not i1 or i1 < i0 then
        self:clearMark()
        return
    end
    local boxes = self.ui.document:getScreenBoxesFromPositions(list[i0].ws, list[i1].we, true)
    if not boxes or #boxes == 0 then return end
    -- What the screen has to refresh. The underline hangs below the text of its
    -- line, so without the addition the last line of a sentence stays pale.
    local box = Geom.boundingBox(boxes)
    box.h = box.h + self.mark_layer.thick
    local old = self.marked and self.marked.box
    self.marked = { page = page, a = a, box = box }
    self:showMark(page, boxes, old and box:combine(old) or box)
end

-- bring the page (and the mark) to the word being heard; returns a message
function CoReader:step()
    if not self:loadWords() then return _("No word data for this book") end
    local t = self:audioSeconds()
    if not t then
        self:clearMark()
        return _("The audiobook is not playing")
    end
    local k = text.lastAtOrBelow(self.words.times, t)
    local cur = self.ui:getCurrentPage()
    local p = self:pageOfChar(self.words.starts[k], cur)
    if not p then
        logger.warn("coreader: no page for word", k, "at", t)
        return _("Cannot find the place in the book")
    end
    if p ~= cur then
        self.marked = nil
        self.ui:handleEvent(Event:new("GotoPage", p))
        if self.mark_style ~= "off" then
            UIManager:nextTick(function() self:markSentence(k) end)
        end
        return T(_("Page %1 → %2"), cur, p)
    end
    if self.mark_style ~= "off" then self:markSentence(k) end
    return T(_("In sync (page %1)"), cur)
end

------------------------------------------------------------------ playing

-- the time at which the current page starts being read
function CoReader:timeForCurrentPage()
    if not self:loadWords() then return 0 end
    local s = self:pageStart(self.ui:getCurrentPage())
    if s > #self.words.book then return 0 end
    return self.words.times[text.lastAtOrBelow(self.words.starts, s)] or 0
end

function CoReader:audioSettingKey()
    return "coreader_audio_" .. (self:docStem() or "")
end

-- the audiobook for this book: the path set in the menu, or the audio file
-- named like the book anywhere on the Kindle (searched once per document)
function CoReader:audioFile()
    local set = G_reader_settings:readSetting(self:audioSettingKey())
        or G_reader_settings:readSetting("aloudsync_audio_" .. (self:docStem() or ""))
    if set and isFile(set) then return set end
    if self.audio_path and isFile(self.audio_path) then return self.audio_path end
    local found = self:askPlayer("findaudio", self:docStem() or ""):match("^([^\n]+)")
    if found and isFile(found) then
        self.audio_path = found
        return found
    end
    return nil
end

-- keep: leave the running sleep timer as it is (skipping, speed)
function CoReader:startAt(seconds, keep)
    local audio = self:audioFile()
    if not audio then
        return _("No audiobook named like this book: set its path in the menu")
    end
    -- keep the fraction: a page starts mid-second, and a floored start would
    -- belong to the page before
    local t = math.max(0, seconds or 0)
    self:runPlayer("play", audio, string.format("%.2f", t), string.format("%.2f", self.speed),
        self:docStem() or "", self:sleepSeconds(), keep or "new")
    local msg = T(_("Playing from %1"), text.clock(t))
    if not self:loadWords() then
        msg = msg .. ". " .. _("No word data for this book: the page will not follow")
    end
    return msg
end

function CoReader:onPlayPause()
    local st = self:status()
    if st == "playing" then
        self:runPlayer("pause")
        return _("Paused")
    elseif st == "paused" then
        -- after a pause the listener takes the thread again at the start of
        -- the sentence that was being heard (play also brings back
        -- headphones the Kindle dropped during the pause)
        local t = self:audioSeconds()
        if self.syncer or self:sentenceStartTime(t) then return self:playOn() end
        -- without word data the paused stream goes on, unless the headphones
        -- were dropped: the stopped stream cannot follow them back
        if self:askPlayer("headphones"):match("^connected") then
            self:runPlayer("resume", self:sleepSeconds())
            return _("Playing")
        end
        return self:startAt(t or self:timeForCurrentPage())
    end
    return self:playOn()
end

-- play from the latest place; the message is the player's, or empty while
-- Audiobookshelf is asked
function CoReader:playOn()
    local msg
    self:withLatest(function() msg = self:startAt(self:startPlace()) end)
    return msg or "Checking Audiobookshelf…"
end

function CoReader:stop()
    self:runPlayer("stop")
    self:clearMark()
    return _("Stopped")
end

function CoReader:seekBy(delta)
    local t = self:audioSeconds()
    if not t then return _("The audiobook is not playing") end
    return self:startAt(t + delta, "keep")
end

function CoReader:setSpeed(v)
    self.speed = v
    G_reader_settings:saveSetting("coreader_speed", v)
    local t = self:audioSeconds()
    -- a paused book stays paused: the next play uses the new speed
    if t and self:status() == "playing" then return self:startAt(t, "keep") end
    return string.format("%.2f×", v)
end

-- start the audio at the word the reader selected on the page
function CoReader:playSelectedWord()
    local sel = self.ui.highlight and self.ui.highlight.selected_text
    if not sel or type(sel.pos0) ~= "string" then return _("Select a word first") end
    if not self:loadWords() then return _("No word data for this book") end
    local list = self:currentPageWords()
    local doc = self.ui.document
    local k
    for i = 1, #list do
        -- the selected word is the last page word that starts at or before it
        local cmp = doc:compareXPointers(list[i].ws, sel.pos0)
        if cmp == nil or cmp < 0 then break end
        k = text.lastAtOrBelow(self.words.starts, list[i].c0)
    end
    if not k then return _("Cannot find this word in the book data") end
    return self:startAt(self:timeOfWord(k))
end

-- holding one word opens the dictionary: from there, too
function CoReader:onDictButtonsReady(popup, buttons)
    local sel = self.ui.highlight and self.ui.highlight.selected_text
    if not self.active or popup.is_wiki or not sel or type(sel.pos0) ~= "string" or not self:hasAudio() then return end
    table.insert(buttons, 1, { {
        id = "coreader_play",
        text = _("Play from here"),
        callback = function()
            local msg = self:playSelectedWord()
            popup:onClose()
            if msg then notify(msg) end
        end,
    } })
end

-- where to start the audio for word k: a little before it, so that the
-- word's beginning is heard
function CoReader:timeOfWord(k)
    return self.words.times[k] - WORD_LEAD_IN
end

-- where to start the audio for the sentence heard at book second t; nil
-- without a position or word data
function CoReader:sentenceStartTime(t)
    if not t or not self:loadWords() then return nil end
    -- sentenceOf looks back at most 120 words: a longer sentence starts there
    local first = text.sentenceOf(self.words.sent_end, text.lastAtOrBelow(self.words.times, t))
    return self:timeOfWord(first)
end

------------------------------------------------------------------ gestures and menu

function CoReader:onDispatcherRegisterActions()
    local Dispatcher = require("dispatcher")
    local actions = {
        { "toggle", "CoReaderToggle", _("Audiobook: play/pause") },
        { "forward", "CoReaderForward", _("Audiobook: forward 30 seconds") },
        { "back", "CoReaderBack", _("Audiobook: back 30 seconds") },
        { "word", "CoReaderWord", _("Audiobook: play from the selected word") },
    }
    for _i, a in ipairs(actions) do
        Dispatcher:registerAction("coreader_" .. a[1], {
            category = "none", event = a[2], title = a[3], reader = true,
        })
    end
end

function CoReader:onCoReaderToggle()
    if self.active then notify(self:onPlayPause()) end
    return true
end

function CoReader:onCoReaderForward()
    if self.active then notify(self:seekBy(SEEK_STEP)) end
    return true
end

function CoReader:onCoReaderBack()
    if self.active then notify(self:seekBy(-SEEK_STEP)) end
    return true
end

function CoReader:onCoReaderWord()
    if self.active then notify(self:playSelectedWord()) end
    return true
end

function CoReader:toggleSetting(field, key, after)
    return {
        checked_func = function() return self[field] end,
        callback = function()
            self[field] = not self[field]
            G_reader_settings:saveSetting(key, self[field])
            if after then after() end
        end,
    }
end

local function withText(item, label)
    item.text = label
    return item
end

function CoReader:showAudioPathDialog()
    local dlg
    dlg = InputDialog:new{
        title = _("Audiobook path"),
        input = self:audioFile() or "/mnt/us/audiobooks/",
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function() UIManager:close(dlg) end,
            },
            {
                text = _("Save"),
                is_enter_default = true,
                callback = function()
                    G_reader_settings:saveSetting(self:audioSettingKey(), dlg:getInputText())
                    UIManager:close(dlg)
                    notify(_("Saved"))
                end,
            },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function CoReader:absMenu()
    local s = self.syncer
    if not s then
        return {
            { text = "Sign in…", callback = function() self:showSignIn() end },
            {
                text = "What is this?",
                keep_menu_open = true,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = "Immersive Reader can keep your place the same here and on your Audiobookshelf server, "
                            .. "and so on your phone.\n\n"
                            .. "Sign in with the name and password you use there. They are not kept: Immersive Reader makes "
                            .. "a key of its own and keeps that on the Kindle, in\n" .. ABS_CONF .. "\n\n"
                            .. "To take it back, delete the key \"Immersive Reader\" in Audiobookshelf under Settings, API Keys.",
                    })
                end,
            },
        }
    end
    local items = {
        { text = panels.syncText(self, text.clock) or "", enabled = false },
        {
            text = "Keep the place in step",
            checked_func = function() return not s.off end,
            callback = function()
                s.off = not s.off
                G_reader_settings:saveSetting("coreader_abs_off", s.off)
                if not s.off then s:check() end
            end,
        },
        {
            text = "Look now",
            enabled_func = function() return not s.off end,
            callback = function() s:check(function() notify(panels.syncText(self, text.clock) or "") end) end,
        },
        {
            text = s.state.item and "Book: " .. (s.state.title or "?") or "Find the book",
            callback = function() self:chooseBook() end,
        },
        { text = "Sign in again…", callback = function() self:showSignIn() end },
    }
    return items
end

-- pick this book from what the server has
function CoReader:chooseBook()
    local s = self.syncer
    local function show()
        if self.closed then return end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dlg
        local buttons = {}
        for _i, b in ipairs(s.books or {}) do
            buttons[#buttons + 1] = { {
                text = string.format("%s%s (%s)", b.title, b.author and ", " .. b.author or "", text.clock(b.duration)),
                callback = function()
                    UIManager:close(dlg)
                    s:linkTo(b)
                end,
            } }
        end
        dlg = ButtonDialog:new{
            title = #buttons > 0 and "Which of these is this book?"
                or "Nothing with this title on the server.\nLooked for: " .. table.concat(sync.queries(s.titles), " / "),
            buttons = #buttons > 0 and buttons or { { { text = "OK", callback = function() UIManager:close(dlg) end } } },
        }
        UIManager:show(dlg)
    end
    s:unlink()
    s:link(function(outcome)
        if s.state.item then notify("Linked to " .. (s.state.title or "?"))
        elseif s.status == "unlinked" then show()
        else notify(panels.syncText(self, text.clock) or outcome) end
    end)
end

function CoReader:addToMainMenu(menu_items)
    local speed_items = {}
    for _i, v in ipairs(SPEEDS) do
        speed_items[#speed_items + 1] = {
            text = string.format("%.2f×", v),
            checked_func = function() return math.abs(self.speed - v) < 0.001 end,
            callback = function() notify(self:setSpeed(v)) end,
        }
    end
    local mark_items = {}
    for _i, m in ipairs({ { "underline", _("Underline") }, { "grey", _("Grey background") }, { "off", _("Off") } }) do
        mark_items[#mark_items + 1] = {
            text = m[2],
            checked_func = function() return self.mark_style == m[1] end,
            callback = function() self:setMarkStyle(m[1]) end,
        }
    end
    menu_items.coreader = {
        text = _("Audiobook (Immersive Reader)"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = "Player",
                callback = function() self:showPlayer() end,
            },
            {
                text = "Audiobookshelf",
                sub_item_table_func = function() return self:absMenu() end,
            },
            {
                text = _("Play / pause"),
                callback = function() notify(self:onPlayPause()) end,
            },
            {
                text = _("Stop"),
                callback = function() notify(self:stop()) end,
            },
            {
                text = _("Back 30 seconds"),
                callback = function() notify(self:seekBy(-SEEK_STEP)) end,
            },
            {
                text = _("Forward 30 seconds"),
                callback = function() notify(self:seekBy(SEEK_STEP)) end,
            },
            {
                text = _("Speed (voice pitch kept)"),
                sub_item_table = speed_items,
            },
            withText(self:toggleSetting("follow", "coreader_follow", function()
                if not self.follow then self:clearMark() end
            end), _("Follow the text")),
            {
                text = _("Mark the sentence being read"),
                sub_item_table = mark_items,
            },
            {
                -- KOReader's own Wi-Fi switch takes Bluetooth down with it
                text = _("Wi-Fi (Bluetooth stays on)"),
                checked_func = function() return self.wifi_on end,
                callback = function()
                    self:runPlayer(self.wifi_on and "wifioff" or "wifion")
                    self.wifi_on = not self.wifi_on
                    self:refreshRadiosSoon()
                end,
            },
            withText(self:toggleSetting("show_radios", "coreader_show_radios", function()
                UIManager:broadcastEvent(Event:new("UpdateHeader"))
            end), _("Show Wi-Fi and Bluetooth in the top status bar")),
            {
                text = _("Audiobook path"),
                keep_menu_open = true,
                callback = function() self:showAudioPathDialog() end,
            },
        },
    }
end

return CoReader
