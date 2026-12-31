--[[
The "Get books" page of the main window: free books from Project Gutenberg and the Internet Archive, and the reader's
own library, on shelves to look through or as the answer to a search. A book that is fetched goes into the folder the
library shows, so it stands under "To read" as soon as it is there.
]]
local InputDialog = require("ui/widget/inputdialog")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local Books = require("coreader_books")
local Canvas = require("tindle_canvas")
local Get = require("coreader_bookget")
local Head = require("tindle_head")
local Index = require("folyux_index")
local Page = require("folyux_page")
local Scene = require("tindle_scene")
local Shelves = require("tindle_shelves")
local UI = require("folyux_ui")
local util = require("util")
local px = Scene.px

local M = 48           -- the margin
local AT_ONCE = 3      -- shelves on a page
local ROW = 172        -- height of a line of the answer to a search
local PER_SHELF = 5

local function sizeText(bytes)
    if not bytes or bytes <= 0 then return nil end
    return bytes >= 950000 and ("%.1f MB"):format(bytes / 1048576) or math.max(1, math.floor(bytes / 1024 + 0.5)) .. " KB"
end

-- the folder the library reads; made if there is none
local function folder()
    local first = Index.folders()[1]
    if first then return first end
    local dir = Index.base() .. "/Books"
    require("libs/libkoreader-lfs").mkdir(dir)
    return dir
end

-- The file of a book that is on the Kindle already, or nil.
local function onKindle(book)
    local file = Get.file(book, folder())
    if Get.has(file) then return file end
    local same = require("coreader_server").sameTitle
    for _, b in ipairs(Index.load()) do
        local theirs, ours = Index.author(b), book.author
        if same(Index.title(b), book.title) and (not theirs or not ours or theirs:match("(%S+)$") == ours:match("(%S+)$")) and Get.has(b.file) then return b.file end
    end
end

------------------------------------------------------------------ one book

local Detail = Page:extend{ name = "immersive_get_book", title = "Get books", book = nil, trouble = nil, asked = false }

function Detail:opened()
    Get.about(self.book, function(ok, word)
        if self.closed then return end
        self.asked = true
        self.trouble = not ok and (word == "none" and "There is no EPUB of this one." or Books.WHY[word] or Books.WHY.error) or nil
        self:refresh()
        if Get.part(self.book, folder()) ~= nil then self:follow() end
    end)
end

function Detail:fetch()
    self.trouble = nil
    Get.get(self.book, folder(), function(word, file)
        if word == "ok" then
            -- it stands in the library from now on, also when this page is closed already
            Index.update(function()
                local home = require("folyux_home").instance
                if home then home:refreshIfChanged() end
            end)
        end
        if self.closed then
            UI.message(word == "ok" and "“" .. self.book.title .. "” is in your library." or "“" .. self.book.title .. "” was not fetched. " .. (Books.WHY[word] or Books.WHY.error), 4)
            return
        end
        self.trouble = word ~= "ok" and word ~= "exists" and (Books.WHY[word] or Books.WHY.error) or nil
        self:refresh()
    end)
    self:refresh()
    self:follow()
end

-- While it comes only the bar moves.
function Detail:follow()
    UIManager:scheduleIn(1, function()
        if self.closed or Get.part(self.book, folder()) == nil then return end
        local c, bar = self.canvas, self.bar
        if c and c.bb and bar then
            self:progress(c, bar)
            UIManager:setDirty(self, function()
                return "ui", require("ui/geometry"):new{ x = c.area.x + bar.x, y = c.area.y + bar.y, w = bar.w, h = bar.h }
            end)
        end
        self:follow()
    end)
end

function Detail:progress(c, bar)
    local part, here = Get.part(self.book, folder())
    c:rect(bar.x, bar.y, bar.w, bar.h, 0xE8, 30)
    if part and part > 0.06 then c:rect(bar.x, bar.y, bar.w * part, bar.h, 0xBB, 30) end
    c:text(part and ("%d%%"):format(math.floor(part * 100)) or here and here > 0 and sizeText(here) or "Starting…", bar.x + bar.w / 2, bar.y + bar.h / 2 + px(14), 38, { face = "strong", align = "center" })
