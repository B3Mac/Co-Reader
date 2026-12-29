-- Tests for coreader_sync.lua, with a pretended server and clock.
-- Run from the repository root: luajit tests/lua/sync.lua

package.path = "plugin/coreader.koplugin/?.lua;" .. package.path
local sync = require("coreader_sync")
local checks, fails = 0, 0
local function check(name, ok, got)
    checks = checks + 1
    if not ok then fails = fails + 1; print("FAIL " .. name .. (got ~= nil and ": got " .. tostring(got) or "")) end
end

------------------------------------------------------------------ decide
local D = sync.decide
for _i, c in ipairs({
    -- base, here, there, wanted
    { nil, nil, nil, "same" }, { nil, nil, 500, "adopt" }, { nil, 500, nil, "push" },
    { nil, 500, 501, "same" }, { nil, 500, 900, "ask" }, { 500, 500, 500, "same" },
    { 500, 700, 500, "push" }, { 500, 500, 900, "adopt" }, { 500, 500, 200, "adopt" },
    { 500, 300, 500, "push" }, { 500, 700, 900, "ask" }, { 500, 700, 700, "same" },
    { 500, 500, nil, "push" }, { 500, 500, 0, "push" }, { 500, 0, 500, "adopt" },
}) do
    check("decide " .. tostring(c[1]) .. " " .. tostring(c[2]) .. " " .. tostring(c[3]), D(c[1], c[2], c[3]) == c[4], D(c[1], c[2], c[3]))
end

