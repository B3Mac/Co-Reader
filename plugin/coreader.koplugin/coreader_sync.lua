-- Keeps the place in a book the same on the Kindle and on an Audiobookshelf
-- server. Pure Lua: what it needs from KOReader is given to it, so it can be
-- tested without.
--
-- Three places matter: here (the Kindle's), there (the server's), and base, the
-- one both last agreed on. Whichever side has left base since is the newer one.
-- If both have, the place being heard wins, or else the one further on in the book
-- (see Syncer:settle). All of it happens in the background. The server's clock and
-- the Kindle's are not compared, and other changes on the server, such as the
-- ebook's position, do not count.

local M = {}

M.NEAR = 2             -- seconds: closer than this is the same place
M.NUDGE = 30           -- seconds: a move on the server this small was made by no listener
M.PUSH_EVERY = 60      -- seconds between saves while the audio plays
M.UNDO_FOR = 60        -- seconds of the book after which going back is no longer offered
M.SAVE_EVERY = 30      -- seconds between writes of the place on the Kindle
M.ANSWER_WAIT = 45     -- seconds after which an answer is no longer expected
local POLL = 0.2       -- seconds between looks for an answer
local RETRY = { 3, 3, 3, 5, 5, 10, 30, 60, 120, 300 }   -- seconds, while offline

local function near(a, b) return math.abs(a - b) < M.NEAR end

-- what to do: "same", "push" (the server follows), "adopt" (the Kindle follows)
-- or "ask". nil, or a place at the very start, is no place at all.
function M.decide(base, here, there)
    if here and here < M.NEAR then here = nil end
    if there and there < M.NEAR then there = nil end
    if not there then return here and "push" or "same" end
    if not here then return "adopt" end
    if near(here, there) then return "same" end
    if not base then return "ask" end
    if near(there, base) then return "push" end
    if near(here, base) then return "adopt" end
    return "ask"
end

------------------------------------------------------------------ finding the book

local function norm(s)
    return ((s or ""):lower():gsub("&", "and"):gsub("[^%w\128-\255]", ""))
end

-- a title without its subtitle, series or edition: "Dune: Deluxe (1965)" -> "Dune"
function M.shortTitle(s)
    s = (s or ""):gsub("_", " ")
    local short = s:gsub("%s*[%(%[{].*$", ""):gsub("%s*:%s.*$", ""):gsub("%s+%-%s.*$", "")
    short = short:gsub("^%s+", ""):gsub("%s+$", "")
    return short ~= "" and short or s
end

-- what to search for, best first, nothing twice
function M.queries(titles)
    local out, seen = {}, {}
    for _i, t in ipairs(titles) do
        for _j, q in ipairs({ t, M.shortTitle(t) }) do
            if norm(q) ~= "" and not seen[norm(q)] then
                seen[norm(q)] = true
                out[#out + 1] = q
            end
        end
    end
    return out
end

-- the audiobooks in the answer to a search
function M.found(answer)
    local out = {}
    for _i, b in ipairs(type(answer) == "table" and answer.book or {}) do
        local item = b.libraryItem
        local media = item and item.media
        local meta = media and media.metadata
        local duration = media and tonumber(media.duration)
        if item and type(item.id) == "string" and meta and duration and duration > 0 then
            out[#out + 1] = {
                id = item.id, title = tostring(meta.title or "?"), duration = duration,
                author = type(meta.authorName) == "string" and meta.authorName or nil,
            }
        end
    end
    return out
end

-- The one that is surely this book, or nil: the same title, and as long as the
-- timing files say (the last word is heard shortly before the end).
function M.pick(books, titles, last_word)
    local hit
    for _i, b in ipairs(books) do
        local same = false
        for _j, t in ipairs(titles) do
            same = same or norm(M.shortTitle(b.title)) == norm(M.shortTitle(t))
        end
        if last_word and same then
            same = b.duration > last_word - 120 and b.duration < last_word + math.max(900, last_word * 0.03)
        end
        if same then
            if hit then return nil end
            hit = b
        end
    end
    return hit
end

local function urlencode(s)
    return (s:gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end))
end

------------------------------------------------------------------ signing in

-- the address as it was typed, with what people leave out; nil if it is none
function M.address(s)
    s = (s or ""):gsub("%s+", "")
    if s:match("^%a[%w+.-]*:/") then
        s = s:gsub("^%a+", string.lower)
    elseif s ~= "" then
        s = "http://" .. s
    end
    return ((s:gsub("/+$", "")):match("^https?://%w[%w.:/_~%%%-]*$"))