end

function Detail:read(file)
    local home = require("folyux_home").instance
    self:closeAll()
    if home then home:read(file) else require("immersive_compat").openFile(self.ui, file) end
end

function Detail:build(width, height)
    local book = self.book
    self.canvas = Canvas:new{ width = width, height = height, left = math.floor((Screen:getWidth() - width) / 2),
        tapped = function(what, arg) if what == "get" then self:fetch() elseif what == "read" then self:read(arg) end end,
        draw = function(c)
            local x, tall = px(M), px(540)
            local cw = math.floor(tall * 2 / 3)
            local floor = px(24) + tall
            Shelves.cover(c, book, x, floor, cw, tall)
            Shelves.board(c, floor, 0, 0, 0)
            local tx, tw, y = x + cw + px(46), c.W - x - cw - px(46) - x, px(24)
            y = y + c:para(Shelves.short(book.title), tx, y, tw, 52, 4, { face = "display", tone = 0x11 }) + px(10)
            if book.author then y = y + c:para(book.author, tx, y, tw, 34, 2, { tone = 0x44 }) + px(16) end
            local facts = { Books.SITES[book.site], book.year and tostring(book.year), sizeText(book.size) }
            local said = {}
            for i = 1, 3 do if facts[i] then said[#said + 1] = facts[i] end end
            y = y + c:para(table.concat(said, "  ·  "), tx, y, tw, 28, 2, { tone = 0x66 }) + px(8)
            if book.scan then y = y + c:para("Read from a scan by a machine, so expect some wrong letters.", tx, y, tw, 26, 2, { tone = 0x66 }) end
            local by, bh, file = floor - px(100), px(88), onKindle(book)
            self.bar = nil
            local function press(label, icon, what, arg)
                c:rect(tx, by, tw, bh, 0x33, 30)
                local w = c:text(label, 0, 0, 38, { face = "strong", measure = true })
                local left = tx + (tw - w - px(56)) / 2
                c:icon(icon, left + px(20), by + bh / 2, 42, 255)
                c:text(label, left + px(56), by + bh / 2 + px(14), 38, { face = "strong", tone = 255 })
                c:hit(tx, by - px(8), tw, bh + px(16), what, arg)
            end
            if Get.part(book, folder()) ~= nil then
                self.bar = { x = math.floor(tx), y = math.floor(by), w = math.floor(tw), h = bh }
                self:progress(c, self.bar)
            elseif file then
                c:text("In your library", tx, by - px(24), 28, { tone = 0x55 })
                press("Read", "i-book", "read", file)
            elseif self.trouble then
                c:para(self.trouble, tx, by - px(76), tw, 28, 2, { tone = 0x22 })
                if book.epub then press("Try again", "../icons/download", "get") end
            elseif not self.asked then c:text("Looking for the file…", tx, by + px(50), 30, { tone = 0x55 })
            else press("Get it", "../icons/download", "get") end
            y = floor + px(70)
            if book.summary then
                c:para(book.summary, x, y, c.W - 2 * x, 34, math.max(1, math.floor((height - y - px(80)) / px(46))), { face = "serif", line = 0.3 })
            end
            if book.rights then c:text(book.rights, x, height - px(24), 26, { tone = 0x66, width = c.W - 2 * x }) end
        end }
    return self.canvas
end

------------------------------------------------------------------ the page

local Shop = {}
Shop.__index = Shop

-- site: where a search looks: "all" or one of Books.SITES. shelf: a shelf whose books are listed.
function Shop.new(window) return setmetatable({ window = window, site = "all", shelves = {}, first = 1, page = 1, version = 0 }, Shop) end

function Shop:changed()
    self.version = self.version + 1
    if self.window.tab == "get" and not self.window.closed then self.window:refreshIfChanged() end
end

local function withCovers(self, books) Get.covers(books, function() self:changed() end) end

-- The books of a shelf to look through; own: what is new in the reader's own library.
function Shop:fill(shelf)
    if shelf.list or shelf.asking or shelf.trouble and os.time() - shelf.at < 30 then return end
    shelf.asking, shelf.trouble = true, nil
    Get.list(shelf.site, shelf.url(1), function(list, more)
        shelf.asking = nil
        shelf.at = os.time()
        if list then shelf.list, shelf.more, shelf.pages = list, more, 1
        else shelf.trouble = Books.WHY[more] or Books.WHY.error end
        self:changed()
        if list and self.shelf == shelf then self:coversOfPage()
        elseif list then withCovers(self, { unpack(list, 1, PER_SHELF) }) end
    end)
end

function Shop:racks()
    local own = Get.own()
    if not self.all or self.all.own ~= (own and own.server) then
        self.all = { own = own and own.server }
        if own then self.all[1] = { label = "New in your library", site = "own", url = function() return Books.newUrl(own.server) end } end
        for _, s in ipairs(Books.SHELVES) do self.all[#self.all + 1] = { label = s[1], site = "gutenberg", url = function(page) return Books.shelfUrl(s[2], page) end } end
    end
    return self.all
end

-- Another place to look in. Without words to look for, the own library shows what is new in it.
function Shop:look(site)
    self.site, self.first, self.page = site, 1, 1
    if self.query then return self:search(self.query) end
    self.shelf = site == "own" and self:racks()[1] or nil
    if self.shelf and os.time() - (self.shelf.at or 0) > 300 and not self.shelf.asking then self.shelf.list = nil end
    self.window:refresh()
    if self.shelf and self.shelf.list then self:coversOfPage() end
end

-- Looks for the words in every place that is wanted. The answers are shown as they come.
function Shop:search(query)
    self.query, self.shelf, self.page, self.found, self.round = query, nil, 1, {}, (self.round or 0) + 1
    local round, own = self.round, Get.own()
    self.asking, self.troubles = 0, {}
    for _, site in ipairs{ "own", "gutenberg", "archive" } do
        if (self.site == "all" or self.site == site) and (site ~= "own" or own) then
            self.asking = self.asking + 1
            Get.list(site, Books.searchUrl(site, query, 1, own and own.server), function(list, more)
                if round ~= self.round then return end
                self.asking = self.asking - 1
                if list then self.found[site] = list else self.troubles[#self.troubles + 1] = Books.SITES[site] .. ": " .. (Books.WHY[more] or Books.WHY.error) end
                self:changed()
                self:coversOfPage()
            end)
        end
    end
    self.window:refresh()
end

-- What is listed now, best first: the reader's own books, then Gutenberg's, then scans that are not there already.
function Shop:listed()
    if self.shelf then return self.shelf.list or {} end
    local out, same = {}, require("coreader_server").sameTitle
    for _, site in ipairs{ "own", "gutenberg", "archive" } do
        for _, b in ipairs(self.found and self.found[site] or {}) do
            local double = false
            if site == "archive" then
                for _, o in ipairs(out) do if same(o.title, b.title) and (not o.author or not b.author or o.author:match("(%S+)$") == b.author:match("(%S+)$")) then double = true break end end
            end
            if not double then out[#out + 1] = b end
        end
    end
    return out
end

function Shop:coversOfPage()
    local list, per, books = self:listed(), self.per or 6, {}
    for i = (self.page - 1) * per + 1, math.min(#list, self.page * per) do books[#books + 1] = list[i] end
    withCovers(self, books)
end

function Shop:ask()
    local dialog
    dialog = InputDialog:new{
        title = "Find a book", input = self.query or "", input_hint = "Title or author",
        buttons = { {
            { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Search", is_enter_default = true, callback = function()
                local text = util.trim(dialog:getInputText())
                if text == "" then return end
                UIManager:close(dialog)
                self:search(text)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- The reader's own library: its address, name and password are typed here, and stay on the Kindle.
function Shop:signIn(why, given)
    local known = given or Get.own() or {}
    local dialog
    local function close() UIManager:close(dialog) end
    local buttons = { { text = "Cancel", id = "close", callback = close } }
    if Get.own() then buttons[2] = { text = "Forget it", callback = function() close(); Get.keepOwn(nil); self:look("all") end } end
    buttons[#buttons + 1] = { text = "Connect", callback = function()
        local f = dialog:getFields()
        local conf = { server = Books.ownAddress(f[1]), name = util.trim(f[2]), password = f[3] }
        if not conf.server then return UI.message(Books.WHY.setup) end
        close()
        UI.message("Asking your library…", 1)
        Get.try(conf, function(word)
            if word == "ok" then
                return self:look("own")
            end
            self:signIn(word == "setup" and "There is no catalogue at this address." or Books.WHY[word] or Books.WHY.error, conf)
        end)
    end }
    dialog = require("ui/widget/multiinputdialog"):new{
        title = "Your library",
        fields = {
            { description = why or "Calibre-Web, or Calibre's own server.\nThe password is kept on this Kindle.", text = known.server or Get.suggest(), hint = Get.HINT },
            { text = known.name or "", hint = "User name" },
            { text = known.password or "", hint = "Password", text_type = "password" },
        },
        focused_field_idx = 2, buttons = { buttons },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

------------------------------------------------------------------ drawing

function Shop:compose(c)
    local W, H, m = c.W, c.H, px(M)
    local stand = Head.hills(c, px(140), px(64), 75)
    Head.corner(c, W > H and self.window:recent(1)[1] or nil)
    local wide = c:text("Get books", m - px(3), px(130), 88, { face = "display" })
    stand("round", m + wide + px(90), 66)
    stand("round", m + wide + px(136), 48)
    -- the field to search in
    local y, h = px(210), px(76)
    Scene.round(c.bb, m, y, W - 2 * m, h, px(38), 0x33, px(3))
    c:icon("../icons/search", m + px(48), y + h / 2, 42, 0x33)
    c:text(self.query or "Title or author", m + px(88), y + px(50), 36, { tone = self.query and 0x11 or 0x77, width = W - 2 * m - px(190) })
    c:hit(m, y - px(6), W - 2 * m, h + px(12), "ask")
    if self.query then
        c:icon("../icons/close", W - m - px(50), y + h / 2, 36, 0x33)
        c:hit(W - m - px(100), y - px(6), px(100), h + px(12), "clear")
    end
    -- where to look
    y = y + h + px(16)
    local x = m
    if self.shelf and self.shelf.site ~= "own" then
        local w = c:text("‹  " .. self.shelf.label, m, y + px(44), 38, { face = "display", tone = 0x11 })
        c:hit(0, y - px(6), m + w + px(40), px(70), "clear")
    else for _, s in ipairs{ { "all", "All" }, { "gutenberg", "Gutenberg" }, { "archive", "Internet Archive" }, { "own", "Your library" }, { "server", "Audiobookshelf ›" } } do
        local on = s[1] == self.site
        local w = c:text(s[2], 0, 0, 29, { measure = true, face = on and "strong" or nil }) + px(40)
        if on then c:rect(x, y, w, px(58), 0xDD, 29) end
        c:text(s[2], x + px(20), y + px(39), 29, { face = on and "strong" or nil, tone = on and 0x11 or 0x55 })
        c:hit(x, y - px(6), w, px(70), "site", s[1])
        x = x + w + px(4)
    end end
    y = y + px(66)
    if self.query or self.shelf then return self:rows(c, y + px(8)) end
    if self.site == "archive" then
        c:para("Old books that somebody scanned, up to about " .. Books.freeUntil() .. ". Tap the field above and type a title or an author.", m, y + px(48), W - 2 * m, 36, 6, { face = "serif", line = 0.3 })
        Shelves.plank(c, { things = {}, room = W - 2 * m }, 2, y + px(338), m, W - 2 * m)
        return
    end
    -- shelves to look through
    local racks, step = self:racks(), px(Shelves.LABEL + Shelves.STEP)
    local fit = math.max(1, math.min(AT_ONCE, math.floor((H - y) / step)))
    self.fit = fit
    self.first = math.max(1, math.min(self.first, #racks))
    local gap = math.floor((W - 2 * m - PER_SHELF * px(200)) / (PER_SHELF - 1))
    for i = self.first, math.min(#racks, self.first + fit - 1) do
        local rack = racks[i]
        self:fill(rack)
        local plank = { label = rack.label, things = {}, room = 0 }
        for n = 1, math.min(PER_SHELF, #(rack.list or {})) do
            local b = rack.list[n]
            plank.things[n] = { kind = "front", item = b, name = Shelves.short(b.title), x = (n - 1) * (px(200) + gap), w = px(200), gap = gap }
        end
        if not rack.list then plank.room = W - 2 * m end
        local w = rack.list and c:text("More ›", W - m, y + px(34), 30, { align = "right", tone = 0x55 }) or 0
        if rack.list then c:hit(W - m - w - px(40), y - px(8), w + px(40) + m, px(56), "rack", i)
        else c:text(rack.trouble or "Looking…", m, y + px(110), 32, { tone = 0x66 }) end
        y = Shelves.plank(c, plank, i, y, m, W - 2 * m)
    end
    local at = W - m
    for _, s in ipairs{ { self.first + fit <= #racks, "More shelves ›", fit }, { self.first > 1, "‹ Back", -fit } } do
        if s[1] then
            local w = c:text(s[2], at, px(136), 30, { align = "right", tone = 0x55 })
            c:hit(at - w - px(20), px(90), w + px(40), px(76), "racks", s[3])
            at = at - w - px(50)
        end
    end
end

-- The answer to a search, or all of one shelf.
function Shop:rows(c, y)
    local W, H, m = c.W, c.H, px(M)
    if self.shelf then self:fill(self.shelf) end
    local list = self:listed()
    local foot = px(70)
    self.per = math.max(1, math.floor((H - y - foot) / px(ROW)))
    self.pages = math.max(1, math.ceil(#list / self.per))
    self.page = math.min(self.page, self.pages)
    if #list == 0 then
        local text = self.shelf and (self.shelf.trouble or self.shelf.list and "There is nothing here yet." or "Looking…") or (self.asking or 0) > 0 and "Looking…" or #self.troubles > 0 and table.concat(self.troubles, "\n")
            or self.site == "own" and "Nothing found in your library."
            or "Nothing found. The free sites only have books that are out of copyright, up to about " .. Books.freeUntil() .. ". Newer ones can come from your own library or Audiobookshelf."
        c:para(text, m, y + px(40), W - 2 * m, 36, 6, { face = "serif", line = 0.3 })
        Shelves.plank(c, { things = {}, room = W - 2 * m }, 2, y + px(330), m, W - 2 * m)
        return
    end
    for i = (self.page - 1) * self.per + 1, math.min(#list, self.page * self.per) do
        local b = list[i]
        local ch = px(ROW - 26)
        local cw = math.floor(ch * 2 / 3)
        Shelves.cover(c, b, m, y + ch, cw, ch)
        local tx = m + cw + px(30)
        local state = onKindle(b) and "In your library" or Get.part(b, folder()) ~= nil and "On its way" or "Get ›"
        local right = c:text(state, W - m, y + px(84), 30, { align = "right", face = state == "Get ›" and "strong" or nil, tone = state == "Get ›" and 0x11 or 0x66 })
        local tw = W - m - right - px(24) - tx
        c:text(b.title, tx, y + px(46), 36, { face = "display", width = tw, tone = 0x11 })
        if b.author then c:text(b.author, tx, y + px(88), 30, { width = tw, tone = 0x44 }) end
        c:text(Books.SITES[b.site] .. (b.year and "  ·  " .. b.year or "") .. (b.scan and "  ·  scan" or ""), tx, y + px(126), 26, { width = tw, tone = 0x77 })
        c:rect(m, y + px(ROW - 12), W - 2 * m, 1, 0xBB)
        c:hit(0, y - px(4), W, px(ROW), "book", b)
        y = y + px(ROW)
    end
    local base = H - px(24)
    if self.pages > 1 then
        c:text(self.page .. " of " .. self.pages, W / 2, base, 30, { align = "center" })
        for _, s in ipairs{ { -1, "‹", W / 2 - px(150) }, { 1, "›", W / 2 + px(150) } } do
            local can = self.page + s[1] >= 1 and self.page + s[1] <= self.pages
            c:text(s[2], s[3], base + px(4), 54, { align = "center", tone = can and 0x11 or 0xBB })
            if can then c:hit(s[3] - px(70), base - px(56), px(140), px(80), "page", s[1]) end
        end
    end
    if self.query and (self.asking or 0) == 0 and #self.troubles > 0 then
        c:text(#self.troubles > 1 and #self.troubles .. " places did not answer" or self.troubles[1]:match("^[^:]+") .. " did not answer", m, base, 26, { tone = 0x66, width = W / 2 - px(230) - m })
    end
    if self.query and (self.asking or 0) > 0 then c:text("Still looking…", W - m, base, 28, { align = "right", tone = 0x66 })
    elseif self.shelf and self.shelf.more and self.page == self.pages then
        local w = c:text(self.shelf.asking and "Looking…" or "More books ›", W - m, base, 30, { align = "right", tone = 0x55 })
        c:hit(W - m - w - px(30), base - px(56), w + px(30) + m, px(80), "more")
    end
end

function Shop:build(width, height)
    return Canvas:new{ width = width, height = height, left = math.floor((Screen:getWidth() - width) / 2),
        draw = function(c) self:compose(c) end, tapped = function(what, arg) self:tapped(what, arg) end }
end

function Shop:tapped(what, arg)
    local window = self.window
    if what == "ask" then self:ask()
    elseif what == "clear" then self:back()
    elseif what == "front" or what == "book" then Page.show(Detail, { ui = window.ui, book = arg })
    elseif what == "page" then self:turn(arg)
    elseif what == "racks" then self.first = math.max(1, self.first + arg); window:refresh()
    elseif what == "rack" and self:racks()[arg].site == "own" then self:look("own")
    elseif what == "rack" then
        self.shelf, self.page = self:racks()[arg], 1
        window:refresh()
        self:coversOfPage()
    elseif what == "more" then self:moreOfShelf()
    elseif what == "site" then
        if arg == "server" then return require("immersive_server").open(window.ui) end
        if arg == "own" and (not Get.own() or self.site == "own") then return self:signIn() end -- tapped again: to change it
        self:look(arg)
    else window:headTapped(what, arg) end
end

-- The next 25 books of a shelf.
function Shop:moreOfShelf()
    local shelf = self.shelf
    if not shelf or shelf.asking then return end
    shelf.asking = true
    local page = (shelf.pages or 1) + 1
    self:changed()
    Get.list(shelf.site, shelf.url(page), function(list, more)
        shelf.asking = nil
        local known = {}
        for _, b in ipairs(shelf.list) do known[b.id] = true end
        local new = 0
        for _, b in ipairs(list or {}) do if not known[b.id] then shelf.list[#shelf.list + 1] = b; new = new + 1 end end
        shelf.pages, shelf.more = page, list ~= nil and more and new > 0
        if new > 0 and self.shelf == shelf then self.page = self.page + 1 end
        self:changed()
        self:coversOfPage()
    end)
end

function Shop:turn(by)
    if not (self.query or self.shelf) then
        local first = self.first + by * (self.fit or 1)
        if first < 1 or first > #self:racks() then return end
        self.first = first
        return self.window:refresh()
    end
    local page = math.max(1, math.min(self.pages or 1, self.page + by))
    if page == self.page then return end
    self.page = page
    self.window:refresh()
    self:coversOfPage()
end

-- Out of a search or a shelf, back to all shelves.
function Shop:back()
    if not (self.query or self.shelf) then return false end
    local site = self.query and self.site or "all" -- first the words go, then the place
    self.query, self.shelf, self.found, self.round = nil, nil, nil, (self.round or 0) + 1
    self.site, self.page = site, 1
    if site == "own" then self:look(site) else self.window:refresh() end
    return true
end
function Shop:opened() Get.sweep() end
function Shop:content() return "get" .. self.version end

return Shop