------------------------------------------------------------------ titles
check("short title", sync.shortTitle("Dune: Deluxe Edition (1965)") == "Dune", sync.shortTitle("Dune: Deluxe Edition (1965)"))
check("short title, brackets", sync.shortTitle("Of Winds and Tides (A. Writer) [2025]") == "Of Winds and Tides")
check("short title, series after a dash", sync.shortTitle("The Fall - Book 2") == "The Fall")
check("hyphen inside a word stays", sync.shortTitle("Catch-22") == "Catch-22")
check("only brackets", sync.shortTitle("[untitled]") == "[untitled]")
local q = sync.queries({ "Dune: Part One", "Dune (1965)" })
check("queries", #q == 3 and q[1] == "Dune: Part One" and q[2] == "Dune", table.concat(q, "|"))
local function b(t, d, id) return { id = id or t, title = t, duration = d } end
check("pick by title and length", sync.pick({ b("Dune", 75000), b("Dune", 20000, "abridged") }, { "Dune: Part One" }, 74900).id == "Dune")
check("pick nothing of another length", sync.pick({ b("Dune", 20000) }, { "Dune" }, 74900) == nil)
check("pick nothing of another title", sync.pick({ b("Dune Messiah", 75000) }, { "Dune" }, 74900) == nil)
check("pick nothing when two fit", sync.pick({ b("Dune", 75000, 1), b("Dune", 75010, 2) }, { "Dune" }, 74900) == nil)
check("pick without a length", sync.pick({ b("Dune", 75000) }, { "DUNE!" }, nil) ~= nil)
check("found skips ebooks", #sync.found({ book = {
    { libraryItem = { id = "a", media = { duration = 100, metadata = { title = "A" } } } },
    { libraryItem = { id = "e", media = { metadata = { title = "E" } } } },
} }) == 1)
check("found with a strange answer", #sync.found("what") == 0)

------------------------------------------------------------------ signing in
for typed, wanted in pairs({
    ["http://192.168.1.10:13378"] = "http://192.168.1.10:13378", [" 192.168.1.10:13378/ "] = "http://192.168.1.10:13378",
    ["Https://books.example.org/abs/"] = "https://books.example.org/abs", ["nas:13378"] = "http://nas:13378",
    [""] = "none", ["http://"] = "none", ["ftp://nas"] = "none", ["http://a$(b)"] = "none", ["http://a'b"] = "none",
}) do check("address " .. typed, (sync.address(typed) or "none") == wanted, sync.address(typed)) end

local function signIn(answers)
    local asked, got = {}
    sync.signIn(function(key, path, tbl, f)
        asked[#asked + 1] = { key = key, path = path, tbl = tbl }
        f(unpack(answers[path] or { "offline" }))
    end, "me", 'pa"ss', function(key, word, rest) got = { key = key, word = word, rest = rest } end)
    return got, asked
end
local function user(kind) return { "ok", "", { user = { id = "u1", type = kind, token = "lasting", accessToken = "brief" } } } end
local got, asked = signIn({ ["/login"] = user("root"), ["/api/api-keys"] = { "ok", "", { apiKey = { apiKey = "made", id = "k" } } } })
check("sign in: an administrator's own key", got.key == "made", got.key)
check("sign in: name and password go to login only", asked[1].tbl.password == 'pa"ss' and asked[1].key == ""
    and asked[2].tbl.password == nil and asked[2].key == "brief" and asked[2].tbl.userId == "u1" and asked[2].tbl.isActive == true)
got, asked = signIn({ ["/login"] = user("user") })
check("sign in: others get the lasting token", got.key == "lasting" and #asked == 1, got.key)
check("sign in: keys not known to an older server", signIn({ ["/login"] = user("admin"), ["/api/api-keys"] = { "none" } }).key == "lasting")
check("sign in: wrong password", signIn({ ["/login"] = { "denied", "" } }).word == "denied")
check("sign in: offline", signIn({}).word == "offline")
check("sign in: too many tries", signIn({ ["/login"] = { "error", "http 429" } }).rest == "http 429")
check("sign in: some other web page", signIn({ ["/login"] = { "ok", "", nil } }).word == "none")
check("sign in: no token at all", signIn({ ["/login"] = { "ok", "", { user = { id = "u", type = "user", token = "" } } } }).word == "nokey")

------------------------------------------------------------------ the syncer, with a server
local clock, timers, files, server, log, playing, adopted
local function near(x, y) return math.abs(x - y) < 2 end
local function new(state, extra)
    clock, timers, files, log, playing, adopted = 0, {}, {}, {}, false, {}
    server = server or {}
    local o = {
        state = state, titles = { "Dune" }, last_word = 74900, out_base = "o",
        read = function(p) return files[p] end,
        remove = function(p) files[p] = nil end,
        later = function(s, f) timers[#timers + 1] = { at = clock + s, f = f } end,
        now = function() return clock end,
        decode = function(s) return loadstring("return " .. s)() end,
        keep = function(st) log.kept = (log.kept or 0) + 1; log.state = st end,
        playing = function() return playing end,
        adopt = function(t) adopted[#adopted + 1] = t end,
        changed = function() end,
        -- what coreader_abs.sh does
        run = function(...)
            local a = { ... }
            log[#log + 1] = table.concat(a, " ")
            local out = a[#a]
            local function answer(s) timers[#timers + 1] = { at = clock + (server.delay or 0.1), f = function() files[out] = s end } end
            if server.off then return answer("offline\n") end
            if server.denied then return answer("denied\n") end
            if a[1] == "get" then
                if a[2] == "/api/libraries" then return answer("ok\n{libraries={{id='L1',mediaType='book'},{id='L2',mediaType='podcast'}}}") end
                if a[2]:find("/search") then return answer("ok\n" .. (server.search or "{book={}}")) end
                if not server.at then return answer("none\n") end
                return answer("ok\n{currentTime=" .. server.at .. (server.finished and ",isFinished=true" or "") .. "}")
            end
            local at, pos = server.at, tonumber(a[4])
            local ok = not at or at < 2 or near(at, pos)
            for base in a[3]:gmatch("[%d%.]+") do ok = ok or near(at, tonumber(base)) end
            if not ok then return answer("moved " .. at .. "\n") end
            server.at, server.finished = pos, nil
            if server.lost then return end      -- written, but the answer never comes
            answer("ok\n")
        end,
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    return sync.new(o)
end
local function run(s, seconds)
    local stop = clock + seconds
    while clock < stop do
        clock = clock + 0.1
        local due = {}
        for i = #timers, 1, -1 do if timers[i].at <= clock then table.insert(due, 1, table.remove(timers, i)) end end
        for _i, t in ipairs(due) do t.f() end
        if math.floor(clock * 10 + 0.5) % 10 == 0 then s:tick() end
    end
end
local function pushes() local n = 0; for _i, l in ipairs(log) do if l:find("^push") then n = n + 1 end end; return n end
local function item(t) t.item, t.duration = "it", 75000; return t end

-- the phone went on: the Kindle follows, and can go back
server = { at = 900 }
local s = new(item{ base = 500, here = 500 }); local out
s:check(function(o) out = o end); run(s, 1)
check("follows the phone", out == "adopt" and adopted[1] == 900 and s.state.here == 900 and s.state.base == 900 and s.status == "ok", out)
check("nothing written for it", pushes() == 0 and server.at == 900)
check("the old place is remembered", s.before == 500)
s:undo(); run(s, 1)
check("undo goes back, on the server too", adopted[2] == 500 and server.at == 500 and s.state.base == 500 and not s.before)

-- going back is offered for the next minute of the book only
server = { at = 900 }
s = new(item{ base = 500, here = 500 }); s:check(); run(s, 1); s:moved(930)
check("undo still offered", s.before == 500); s:moved(970); check("and no longer", s.before == nil)

-- the Kindle went on: the server follows
server = { at = 500 }
s = new(item{ base = 500, here = 700 }); s:check(); run(s, 1)
check("server follows the Kindle", server.at == 700 and s.state.base == 700 and #adopted == 0)

-- while playing: at once, then once a minute, and nothing when nothing changes
playing = true
for i = 1, 180 do s:moved(700 + i); run(s, 1) end
check("saved about once a minute", pushes() >= 3 and pushes() <= 5, pushes())
check("and close behind", server.at > 800, server.at)
playing = false; s:soon(); run(s, 2)
check("saved soon after a pause", server.at == 880, server.at)
local n = #log; run(s, 600)
check("quiet when nothing moves", #log == n, #log - n)

-- both went on, and nobody listens: the one further on, with a way back
server = { at = 900 }
s = new(item{ base = 500, here = 700 }); s:check(function(o) out = o end); run(s, 1)
check("both moved: the server is further", out == "adopt" and adopted[1] == 900 and s.before == 700 and not s.there and server.at == 900)
server = { at = 900 }
s = new(item{ base = 500, here = 950 }); s:check(function(o) out = o end); run(s, 1)
check("both moved: the Kindle is further", #adopted == 0 and server.at == 950 and s.state.base == 950 and not s.there)

-- never agreed before: nothing is written over, and the player has the question
server = { at = 900 }
s = new(item{ here = 700 }); s:check(function(o) out = o end); run(s, 1)
check("asks the first time", out == "ask" and s.there == 900 and s.status == "ask" and #adopted == 0 and server.at == 900)
s:moved(760); run(s, 120)
check("and leaves both alone until answered", server.at == 900 and s.there == 900)
s:choose("here"); run(s, 1)
check("choosing the Kindle", server.at == 760 and s.state.base == 760 and not s.there)
server = { at = 900 }
s = new(item{ here = 700 }); s:check(); run(s, 1); s:choose("there"); run(s, 1)
check("choosing the server", adopted[1] == 900 and server.at == 900 and s.state.here == 900)

-- another program moves the server's place by a few seconds after every save (BookBridge does)
server = { at = 500 }
s = new(item{ base = 500, here = 700 }); s:check(); run(s, 1); server.at = 706
n = pushes(); for _ = 1, 5 do s:check(); run(s, 100) end
check("a nudge is no move", s.state.here == 700 and #adopted == 0 and pushes() == n and not s.there and s.status == "ok")
playing = true; for i = 1, 130 do s:moved(700 + i); if i % 20 == 0 then server.at = server.at + 6 end; run(s, 1) end
check("nudged while playing: saved all the same", server.at > 760 and not s.there and #adopted == 0, server.at)
playing = false; s:soon(); run(s, 2)
check("and at the end the place is right", math.abs(server.at - 830) < 2, server.at)
server.at = 3000; s:check(); run(s, 1)
check("the phone is still followed afterwards", adopted[1] == 3000)

-- the phone is used while the Kindle plays
server = { at = 500 }
s = new(item{ base = 500, here = 500 }); s:check(); run(s, 1); playing = true
s:moved(520); server.at = 3000; run(s, 70)
check("never writes over the phone", server.at == 3000 and s.there == 3000, server.at)
-- found only at a check, with the Kindle not moved yet: still not pulled away from the listener
server = { at = 900 }
s = new(item{ base = 500, here = 500 }); playing = true; s:check(); run(s, 1)
check("playing is not moved unasked", s.there == 900 and #adopted == 0)

-- a place further on waits, and is passed in the end
s:moved(880); run(s, 2)
check("passed: the Kindle's place counts again", not s.there and s.status == "ok" and server.at >= 880, server.at)

-- without Wi-Fi
server = { at = 500, off = true }
s = new(item{ base = 500, here = 700 }); s:check(function(o) out = o end); run(s, 1)
check("offline", out == "failed" and s.status == "offline")
run(s, 600); local tries = #log
check("tries again, less and less often", tries > 6 and tries < 14, tries)
server.off = nil; run(s, 301)
check("sent once it is back", server.at == 700 and s.status == "ok", server.at)
-- the phone moved on while the Kindle was offline
server = { at = 500, off = true }
s = new(item{ base = 500, here = 500 }); s:check(); run(s, 2); playing = true; s:moved(620); server.at = 4000; server.off = nil; run(s, 30)
check("offline here, phone moved: asks", s.there == 4000 and server.at == 4000)

-- a refused key is not tried again and again
server = { at = 500, denied = true }
s = new(item{ base = 500, here = 700 }); s:check(); run(s, 900)
check("a refused key: one try", #log == 1 and s.status == "denied", #log)

-- first time: nothing agreed on yet
server = { at = 900 }
s = new(item{}); s:check(); run(s, 1)
check("first time, only the server knows", adopted[1] == 900 and not s.before)
server = {}
s = new(item{ here = 700 }); s:check(); run(s, 1)
check("first time, only the Kindle knows", server.at == 700)
server = { at = 900 }
s = new(item{ here = 880 }, { samePage = function(t) return t == 900 end }); s:check(function(o) out = o end); run(s, 1)
check("on the same page already", out == "same" and s.state.here == 900 and #adopted == 0, out)

-- a finished book
server = { at = 74990, finished = true }
s = new(item{ base = 500, here = 700 }); s:check(function(o) out = o end); run(s, 1)
check("finished elsewhere: left alone", server.finished and #adopted == 0 and out == "same", out)
playing = true; s:moved(760); run(s, 65)
check("heard again here: asks before writing", server.at == 74990 and s.there ~= nil)

-- KOReader closes: sent without waiting, and recognised the next time
server = { at = 500 }
s = new(item{ base = 500, here = 700 }); s:sendOff(); s:close()
check("sent on closing", server.at == 700 and log.state.base == 500)
local kept = log.state; kept.here = 730
s = new(kept); s:check(function(o) out = o end); run(s, 1)
check("own save recognised after a restart", out == "push" and server.at == 730 and not s.there, out)
-- a save on its way when it closes: both are ours
server = { at = 500, delay = 1 }
s = new(item{ base = 500, here = 600 }); s.status = "ok"; s:push(); s:moved(640); s:sendOff(); s:close()
check("the second save goes through", server.at == 640, server.at)
kept = log.state; server.at = 600   -- or the first one arrived last
s = new(kept); s:check(function(o) out = o end); run(s, 3)
check("whichever came last is ours", server.at == 640 and not s.there and #adopted == 0, tostring(server.at) .. " " .. tostring(out))
-- an answer that got lost
server = { at = 500, lost = true }
s = new(item{ base = 500, here = 600 }); s:check(); run(s, 2); server.lost = nil; s:moved(650); run(s, 120)
check("a lost answer is not somebody else", server.at == 650 and not s.there, server.at)

-- nothing to send, nothing sent; never while a question is open
server = { at = 900 }
s = new(item{ base = 900, here = 900 }); s:sendOff(); check("closing without news", #log == 0)
s = new(item{ base = 500, here = 700 }); s:check(); run(s, 1); n = #log; s:sendOff(); check("closing with an open question", #log == n and server.at == 900)
s = new(item{ base = 900, here = 950 }); s.off = true; s:sendOff(); run(s, 100); check("switched off", #log == 0)

-- finding the book
local DUNE = "{libraryItem={id='dune',media={duration=75000,metadata={title='Dune',authorName='F. Herbert'}}}}"
server = { at = 900, search = "{book={" .. DUNE .. "}}" }
s = new({}); s:check(function(o) out = o end); run(s, 2)
check("found and linked", s.state.item == "dune" and s.state.duration == 75000 and out == "adopt" and adopted[1] == 900, out)
server = { at = 900, search = "{book={" .. DUNE .. "," .. DUNE:gsub("'dune'", "'dune2'") .. "}}" }
s = new({ here = 50 }); s:check(function(o) out = o end); run(s, 2)
check("two of them: the listener picks", not s.state.item and s.status == "unlinked" and #s.books == 2 and out == "failed", s.status)
check("and nothing is written before", pushes() == 0 and server.at == 900)
run(s, 600); check("no endless searching", #log <= 3, #log)
s:linkTo(s.books[1]); run(s, 1); check("picked", s.state.item == "dune")
server = { off = true }
s = new({ here = 50 }); s:check(); run(s, 2); server = { search = "{book={" .. DUNE .. "}}" }; run(s, 30)
check("found once Wi-Fi is back", s.state.item == "dune" and server.at == 50, s.state.item)

-- one request at a time; a second question gets the same answer
server = { at = 500, delay = 1 }
s = new(item{ base = 500, here = 500 }); local got = 0
s:check(function() got = got + 1 end); s:check(function() got = got + 1 end); run(s, 3)
check("two checks, one request", #log == 1 and got == 2, #log)

-- asking before Play
server = { at = 500 }
s = new(item{ base = 500, here = 500 }); check("not before the first contact", not s:worthAsking() or s.status == "checking")
s:check(); run(s, 1); check("not right after", not s:worthAsking()); run(s, 10); check("later yes", s:worthAsking())
server.off = true; s:check(); run(s, 1); check("not when offline", not s:worthAsking())

print(string.format("sync: %d checks, %d failed", checks, fails))
os.exit(fails == 0 and 0 or 1)
