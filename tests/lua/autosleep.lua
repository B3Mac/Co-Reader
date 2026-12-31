-- KOReader's sleep timer while the Kindle may not sleep: coreader_autosleep.lua against a clock and a
-- task queue that work as KOReader's do, and a timer with the same fault.
-- Run from the repository root: luajit tests/lua/autosleep.lua [autosuspend.koplugin/main.lua of a KOReader]
package.path = "plugin/coreader.koplugin/?.lua;" .. package.path

local failures, count = 0, 0
local function check(name, cond, detail)
    count = count + 1
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL " .. name .. (detail and (": " .. tostring(detail)) or "") .. "\n")
    end
end

------------------------------------------------------------------ KOReader's clock and queue
local clock, queue, asked, resets
local UIManager = { event_hook = { registerWidget = function() end } }
function UIManager:getElapsedTimeSinceBoot() return clock end
function UIManager:scheduleIn(s, f)
    assert(f, "no task")
    queue[#queue + 1] = { at = clock + s, f = f }
end
function UIManager:unschedule(f)
    for i = #queue, 1, -1 do if queue[i].f == f then table.remove(queue, i) end end
end
function UIManager:suspend() asked = asked + 1 end    -- the Kindle refuses: the audio plays
function UIManager:poweroff_action() end
function UIManager:preventStandby() end
function UIManager:allowStandby() end

-- Lets so many seconds pass. False if the tasks of one moment never come to an end.
local function pass(seconds)
    local to = clock + seconds
    while true do
        table.sort(queue, function(a, b) return a.at < b.at end)
        if not queue[1] or queue[1].at > to then break end
        clock = math.max(clock, queue[1].at)
        local n = 0
        while queue[1] and queue[1].at <= clock do
            table.remove(queue, 1).f()
            table.sort(queue, function(a, b) return a.at < b.at end)
            n = n + 1
            if n > 1000 then return false end
        end
    end
    clock = to
    return true
end

package.loaded["ui/uimanager"] = UIManager
package.loaded["ui/time"] = { to_number = function(t) return t end, s = function(t) return t end, format_time = tostring }

------------------------------------------------------------------ the timer
local Timer = {}
Timer.__index = Timer
function Timer:_schedule_kindle()
    local next_reset = 240 - (clock - self.last_t1_reset_time)
    if self.auto_suspend_timeout_seconds - (clock - self.last_action_time) > 0 and next_reset <= 0 then
        resets = resets + 1
        self.last_t1_reset_time = clock
        UIManager:scheduleIn(240, self.kindle_task)
    else
        UIManager:scheduleIn(next_reset, self.kindle_task)      -- the fault: this can be in the past
    end
end

local function made_up()
    local t = setmetatable({ auto_suspend_timeout_seconds = 900, last_action_time = clock, last_t1_reset_time = 0 }, Timer)
    t.kindle_task = function() t:_schedule_kindle() end
    UIManager:scheduleIn(900, function() UIManager:suspend() end)
    t:_schedule_kindle()
    return t
end

-- the plugin of a real KOReader, if one was given
local function real(path)
    local class = {}
    function class:extend(o) o.__index = o; return setmetatable(o, { __index = self }) end
    for name, m in pairs{
        ["device"] = {
            canSuspend = function() return true end, canStandby = function() return false end, isKindle = function() return true end,
            canPowerOff = function() return false end, hasAuxBattery = function() return false end,
            getPowerDevice = function()
                return { isCharging = function() return false end, isCharged = function() return false end,
                    resetT1Timeout = function() resets = resets + 1 end }
            end,
        },
        ["optmath"] = {}, ["ui/network/manager"] = {}, ["pluginshare"] = {}, ["datetime"] = {},
        ["ui/widget/container/widgetcontainer"] = class, ["logger"] = { dbg = function() end },
        ["gettext"] = setmetatable({}, { __call = function(_, s) return s end }), ["ffi/util"] = { template = function(s) return s end },
    } do package.loaded[name] = m end
    _G.G_reader_settings = { readSetting = function(_, _k, default) return default end }
    local plugin = assert(loadfile(path))()
    return function()
        local t = setmetatable({}, { __index = plugin })
        t:init()
        return t
    end
end

local function fresh(make)
    clock, queue, asked, resets = 5000, {}, 0, 0
    return make()
end

local autosleep = require("coreader_autosleep")
local kinds = { { "made up", made_up } }
if arg[1] then kinds[2] = { "real", real(arg[1]) } end
for _, kind in ipairs(kinds) do
    local name, make = kind[1] .. ": ", kind[2]
    fresh(make)
    local frozen = not pass(3600)
    if kind[1] == "made up" then check("the fault is there without the guard", frozen) end
    print(name .. (frozen and "freezes" or "does not freeze") .. " without the guard, " .. (clock - 5000) .. " s after the last touch")

    local t = fresh(make)
    check(name .. "guarded", autosleep.guard{ autosuspend = t })
    local before = t._schedule_kindle
    check(name .. "once only", autosleep.guard{ autosuspend = t } and t._schedule_kindle == before)
    check(name .. "15 minutes without a touch, and hours more", pass(4 * 3600))
    check(name .. "KOReader still asks the Kindle to sleep", asked == 1, asked)
    check(name .. "and keeps it awake until then", resets >= 2 and resets <= 5, resets)
    check(name .. "one look waits, not many", #queue == 1, #queue)

    -- a touch: all as before, and the same again after the next quarter of an hour
    t.last_action_time = clock
    local kept = resets
    check(name .. "touched again", pass(890) and resets > kept, resets - kept)
    check(name .. "left alone again", pass(3600))
end

check("no timer", autosleep.guard{} == false and autosleep.guard(nil) == false)
check("a KOReader without that part of the timer", autosleep.guard{ autosuspend = {} } == false)
local off = { auto_suspend_timeout_seconds = -1, last_action_time = 0, kindle_task = print, _schedule_kindle = function() _G.passed_on = true end }
autosleep.guard{ autosuspend = off }
off:_schedule_kindle()
check("switched off: left to KOReader", _G.passed_on)

print(string.format("autosleep: %d checks, %d failed", count, failures))
os.exit(failures == 0 and 0 or 1)
