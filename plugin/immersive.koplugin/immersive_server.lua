--[[--
Books from Audiobookshelf: what is on the server, and one book with a button to bring it to the Kindle.
Talking to the server and the downloads themselves are in coreader_server.lua of the player.
]]
local InputDialog = require("ui/widget/inputdialog")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local UIManager = require("ui/uimanager")
local util = require("util")
local Index = require("folyux_index")
local Listen = require("immersive_listen")
local Page = require("folyux_page")
local Server = require("coreader_server")
local UI = require("folyux_ui")

local AT_ONCE = 25 -- books asked for at a time

local server
local function theServer()
    server = server or Server.new("plugins/coreader.koplugin")
    return server
end

------------------------------------------------------------------ what the Kindle has

-- What is known about the books of the server without asking it; looked up once for each time a page is drawn.
local function onKindle()
    local have = { fetched = Server.fetched(), linked = Server.linked(), books = Index.load() }
    local by_name = {}
    for _, book in ipairs(have.books) do by_name[book.file:match("([^/]+)%.[^%./]+$") or ""] = book end
    have.by_name = by_name
    return have
end

-- The book on the Kindle that is this one of the server, if there is one, and what it is called there.
local function match(have, row)
    local f = have.fetched[row.id]
    local name = f and f.name or have.linked[row.id]
    if name then return have.by_name[name], name end
    for _, book in ipairs(have.books) do
        if book.file:lower():match("%.epub$") and Server.sameTitle(Index.title(book), row.title) then
            return book, book.file:match("([^/]+)%.[^%./]+$")
        end
    end
    return nil, Server.fileName(row.title)
end

local function stateText(state, s)
    if state == "ready" then return "On the Kindle" end
    if state == "working" then return ("%d%%"):format(math.floor(s.part * 100)) end
    if state == "waiting" then return "No connection" end
    if state == "queued" then return "In line" end
    if state == "paused" then return "Stopped" end
    if state == "error" then return "Failed" end
end

------------------------------------------------------------------ one book

local Book = Page:extend{ name = "immersive_server_book", title = "Audiobookshelf", row = nil, book = nil, trouble = nil }

function Book:opened()
    theServer():get("/api/items/" .. self.row.id .. "?expanded=1&include=progress", function(word, body)
        if self.closed then return end
        self.book = word == "ok" and Server.book(body) or nil
        self.trouble = not self.book and (Server.WHY[word] or Server.WHY.error) or nil
        self:refresh()
    end)
end

function Book:onCoreaderDownload()
    local before = self.drawn
    if self.closed then return end
    if self:summary() ~= before then self:refresh() end
    -- a book that has just arrived shows up in the library
    if self.state == "ready" then Index.update(function() end) end
end

function Book:summary()
    local f = Server.fetched()[self.row.id]
    local state, s = Server.stateOf(f)
    return (state or "") .. (s and math.floor(s.part * 100) .. (s.why or "") or "")
end

function Book:play(file, listen)
    local Home = require("folyux_home")
    local home = Home.instance
    self:closeAll()
    if not home then return require("immersive_compat").openFile(self.ui, file) end
    if listen then home:listen(file) else home:read(file) end
end

function Book:remove(f)
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = "Remove this audiobook from the Kindle?\n\nThe book and your place in it stay. Nothing changes on the server.",
        ok_text = "Remove",
        ok_callback = function()
            theServer():remove(f)
            self:refresh()
        end,
    })
end