end

-- Name and password become a key of Immersive Reader's own, so neither is kept. An
-- administrator's account can make one (Settings, API Keys in Audiobookshelf);
-- for others there is the lasting token that Audiobookshelf gives every account.
-- post(key, path, table, f) calls f(word, rest, answer); done(key) or
-- done(nil, word, rest).
function M.signIn(post, name, password, done)
    local function str(v) return type(v) == "string" and v ~= "" and v or nil end
    post("", "/login", { username = name, password = password }, function(word, rest, answer)
        if word ~= "ok" then return done(nil, word, rest) end
        local user = type(answer) == "table" and answer.user
        if type(user) ~= "table" or not str(user.id) then return done(nil, "none") end
        local function lasting()
            if str(user.token) then return done(user.token) end
            done(nil, "nokey")
        end
        if not str(user.accessToken) or (user.type ~= "root" and user.type ~= "admin") then return lasting() end
        post(user.accessToken, "/api/api-keys", { name = "Immersive Reader", userId = user.id, isActive = true },
            function(w, _r, made)
                local key = w == "ok" and type(made) == "table" and type(made.apiKey) == "table" and str(made.apiKey.apiKey)
                if key then return done(key) end
                lasting()
            end)
    end)
end

------------------------------------------------------------------ the syncer

local Syncer = {}
Syncer.__index = Syncer

-- o.state    what was kept: item, title, duration, base, here, and sent, the last
--            places given to the server without hearing back
-- o.run(...) runs coreader_abs.sh with these arguments in the background
-- o.read, o.remove, o.later(seconds, f), o.now(), o.decode(json), o.keep(state)
-- o.playing()          is audio playing?
-- o.adopt(place)       the Kindle is to go to this place
-- o.changed()          something to show has changed
function M.new(o)
    o.state = o.state or {}
    o.status = "new"
    o.serial = 0
    o.tries = 0
    return setmetatable(o, Syncer)
end

function Syncer:set(status)
    if self.status ~= status then
        self.status = status
        self.changed()
    end
end

function Syncer:keepNow()
    self.kept_at = self.now()
    self.keep(self.state)
end

-- the place on the Kindle is now t
function Syncer:moved(t)
    self.state.here = t
    if self.before and math.abs(t - self.followed) > M.UNDO_FOR then self.before = nil end
    if not self.kept_at or self.now() - self.kept_at >= M.SAVE_EVERY then self:keepNow() end
end

function Syncer:dirty()
    local s = self.state
    return s.here ~= nil and s.here >= M.NEAR and not (s.base and near(s.here, s.base))
end

------------------------------------------------------------------ one request at a time

