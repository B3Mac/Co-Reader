-- coreader_ahead.lua: the places of closed books, for the home screen. The server is made up here.
package.path = "plugin/coreader.koplugin/?.lua;plugin/immersive.koplugin/?.lua;" .. package.path
local count, failed = 0, 0
local function check(name, ok, got)
    count = count + 1
    if not ok then failed = failed + 1; print("FAIL " .. name .. (got ~= nil and ": " .. tostring(got) or "")) end
end

local root = os.tmpname(); os.remove(root)
os.execute("mkdir -p '" .. root .. "/coreader' /tmp/coreader")
local DIR = root .. "/coreader/"
local clock, jobs, asked = 1000, {}, {}
local places, answer = {}, nil
_G.G_reader_settings = { isTrue = function() return false end }
local stubs = {
    ["datastorage"] = { getSettingsDir = function() return root end },
    ["luasettings"] = { open = function(_, path)
        return { readSetting = function() return places[path] end, saveSetting = function(_, _k, v) places[path] = v end, flush = function() end }
    end },
    ["ui/uimanager"] = { scheduleIn = function(_, s, f) jobs[#jobs + 1] = { clock + s, f } end },
    ["ui/time"] = { now = function() return clock end, to_s = function(t) return t end },
    ["rapidjson"] = { decode = function(s) return { currentTime = tonumber(s) } end },
    ["coreader_server"] = { conf = function() return "http://x", "k" end },
    ["libs/libkoreader-lfs"] = { attributes = function(p) local f = io.open(p); if f then f:close() return "file" end end },
}
for name, mod in pairs(stubs) do package.loaded[name] = mod end
-- the script's part: answers with what answer() gives
local real = os.execute
os.execute = function(cmd)
    if not cmd:find("coreader_abs.sh", 1, true) then return real(cmd) end
    local args = {}
    for a in cmd:match("coreader_abs%.sh' (.*) >/dev/null"):gmatch("'([^']*)'") do args[#args + 1] = a end
    asked[#asked + 1] = table.concat(args, " ", 1, #args - 1)
    local text = answer(args)
    if text then local f = io.open(args[#args], "w"); f:write(text); f:close() end
end
local function run(seconds)
    local stop = clock + seconds
    while true do
        table.sort(jobs, function(a, b) return a[1] < b[1] end)
        if not jobs[1] or jobs[1][1] > stop then break end
        local job = table.remove(jobs, 1)
        clock = math.max(clock, job[1])
        job[2]()
    end
    clock = stop
end

local A = require("coreader_ahead")
local function u32(n) return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256) end
local f = io.open(DIR .. "Book.words.bin", "wb")
for i = 0, 999 do f:write(u32(i * 100000)) end   -- a word every 100 seconds
f:close()
local file, place = "/mnt/us/Books/Book.epub", DIR .. "Book.place.lua"
check("share of the book", A.share(file, 49950) == 0.5, A.share(file, 49950))
check("at its ends", A.share(file, 0) == 0.001 and A.share(file, 1e6) == 1)
check("no timing file", A.share("/x/Other.epub", 5) == nil)

local shown = 0
local function changed() shown = shown + 1 end
local function kindle(base, here) places[place] = { item = "i1", duration = 100000, base = base, here = here, from = "page" }; A.state, A.queue, A.silent_at = {}, nil, nil; shown, asked = 0, {} end

-- the phone went on
kindle(24000, 24000)
answer = function() return "ok\n50000" end
check("nothing is claimed before the server answered", not A.inStep(file))
A.look({ file }, changed); run(5)
local p = places[place]
check("the phone's place is taken", p.here == 50000 and p.base == 50000 and p.from == "abs", p.here)
check("its page is still to be turned to", p.turn == true and p.was == 24000, p.was)
check("and it is shown", shown == 1 and A.inStep(file), shown)
A.look({ file }, changed); run(5)
check("not asked again at once", #asked == 1, #asked)
answer = function() return "ok\n60000" end
run(400); A.look({ file }, changed); run(5)
check("later it is, and the way back is the Kindle's own place", p.here == 60000 and p.was == 24000 and #asked == 2)
answer = function() return "ok\n61000" end
A.forget(); A.look({ file }, changed); run(5)
check("asked at once after waking", places[place].here == 61000)

-- nothing new
kindle(24000, 24000)
answer = function() return "ok\n24000" end
A.look({ file }, changed); run(5)
check("the same place", places[place].here == 24000 and not places[place].turn and A.inStep(file) and shown == 1)

-- read here without Wi-Fi: the server gets it
kindle(24000, 25000)
answer = function(a) return a[1] == "get" and "ok\n24000" or "ok\n" end
A.look({ file }, changed); run(5)
check("the Kindle's place is sent", asked[2] and asked[2]:match("^push i1 24000.000,?%S* 25000.000") ~= nil, asked[2])
check("and then they agree", places[place].base == 25000 and not places[place].turn and A.inStep(file))
-- meanwhile the phone went on
kindle(24000, 25000)
answer = function(a) return a[1] == "get" and "ok\n24000" or "moved 70000" end
A.look({ file }, changed); run(5)
check("the phone was quicker", places[place].here == 70000 and places[place].turn and shown == 1, places[place].here)

-- Wi-Fi comes up late
kindle(24000, 24000)
local n = 0
answer = function() n = n + 1; return n < 4 and "offline\n" or "ok\n50000" end
A.look({ file }, changed); run(30)
check("tried again until Wi-Fi is there", places[place].here == 50000 and n == 4, n)
A.forget(); answer = function() n = n + 1; return "offline\n" end; n = 0
A.look({ file }, changed); run(200)
check("in step is taken back when it can't be known", not A.inStep(file))
local tries = n
for _ = 1, 3 do A.look({ file }, changed); run(60) end
check("a silent server is left alone for a while", tries == 7 and n == tries, n)

-- a book opens in the middle of it
kindle(24000, 24000)
answer = function() return nil end
A.look({ file }, changed); run(1); A.stop("Book")
answer = function() return "ok\n50000" end
real("rm -f /tmp/coreader/ahead.*"); run(60)
check("an open book is left alone", places[place].here == 24000 and shown == 0 and #asked == 1, #asked)

-- never linked, or no such file
kindle(1, 1); places[place].item = nil
A.look({ file, "/mnt/us/Books/Nothing.epub" }, changed); run(5)
check("a book that is not linked is not asked for", #asked == 0 and A.queue == nil, #asked)

real("rm -rf '" .. root .. "' /tmp/coreader/ahead.*")
print(string.format("%d checks, %d failed", count, failed))
os.exit(failed == 0 and 0 or 1)
