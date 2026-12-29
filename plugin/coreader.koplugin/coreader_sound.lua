-- What needs no open book: the player script's commands, volume, equalizer and
-- Bluetooth. The plugin takes these functions as its own; a screen outside of a
-- book makes an object of them with new().

local UIManager = require("ui/uimanager")
local time = require("ui/time")

local BASE = "/tmp/coreader/"   -- the player's state, see coreader_player.sh

local Sound = {}
Sound.__index = Sound

-- a book that is to play as soon as it is open
Sound.play_next = nil

local function shq(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function nowSeconds()
    return time.to_s(time.now())
end

-- dir: the plugin's folder
function Sound.new(dir)
    return setmetatable({ player = dir .. "/coreader_player.sh" }, Sound)
end

-- whether anything plays, whatever the book
function Sound:status()
    local f = io.open(BASE .. "status", "r")
    local s = f and f:read("*l")
    if f then f:close() end
    return s and s:match("(%a+)") or "stopped"
end

function Sound:refreshRadiosSoon() end

-- the shell command line for a player command, every argument quoted
function Sound:playerCommand(...)
    local args = { "sh", shq(self.player) }
    for _i, a in ipairs({ ... }) do args[#args + 1] = shq(a) end
    return table.concat(args, " ")
end

-- run a player command in the background
function Sound:runPlayer(...)
    os.execute(self:playerCommand(...) .. " >/dev/null 2>&1 &")
end

-- run a player command and return what it prints
function Sound:askPlayer(...)
    local f = io.popen(self:playerCommand(...) .. " 2>/dev/null")
    if not f then return "" end
    local out = f:read("*a") or ""
    f:close()
    return out
end

-- Volume and equalizer ("volume", "eq"): written straight to where the player
-- reads them, so that a slider is heard as it moves, and kept over a restart
-- once the finger has rested.
function Sound:setSound(name, value)
    local f = io.open(BASE .. name .. ".new", "w")
    if not f then return end
    f:write(value, "\n")
    f:close()
    os.rename(BASE .. name .. ".new", BASE .. name)
    self.keep_sound = self.keep_sound or function() self:runPlayer("keep") end
    UIManager:unschedule(self.keep_sound)
    UIManager:scheduleIn(2, self.keep_sound)
end

------------------------------------------------------------------ the headphones

local BT_SCAN = 15               -- seconds of looking for new headphones
local BT_PATIENCE = 30           -- seconds until "Connecting…" is given up
local BT_POLL = 2                -- seconds between reads of the devices while the tab is open
local BT_SHOWN = 4               -- that many devices of a kind

-- what Bluetooth knows: { on, paired = { { addr, name, connected } }, found = the same }
function Sound:btRead()
    local out = self:askPlayer("btlist")
    local bt = { on = out:match("state [12]") ~= nil, paired = {}, found = {}, raw = out }
    for kind, addr, conn, name in out:gmatch("(%a+) (%x%x:%S+) (%S+) ([^\n]+)") do
        local list = bt[kind]
        if list and #list < BT_SHOWN and (kind == "paired" or name ~= "?") then
            list[#list + 1] = { addr = addr, name = name, connected = conn == "connected", new = kind == "found" }
        end
    end
    local busy = self.bt_busy
    if busy and (nowSeconds() > busy.till or busy.done(bt)) then self.bt_busy = nil end
    if self.bt_note and out:match("state 2") then self.bt_note = nil end
    self.bt_shown = out
    return bt
end

function Sound:btScanning()
    return self.bt_scan_till ~= nil and nowSeconds() < self.bt_scan_till
end

-- what shows the devices and is drawn again when they change: { rebuild = f }, or nil
function Sound:btSheet() return nil end

function Sound:btShow()
    local sheet = self:btSheet()
    if sheet then sheet:rebuild() end
end

-- while the tab is open it follows what happens
function Sound:btWatch()
    local token = {}
    self.bt_watch = token
    local was_busy, was_scanning = self.bt_busy, self:btScanning()
    local function look()
        if self.bt_watch ~= token or not self:btSheet() then return end
        local before = self.bt_shown
        self:btRead()
        if self.bt_shown ~= before or self.bt_busy ~= was_busy or self:btScanning() ~= was_scanning then
            was_busy, was_scanning = self.bt_busy, self:btScanning()
            self:btShow()
        end
        UIManager:scheduleIn(BT_POLL, look)
    end
    UIManager:scheduleIn(BT_POLL, look)
end

-- something was asked for: say so until done(bt) or patience runs out
function Sound:btWait(addr, words, done)
    self.bt_busy = { addr = addr, text = words, done = done, till = nowSeconds() + BT_PATIENCE }
    self:btShow()
    self:btWatch()
end

local function btDevice(bt, addr)
    for _i, d in ipairs(bt.paired) do if d.addr == addr then return d end end
end

function Sound:btSwitch(on)
    if not on and self:status() == "playing" then self:askPlayer("pause") end
    self.bt_note, self.bt_scan_till = nil, nil
    self:runPlayer(on and "bton" or "btoff")
    self:btWait(nil, on and "Switching on…" or "Switching off…", function(bt) return bt.on == on end)
    self:refreshRadiosSoon()
end

function Sound:btTap(d)
    if self.bt_busy then return end
    self.bt_scan_till = nil
    if d.new then
        self:runPlayer("btpair", d.addr)
        self:btWait(d.addr, "Pairing…", function(bt) return (btDevice(bt, d.addr) or {}).connected end)
    elseif d.connected then
        if self:status() == "playing" then self:askPlayer("pause") end
        self:runPlayer("btdisconnect", d.addr)
        self:btWait(d.addr, "Disconnecting…", function(bt) return not (btDevice(bt, d.addr) or {}).connected end)
    else
        self:runPlayer("btconnect", d.addr)
        self:btWait(d.addr, "Connecting…", function(bt) return (btDevice(bt, d.addr) or {}).connected end)
    end
    self:refreshRadiosSoon()
end

function Sound:btScan()
    if self:btScanning() then return end
    self:runPlayer("btscan", "1")
    self.bt_scan_till = nowSeconds() + BT_SCAN
    self:btShow()
    self:btWatch()
end

return Sound