-- done(word, rest, body) gets the answer
function Syncer:request(args, done)
    self.serial = self.serial + 1
    local serial = self.serial
    local out = self.out_base .. serial
    self.remove(out)
    self.busy = true
    args[#args + 1] = out
    self.run(unpack(args))
    local asked = self.now()
    local function look()
        if self.closed or serial ~= self.serial then return end
        local s = self.read(out)
        if not s then
            if self.now() - asked < M.ANSWER_WAIT then return self.later(POLL, look) end
            s = "offline\n"
        end
        self.remove(out)
        self.busy = false
        local line, body = s:match("^([^\n]*)\n?(.*)$")
        local word, rest = line:match("^(%S*)%s*(.*)$")
        done(word, rest, body)
    end
    self.later(POLL, look)
end

-- the places the server may be at by our own doing
function Syncer:bases()
    local out = {}
    if self.state.base then out[1] = string.format("%.3f", self.state.base) end
    for _i, t in ipairs(self.state.sent or {}) do out[#out + 1] = string.format("%.3f", t) end
    return #out > 0 and table.concat(out, ",") or "-"
end

-- the arguments of a save, remembered until the server is known to have it
function Syncer:saving()
    local s = self.state
    s.sent = s.sent or {}
    table.insert(s.sent, s.here)
    while #s.sent > 3 do table.remove(s.sent, 1) end
    return { "push", s.item, self:bases(), string.format("%.3f", s.here), string.format("%.3f", s.duration or 0) }
end

function Syncer:agreed(t)
    self.state.base, self.state.sent = t, nil
end

-- An answer that is no place. Offline is tried again by itself, less and less
-- often; the rest waits for the listener.
function Syncer:failed(word, rest)
    if word == "offline" then
        self.tries = math.min(self.tries + 1, #RETRY)
        self.retry_at = self.now() + RETRY[self.tries]
    else
        self.retry_at = nil
    end
    self.error = rest
    self:set(word == "" and "error" or word)
end

function Syncer:reached()
    self.tries, self.retry_at, self.error = 0, nil, nil
    self.checked_at = self.now()
end

------------------------------------------------------------------ the two directions

-- Look at the server and bring both together. done(outcome) is called once:
-- "same", "push", "adopt", "ask" or "failed".
function Syncer:check(done)
    done = done or function() end
    if not self.state.item then return self:link(done) end
    if self.busy then
        -- the answer on its way is as good
        self.waiting = self.waiting or {}
        table.insert(self.waiting, done)
        return
    end
    self.unchecked = true
    if self.status ~= "ask" then self:set("checking") end
    self:request({ "get", "/api/me/progress/" .. self.state.item }, function(word, rest, body)
        local outcome
        if word == "ok" or word == "none" then
            local answer = word == "ok" and self.decode(body) or {}
            if type(answer) ~= "table" then
                self:failed("error", "answer")
                outcome = "failed"
            else
                self:reached()
                self.unchecked = nil
                local there = tonumber(answer.currentTime)
                -- a finished book has no place to go on from
                if answer.isFinished == true then there = nil end
                self.finished = answer.isFinished == true
                outcome = self:settle(there)
            end
        else
            self:failed(word, rest)
            outcome = "failed"
        end
        self:tell(done, outcome)
    end)
end

function Syncer:tell(done, outcome)
    local waiting = self.waiting
    self.waiting = nil
    done(outcome)
    for _i, f in ipairs(waiting or {}) do f(outcome) end
end

-- the server is at there: decide and act
function Syncer:settle(there)
    local s = self.state
    -- Tools that keep an ebook in step with the audiobook move the server's place by some seconds after
    -- every save. Following them, or saving once more, would go on for ever: that is the same place.
    if there and there >= M.NEAR and s.here and not near(there, s.here) and math.abs(there - s.here) < M.NUDGE
            and not self.playing() and not (self.samePage and self.samePage(there)) then
        s.base, s.sent, self.there = s.here, { there }, nil
        self:keepNow()
        self:set("ok")
        return "same"
    end
    -- one of our own saves that arrived without our hearing of it
    for _i, t in ipairs(there and s.sent or {}) do
        if near(t, there) then self:agreed(there) break end
    end
    local act = M.decide(s.base, s.here, there)
    -- on the page that holds the server's place already: the same place, only
    -- known better there
    if act ~= "same" and there and s.here and self.samePage and self.samePage(there) and not self.playing() then
        s.here = there
        act = "same"
    end
    -- a book finished elsewhere is not opened again by an old place here
    if act == "push" and self.finished and not self.playing() then act = "same" end
    -- what is being heard is not moved away unasked
    if act == "adopt" and self.playing() then act = "ask" end
    if act == "ask" and self.playing() then
        -- What is being heard counts. A place further on is not written over: it waits in the player,
        -- until it is chosen or passed.
        if there < s.here + M.NUDGE then act = "push" end
    elseif act == "ask" and s.base then
        act = there > s.here and "adopt" or "push"
    end
    if act == "same" then
        if there then self:agreed(there) end
        self.there = nil
        self:keepNow()
        self:set("ok")
    elseif act == "adopt" then
        self:take(there)
    elseif act == "push" then
        self.there = nil
        if there then self:agreed(there) end
        self:push()
    else
        self.there = there
        self:set("ask")
        self.changed()
    end
    return act
end

-- the Kindle goes to the server's place; the old one can be had back
function Syncer:take(there)
    local s = self.state
    self.before = s.here and not near(s.here, there) and s.here >= M.NEAR and s.here or nil
    self:agreed(there)
    s.here, self.followed = there, there
    self.there = nil
    self:keepNow()
    self:set("ok")
    self.adopt(there)
end

-- save the Kindle's place on the server
function Syncer:push()
    local s = self.state
    if not s.item or not s.here or self.busy then return end
    local sent = s.here
    self.pushed_at = self.now()
    local args = self:saving()
    self:keepNow()
    self:request(args, function(word, rest)
        local outcome = "failed"
        if word == "ok" then
            self:reached()
            self:agreed(sent)
            self:keepNow()
            self:set("ok")
            outcome = "push"
        elseif word == "moved" then
            self:reached()
            outcome = self:settle(tonumber(rest))
        elseif word == "none" then
            -- the book is no longer on the server
            self:unlink()
            self:failed("unlinked")
        else
            self:failed(word, rest)
        end
        self:tell(function() end, outcome)
    end)
end

-- the last thing before KOReader or the Kindle goes: sent without waiting. The
-- next look at the server finds out how it went.
function Syncer:sendOff()
    if self.off or not self.state.item or not self:dirty() or self.there or self.status == "denied" then
        return self:keepNow()
    end
    local args = self:saving()
    args[#args + 1] = self.out_base .. "last"
    self:keepNow()
    self.run(unpack(args))
end

-- called about once a second or less
function Syncer:tick()
    if self.busy or self.off then return end
    local now = self.now()
    if self.there and self.playing() and self.state.here and self.there < self.state.here + M.NUDGE then
        return self:choose("here")
    end
    if self.retry_at then
        if now >= self.retry_at then
            self.retry_at = nil
            if self.unchecked or not self.state.item then self:check() else self:push() end
        end
        return
    end
    if self.status ~= "ok" or not self:dirty() then return end
    if self.hurry or not self.pushed_at or now - self.pushed_at >= M.PUSH_EVERY then
        self.hurry = nil
        self:push()
    end
end

-- save soon, not at the next minute; on the Kindle at once
function Syncer:soon()
    self.hurry = true
    self:keepNow()
end

-- the listener chose: the server's place, or the Kindle's
function Syncer:choose(which)
    local there = self.there
    if not there then return end
    if which == "there" then return self:take(there) end
    self.there = nil
    self:agreed(there)
    self:set("ok")
    self:push()
end

-- back to where the Kindle was before it followed the server
function Syncer:undo()
    local t = self.before
    if not t then return end
    self.before = nil
    self.state.here = t
    self.adopt(t)
    self:push()
    self.changed()
end

-- is it worth a moment's wait before playing? Not when the server was just
-- heard from, could not be reached, or was never set up.
function Syncer:worthAsking()
    if self.off or not self.state.item then return false end
    if self.status == "checking" then return true end
    if self.status ~= "ok" then return false end
    return not self.checked_at or self.now() - self.checked_at > 5
end

------------------------------------------------------------------ linking

-- find this book on the server, by title in every library
function Syncer:link(done)
    done = done or function() end
    if self.busy then return done("failed") end
    self:set("checking")
    self.books = {}
    local function fail(word, rest)
        self:failed(word, rest)
        self:tell(done, "failed")
    end
    local jobs, seen = {}, {}
    local function next_job()
        local job = table.remove(jobs, 1)
        if not job then
            self:reached()
            local hit = M.pick(self.books, self.titles, self.last_word)
            if hit then return self:linkTo(hit, done) end
            return fail("unlinked")
        end
        self:request({ "get", job }, function(word, rest, body)
            if word ~= "ok" then return fail(word, rest) end
            for _i, b in ipairs(M.found(self.decode(body))) do
                if not seen[b.id] then
                    seen[b.id] = true
                    self.books[#self.books + 1] = b
                end
            end
            next_job()
        end)
    end
    self:request({ "get", "/api/libraries" }, function(word, rest, body)
        if word ~= "ok" then return fail(word, rest) end
        local answer = self.decode(body)
        if type(answer) ~= "table" or type(answer.libraries) ~= "table" then return fail("error", "answer") end
        for _i, q in ipairs(M.queries(self.titles)) do
            for _j, lib in ipairs(answer.libraries) do
                if lib.mediaType == "book" and type(lib.id) == "string" then
                    jobs[#jobs + 1] = "/api/libraries/" .. urlencode(lib.id) .. "/search?limit=12&q=" .. urlencode(q)
                end
            end
        end
        next_job()
    end)
end

function Syncer:linkTo(book, done)
    local s = self.state
    s.item, s.title, s.duration = book.id, book.title, book.duration
    self:agreed(nil)
    self:keepNow()
    self:check(done)
end

function Syncer:unlink()
    self.state.item, self.state.title = nil, nil
    self:agreed(nil)
    self.there, self.before = nil, nil
    self:keepNow()
end

function Syncer:close()
    self.closed = true
end

return M
