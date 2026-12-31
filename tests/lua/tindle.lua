-- The parts from Tindle OS that count or remember something: the month's facts, the bookcase's order, the sleeping
-- screen's settings, and the days listened on the phone. How they look is tested by hand in KOReader.
package.path = "plugin/immersive.koplugin/?.lua;plugin/coreader.koplugin/?.lua;" .. package.path
local count, failed = 0, 0
local function check(name, ok, got)
    count = count + 1
    if not ok then failed = failed + 1; print("FAIL " .. name .. (got ~= nil and ": " .. tostring(got) or "")) end
end
local tmp = os.tmpname(); os.remove(tmp); os.execute("mkdir -p '" .. tmp .. "/coreader' /tmp/coreader")

local settings, jobs, clock = {}, {}, 1000
_G.G_reader_settings = {
    readSetting = function(_, k) return settings[k] end, saveSetting = function(_, k, v) settings[k] = v end,
    delSetting = function(_, k) settings[k] = nil end, isTrue = function(_, k) return settings[k] == true end,
}
local store = {}
local read = {}
local stubs = {
    ["datastorage"] = { getSettingsDir = function() return tmp end, getDataDir = function() return tmp end },
    ["device"] = { screen = { getWidth = function() return 1236 end, getHeight = function() return 1648 end, scaleBySize = function(_, n) return n * 1.875 end }, isKindle = function() return true end },
    ["libs/libkoreader-lfs"] = { attributes = function() return nil end, mkdir = function() end },
    ["luasettings"] = { open = function() return { readSetting = function(_, k) return store[k] end, saveSetting = function(_, k, v) store[k] = v end, flush = function() end } end },
    ["ui/uimanager"] = { scheduleIn = function(_, s, f) jobs[#jobs + 1] = { clock + s, f } end },
    ["ui/time"] = { now = function() return clock end, to_s = function(t) return t end },
    ["ffi/blitbuffer"] = {}, ["folyux_ui"] = {}, ["tindle_canvas"] = { face = function() end }, ["tindle_head"] = {}, ["tindle_valley"] = {}, ["tindle_scene"] = { px = function(n) return n end },
    ["ui/widget/textwidget"] = {}, ["folyux_covers"] = {}, ["immersive_listen"] = {}, ["folyux_worker"] = { add = function(name) _G.worked = name end },
    ["ffi/sha2"] = { md5 = function() return ("0"):rep(32) end },
    ["folyux_index"] = { title = function(b) return b.title end },
    ["folyux_stats"] = { month = function() return read, 12 end, short = function() return { today = 1800 } end, MONTHS = {} },
    ["coreader_server"] = { conf = function() return "http://x", "k" end },
    ["rapidjson"] = { decode = function(s) return loadstring("return " .. s)() end },
}
for name, mod in pairs(stubs) do package.loaded[name] = mod end

------------------------------------------------------------------ the days of the phone
local Heard = require("coreader_heard")
local days = Heard.read{ days = { ["2026-12-31"] = 1987.4, ["2026-12-30"] = "60", ["bad"] = 5, ["2026-12-29"] = 0 }, today = 3 }
check("days of the server", days["2026-12-31"] == 1987 and days["2026-12-30"] == 60 and days.bad == nil and days["2026-12-29"] == nil)
check("no nonsense", Heard.read(nil) == nil and Heard.read{ days = 3 } == nil and next(Heard.days()) == nil)
local real, asked, answer = os.execute, 0, nil
os.execute = function(cmd)
    asked = asked + 1
    check("asks for the listening days", cmd:find("get /api/me/listening-stats", 1, true) ~= nil, cmd)
    local out = cmd:match("'(/tmp/coreader/heard[^']*)'")
    if answer then local f = io.open(out, "w"); f:write(answer); f:close() end
end
local function run(seconds)
    local stop = clock + seconds
    while jobs[1] do
        table.sort(jobs, function(a, b) return a[1] < b[1] end)
        if jobs[1][1] > stop then break end
        local job = table.remove(jobs, 1)
        clock = math.max(clock, job[1]); job[2]()
    end
    clock = stop
end
local changed = 0
answer = 'ok\n{ days = { ["2026-12-31"] = 1987 } }'
Heard.look(function() changed = changed + 1 end); run(5)
check("kept, and shown", Heard.days()["2026-12-31"] == 1987 and changed == 1)
Heard.look(function() changed = changed + 1 end); run(5)
check("not asked twice", asked == 1, asked)
run(700); Heard.look(function() changed = changed + 1 end); run(5)
check("nothing new, nothing drawn", asked == 2 and changed == 1)
run(700); answer = "offline\n"; Heard.look(function() changed = changed + 1 end); run(5)
check("offline: the old days stay", Heard.days()["2026-12-31"] == 1987 and changed == 1)
os.execute = real

------------------------------------------------------------------ the month
local Month = require("tindle_month")
local now = os.date("*t")
read = { [1] = 600 }
store.days = { [("%04d-%02d-01"):format(now.year, now.month)] = 1200, [("%04d-%02d-02"):format(now.year, now.month)] = 1800 }
local f = Month.facts(0)
check("read and listened count together", f.minutes[1] == 30 and f.minutes[2] == 30 and f.total == 3600 and f.active == 2, f.total)
check("today is known", f.today == now.day and f.month == now.month and f.minutes[f.days] ~= nil and f.minutes[f.days + 1] == nil)
local old = Month.facts(1)
check("a month before", old.today == nil and old.month == (now.month + 10) % 12 + 1 and old.lead >= 0 and old.lead < 7)

------------------------------------------------------------------ the bookcase
local Shelves = require("tindle_shelves")
check("short titles", Shelves.short("Of Empires and Dust (The Bound and The Broken Book 4)") == "Of Empires and Dust" and Shelves.short("Dune: Deluxe") == "Dune"
    and Shelves.short("(1984)") == "(1984)" and Shelves.short("Emma [2025]") == "Emma")
local books, last = {}, {}
for i = 1, 60 do
    books[i] = { file = "f" .. i, title = "Book number " .. i, size = 500000, status = i % 10 == 0 and "reading" or i % 7 == 0 and "complete" or nil }
    last["f" .. i] = i
end
local planks = Shelves.layout(books, 1138, "some", last)
local seen, wide, n = {}, true, 0
for _, p in ipairs(planks) do for _, t in ipairs(p.things) do
    n = n + 1; seen[t.item.file] = (seen[t.item.file] or 0) + 1
    if t.x + t.w > 1138 then wide = false end
end end
local once = true
for i = 1, 60 do once = once and seen["f" .. i] == 1 end
check("every book stands somewhere, once", n == 60 and once, n)
check("none sticks out", wide)
check("the four read last are in front", #planks[1].things == 4 and planks[1].things[1].item.file == "f60" and planks[1].things[4].item.file == "f30" and planks[1].label == "Reading now", planks[1].things[1].item.file)
check("the order given is kept on the shelves", planks[2].things[1].item.file == "f1" and planks[2].things[1].kind == "spine" and planks[2].label == "On the shelves")
check("all in front", Shelves.layout({ books[1], books[2] }, 1138, "all", last)[1].things[2].kind == "front")
check("no books, no planks", #Shelves.layout({}, 1138, "some", last) == 0)

------------------------------------------------------------------ the first page: which book stands where
do
    local function book(n, status, extra) local b = { file = n, title = n, status = status, percent = status and 0.4 }; for k, v in pairs(extra or {}) do b[k] = v end return b end
    local all = { book("Now", "reading"), book("Other", "reading"), book("New A"), book("New B"), book("Done", "complete"), book("Held", "abandoned"), book("Queued") }
    local Index = package.loaded.folyux_index
    Index.load = function() return all end
    Index.nextBooks = function() return { all[7] } end
    Index.list = function() return all end
    Index.state = function(b) return b.status == "complete" and "finished" or b.status == "abandoned" and "hold" or b.status and "reading" or "unread" end
    local Case = require("tindle_library")
    local window = { recent = function() return { { file = "Now", title = "Now", percent = 0.4 }, { file = "Gone.mobi", title = "Elsewhere", percent = 0.1 }, { file = "Other", title = "Other", percent = 0.4 }, { file = "Done", title = "Done", finished = true } } end }
    local current, sections = Case.new(window):books()
    local said, seen = {}, {}
    for _, s in ipairs(sections) do
        local names = {}
        for _, b in ipairs(s.items) do names[#names + 1] = b.title; seen[b.title] = (seen[b.title] or 0) + 1 end
        said[s.label] = table.concat(names, ",")
    end
    check("the book read last is the large one, and only there", current.file == "Now" and seen.Now == nil)
    check("the others being read, also from outside the library's folders", said["Also reading"] == "Elsewhere,Other", said["Also reading"])
    check("read next, to read, on hold, finished", said["Read next"] == "Queued" and said["To read"] == "New A,New B" and said["On hold"] == "Held" and said["Finished"] == "Done", said["To read"])
    local twice = false
    for _, n in pairs(seen) do twice = twice or n > 1 end
    check("nobody stands twice", not twice)
end

------------------------------------------------------------------ the sleeping screen
local Sleep = require("tindle_sleep")
settings.screensaver_type, settings.screensaver_show_message, settings.screensaver_document_cover = "readingprogress", true, nil
Sleep.set("month")
check("the month is shown", settings.screensaver_type == "document_cover" and settings.screensaver_document_cover:match("asleep%.png$") and settings.screensaver_show_message == false and _G.worked == "asleep")
Sleep.set("cover")
check("the cover is shown", settings.screensaver_type == "cover")
Sleep.set("koreader")
check("and what was there comes back", settings.screensaver_type == "readingprogress" and settings.screensaver_show_message == true and settings.screensaver_document_cover == nil, settings.screensaver_type)
check("said in words", Sleep.text() == "As set in KOReader")

os.execute("rm -rf '" .. tmp .. "' /tmp/coreader/heard.*")
print(string.format("tindle: %d checks, %d failed", count, failed))
os.exit(failed == 0 and 0 or 1)