function Book:build(width, height)
    local px, b, row = UI.px, self.book, self.row
    local have = onKindle()
    local mine, name = match(have, row)
    local f = have.fetched[row.id]
    local state, s = Server.stateOf(f)
    self.state, self.drawn = state, self:summary()
    local body = { UI.gap(6), UI.lines(row.title, "bold", 24, width, 3), UI.gap(2) }
    local function add(w) if w then body[#body + 1] = w end end
    if row.author then add(UI.text(row.author, "italic", 18, width)) end
    if b and b.narrator then add(UI.text("Read by " .. b.narrator, "sans", 14, width, UI.GRAY)) end
    add(UI.gap(12)); add(UI.rule(width))
    if not b then
        add(UI.gap(20)); add(UI.lines(self.trouble or "Asking Audiobookshelf…", "serif", 17, width, 4))
        return UI.column("left", unpack(body))
    end
    local function line(text, value, note)
        add(UI.row({ id = "line", text = text, value = value, note = note }, width, px(note and 60 or 50)))
    end
    local file = mine and mine.file or Server.bookFile(name)
    local epub = file and file:lower():match("%.epub$") or state and b.epub
    local seconds, size = 0, 0
    for _, a in ipairs(b.audio) do seconds, size = seconds + a.seconds, size + a.size end
    line("Audiobook", #b.audio > 0 and Server.lengthText(seconds) .. " · " .. Server.sizeText(size)
        or b.unplayable and "." .. b.unplayable .. " can't be played" or "None")
    line("Ebook", file and "On the Kindle" or b.epub and "EPUB · " .. Server.sizeText(b.epub.size) or "No EPUB on the server",
        not epub and not b.epub and "Put it on the Kindle as Books/" .. name .. ".epub" or nil)
    line("Follows the voice", (Server.follows(name) or b.words.txt) and "Yes" or "Needs a timing file",
        not (Server.follows(name) or b.words.txt) and "Without one it plays, but the page doesn't move along" or nil)
    if (b.at or 0) > 1 then line("You are at", Listen.clock(b.at)) end
    local free = Server.free()
    if free and state ~= "ready" then line("Free on the Kindle", Server.sizeText(free)) end
    add(UI.gap(20))

    local gap = px(12)
    local half = math.floor((width - gap) / 2)
    local function buttons(...)
        local group = HorizontalGroup:new{}
        for _, o in ipairs{ ... } do
            if o then
                if #group > 0 then group[#group + 1] = HorizontalSpan:new{ width = gap } end
                self.cells[o[1]] = UI.button(o[1], o[2], half, o[3], o[4])
                group[#group + 1] = self.cells[o[1]]
            end
        end
        if #group > 0 then add(group); add(UI.gap(10)) end
    end
    local listen = file and (f and Server.playable(f) or not f and theServer():audioOf(name)) and { "listen", "Listen", function() self:play(file, true) end, true }
    local read = file and { "read", "Read", function() self:play(file, false) end }
    if s then
        add(UI.Progress:new{ width = width, part = s.part }); add(UI.gap(6))
        add(UI.text(("%d%%  ·  %s of %s"):format(math.floor(s.part * 100), Server.sizeText(s.done), Server.sizeText(s.total)), "sans", 14, width)); add(UI.gap(4))
        if s.why ~= "" then add(UI.lines(Server.WHY[s.why] or Server.WHY.error, "sans", 14, width, 3)) end
        add(UI.gap(12))
    end
    if state == "ready" then
        buttons(listen, read)
        self.cells.remove = UI.row({ id = "remove", text = "Remove the audiobook from the Kindle", callback = function() self:remove(f) end }, width, px(52))
        add(self.cells.remove)
    elseif state then
        local running = state == "working" or state == "waiting" or state == "queued"
        if state == "queued" then add(UI.text("In line, after the one that is being fetched", "sans", 14, width)); add(UI.gap(10)) end
        buttons({ "stop", running and "Stop" or "Go on", function()
            if running then theServer():pause(f) else theServer():resume(f) end
            self:refresh()
        end, not running }, listen)
        if listen then add(UI.lines("You can start listening. The rest arrives in the meantime.", "sans", 14, width, 2)); add(UI.gap(8)) end
        self.cells.remove = UI.row({ id = "remove", text = "Remove what has arrived", callback = function() self:remove(f) end }, width, px(52))
        add(self.cells.remove)
    else
        buttons((b.epub and not file or #b.audio > 0) and { "get", "Download", function()
            if free and b.total + 150e6 > free then return UI.message(Server.WHY.space, 4) end
            if not theServer():fetch(b, name, file ~= nil) then return UI.message(Server.WHY.write, 4) end
            self:refresh()
        end, not listen }, listen, not listen and read)
    end
    return UI.column("left", unpack(body))
end

------------------------------------------------------------------ the list

local KINDS = { { "continue", "Listening" }, { "new", "New" }, { "all", "All" }, { "ebook", "With ebook" } }

local List = Page:extend{ name = "immersive_server", title = "Audiobookshelf", kind = "continue" }

function List:tools()
    if not Server.signedIn() then return {} end
    return { { "find", "search", function() self:ask() end } }
end

-- what is asked, for books from..: the address, and how the answer is read
function List:question(from)
    local lib = self.library and "/api/libraries/" .. self.library.id
    if self.text then return lib .. "/search?limit=50&q=" .. util.urlEncode(self.text), "search" end
    if self.kind == "continue" then return "/api/me/items-in-progress?limit=50", "progress" end
    local sort = self.kind == "new" and "addedAt&desc=1" or "media.metadata.title"
    -- filter: what Audiobookshelf's own page sends for "Ebook"
    return ("%s/items?minified=1&limit=%d&page=%d&sort=%s%s"):format(lib, AT_ONCE, math.floor((from - 1) / AT_ONCE), sort,
        self.kind == "ebook" and "&filter=ebooks.ZWJvb2s%3D" or ""), "items"
end

function List:fetch(from)
    if self.busy then return end
    self.busy = true
    local token = self.token
    local ask = function()
        local address, how = self:question(from)
        theServer():get(address, function(word, body)
            if self.closed or token ~= self.token then return end
            self.busy = nil
            if word ~= "ok" then
                self.trouble = Server.WHY[word] or Server.WHY.error
                return self:refresh()
            end
            local rows, start = {}, 1
            if how == "items" then
                rows, start = body.results or {}, math.floor((from - 1) / AT_ONCE) * AT_ONCE + 1
                self.total = tonumber(body.total) or 0
            elseif how == "progress" then rows = body.libraryItems or {}
            else for _, hit in ipairs(body.book or {}) do rows[#rows + 1] = hit.libraryItem end end
            local n = 0
            for i, item in ipairs(rows) do
                local row = Server.row(item)
                if how == "items" then self.rows[start + i - 1] = row or false
                elseif row then n = n + 1; self.rows[n] = row end
            end
            if how ~= "items" then self.total = n end
            self:refresh()
        end)
    end
    if self.library then return ask() end
    theServer():get("/api/libraries", function(word, body)
        if self.closed or token ~= self.token then return end
        self.libraries = {}
        for _, lib in ipairs(word == "ok" and type(body.libraries) == "table" and body.libraries or {}) do
            if lib.mediaType == "book" then table.insert(self.libraries, { id = lib.id, name = lib.name }) end
        end
        local last = G_reader_settings:readSetting("immersive_library")
        for _, lib in ipairs(self.libraries) do if lib.id == last then self.library = lib end end
        self.library = self.library or self.libraries[1]
        if not self.library then
            self.busy = nil
            self.trouble = word == "ok" and "There are no books on this server." or Server.WHY[word] or Server.WHY.error
            return self:refresh()
        end
        ask()
    end)
end

function List:start()
    self.rows, self.total, self.trouble, self.busy, self.token, self.page = {}, nil, nil, nil, {}, 1
    if Server.signedIn() then self:fetch(1) end
end

function List:opened()
    self:start()
    self:refresh()
end

function List:onCoreaderDownload()
    -- a line for each percent would be a lot of blinking for a page that is about something else
    local f = Server.fetched()
    local parts = {}
    for id, one in pairs(f) do parts[#parts + 1] = id .. (Server.stateOf(one) or "") end
    table.sort(parts)
    local now = table.concat(parts)
    if now ~= self.states and not self.closed then self.states = now; self:refresh() end
end

function List:ask()
    local dialog
    dialog = InputDialog:new{
        title = "Search on Audiobookshelf", input_hint = "Title, author or series",
        buttons = { {
            { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Search", is_enter_default = true, callback = function()
                local text = util.trim(dialog:getInputText())
                if text == "" then return end
                UIManager:close(dialog)
                self.text = text
                self:start()
                self:refresh()
            end },
        } },
    }
    self.dialog = dialog
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function List:goBack()
    if not self.text then return self:close() end
    self.text = nil
    self:start()
    self:refresh()
end

function List:build(width, height)
    local px = UI.px
    if not Server.signedIn() then
        local button = UI.button("signin", "Sign in", math.floor(width / 2), function()
            theServer():showSignIn(function()
                self:start()
                self:refresh()
            end)
        end, true)
        self.cells.signin = button
        return UI.column("left", UI.gap(20), UI.lines("Listen to the audiobooks on your Audiobookshelf server. They are copied to the Kindle, so they play without Wi-Fi, and your place stays the same on your phone.", "serif", 18, width, 6), UI.gap(20), button)
    end
    local head
    if self.text then head = UI.text("“" .. self.text .. "”", "bold", 18, width)
    else
        local words = UI.words(KINDS, self.kind, function(kind)
            if kind == self.kind then return end
            self.kind = kind
            self:start()
            self:refresh()
        end, self.cells, "kind_")
        local which
        if self.libraries and #self.libraries > 1 and self.kind ~= "continue" then
            which = UI.Tap:new{ callback = function()
                local choices = {}
                for i, lib in ipairs(self.libraries) do choices[i] = { lib, lib.name } end
                UI.choose("Library", choices, self.library, function(lib)
                    self.library = lib
                    G_reader_settings:saveSetting("immersive_library", lib.id)
                    self:start()
                    self:refresh()
                end)
            end, UI.center(px(110), px(36), UI.text(self.library.name .. " ▾", "sans", 14, px(108))) }
            self.cells.library = which
        end
        head = which and UI.between(width, words, which) or words
    end
    height = height - head:getSize().h - px(8)
    local text = self.trouble or not self.total and "Asking Audiobookshelf…"
        or self.total == 0 and (self.text and "Nothing found." or self.kind == "continue" and "No book begun yet. See New or All." or "No books here.")
    if text then return UI.column("left", head, UI.gap(8), UI.center(width, math.floor(height / 2), UI.lines(text, "serif", 18, math.floor(width * 0.8), 4, "center"))) end
    local have, missing = onKindle(), nil
    local list = self:list(width, height, self.total, px(62), function(i)
        local row = self.rows[i]
        if row == nil then missing = missing or i end
        if not row then return UI.row({ id = "row" .. i, text = "…", value = "" }, width, px(62)) end
        local state, s = Server.stateOf(have.fetched[row.id])
        local note = {}
        if row.author then note[1] = row.author end
        if row.seconds > 0 then note[#note + 1] = Server.lengthText(row.seconds) end
        if row.size > 0 and self.kind ~= "continue" then note[#note + 1] = Server.sizeText(row.size) end
        self.cells["row" .. i] = UI.row({
            id = "row" .. i, text = row.title, note = table.concat(note, "  ·  "), value = stateText(state, s),
            callback = function() Page.show(Book, { row = row, parent = self, ui = self.ui }) end,
        }, width, px(62))
        return self.cells["row" .. i]
    end)
    if missing then UIManager:nextTick(function() if not self.closed then self:fetch(missing) end end) end
    return UI.column("left", head, UI.gap(8), list)
end

local M = { List = List, Book = Book }

function M.open(ui) return Page.show(List, { ui = ui }) end

-- what was left unfinished goes on
function M.goOn() if Server.signedIn() then theServer():next() end end

return M
