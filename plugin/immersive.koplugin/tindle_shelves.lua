--[[
The library as a bookcase. What is being read stands face out at the top; everything else has its spine to you, so
that a whole library fits on a page or two. From Tindle OS by tejalgoyal2, AGPL-3.0, shelves.lua; its books are ours.
]]
local Blitbuffer = require("ffi/blitbuffer")
local ffi = require("ffi")
local md5 = require("ffi/sha2").md5
local Canvas = require("tindle_canvas")
local Covers = require("folyux_covers")
local Index = require("folyux_index")
local Listen = require("immersive_listen")
local Scene = require("tindle_scene")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local px = Scene.px

local Shelves = {}
local RISE, PLANK, FRONT_W, FRONT_H, FACE_OUT = 318, 22, 200, 300, 4

function Shelves.short(t)
    local s = (t:match("^(.-):%s") or t):gsub("%s*%(.-%)%s*$", ""):gsub("%s*%[.-%]%s*$", "")
    return s ~= "" and s or t
end

-- Hand it a title, get the same looks every time.
local function looks(name)
    local h = md5(name)
    local function n(i) return tonumber(h:sub(i, i + 1), 16) end
    local tones = { 0x22, 0x33, 0x55, 0x66, 0x88, 0xAA, 0xCC, 0xEE, 0xFF }
    return { tone = tones[n(1) % #tones + 1], tall = n(3) % 40, trim = n(5) % 6, seed = n(7) + 1 }
end

-- Lays books out on planks. room: the width of a plank. sections: { label, front, items }, front for face out.
function Shelves.planks(sections, room)
    local planks, plank, left = {}, nil, 0
    for _, section in ipairs(sections) do
        for i, b in ipairs(section.items) do
            local name = Shelves.short(Index.title(b))
            local t = section.front and { kind = "front", w = px(FRONT_W), gap = px(66) }
                or { kind = "spine", gap = px(5), w = px(60 + math.min(36, (b.size or 0) / 90000) + math.max(0, math.min(14, #name - 20))) }
            t.item, t.name = b, name
            if i == 1 and section.label or not plank or t.w > left then
                plank = { things = {}, label = i == 1 and section.label or nil }
                left = room
                planks[#planks + 1] = plank
            end
            t.x = room - left
            left = left - t.w - t.gap
            plank.things[#plank.things + 1], plank.room = t, left
        end
    end
    return planks
end

-- For the page of all books. face_out: "some" for the ones being read, four of them at most, or "all". last: when each
-- file was read last, to know which four.
function Shelves.layout(items, room, face_out, last)
    if face_out == "all" then return Shelves.planks({ { front = true, items = items } }, room) end
    local fronts, rest = {}, {}
    for _, b in ipairs(items) do if face_out and b.status == "reading" then fronts[#fronts + 1] = b end end
    table.sort(fronts, function(a, b)
        local x, y = last and last[a.file] or 0, last and last[b.file] or 0
        if x ~= y then return x > y end
        return a.file < b.file
    end)
    local shown = {}
    for i = #fronts, 1, -1 do if i > FACE_OUT then table.remove(fronts, i) else shown[fronts[i]] = true end end
    for _, b in ipairs(items) do if not shown[b] then rest[#rest + 1] = b end end
    return Shelves.planks({ { label = #rest > 0 and "Reading now" or nil, front = true, items = fronts },
        { label = #fronts > 0 and "On the shelves" or nil, items = rest } }, room)
end

-- Words up the back of a book: written flat, then turned on their side. Long titles take two
-- lines when the book is thick enough, and shrink a little before they're cut.
local function upright(c, text, x, y, w, h, size, tone, back)
    local function long(str, sz)
        local t = TextWidget:new{ text = str, face = Canvas.face("display", sz), padding = 0 }
        local n = t:getSize().w
        t:free()
        return n
    end
    local lines = { text }
    while size > 20 and long(text, size) > h do
        if w > px(size) * 2.3 then -- room for two: break where the halves come out most even
            local best, a, b
            for at in text:gmatch("()%s") do
                local l, r = text:sub(1, at - 1), text:sub(at + 1)
                local worst = math.max(long(l, size), long(r, size))
                if not best or worst < best then best, a, b = worst, l, r end
            end
            if best and best <= h then lines = { a, b } break end
        end
        size = size - 2
    end
    local high = px(size) * 1.12
    for i, str in ipairs(lines) do
        local t = TextWidget:new{ text = str, face = Canvas.face("display", size), padding = 0, max_width = math.floor(h), fgcolor = Blitbuffer.COLOR_WHITE }
        local tw, th = t:getSize().w, t:getSize().h
        local flat = Blitbuffer.new(math.max(1, tw), math.max(1, th), Blitbuffer.TYPE_BB8)
        t:paintTo(flat, 0, 0)
        t:free()
        -- The first line is on the right once it's turned.
        local left, top = math.floor(x + w / 2 + ((#lines + 1) / 2 - i) * high - th / 2), math.floor(y + (h - tw) / 2)
        for fx = 0, tw - 1 do
            local line = top + fx
            if line >= 0 and line < c.H then
                local out = ffi.cast("uint8_t *", c.bb:getPixelP(0, line))
                for fy = 0, th - 1 do
                    local a, to = flat:getPixelP(fx, fy)[0].a, left + th - 1 - fy
                    if a > 0 and to >= 0 and to < c.W then out[to] = math.floor((back + (tone - back) * a / 255) / 17 + 0.5) * 17 end
                end
            end
        end
        flat:free()
    end
end

local function outline(c, x, y, w, h, seed)
    Scene.stroke(c.bb, { { x, y + h }, { x + px(1), y }, { x + w, y + px(1) }, { x + w - px(1), y + h } }, px(4), 0x22, seed, px(1.4))
end

local function spine(c, t, x, floor)
    local l = looks(t.name)
    local h, w = px(264 + l.tall), t.w
    local y, dark = floor - h, l.tone < 0x99
    c:rect(x, y, w, h, l.tone, 5)
    local line = dark and 0xDD or 0x44
    if l.trim == 1 or l.trim == 4 then for _, at in ipairs{ 0.07, 0.11, 0.87, 0.91 } do c:rect(x + px(4), y + h * at, w - px(8), px(3), line) end
    elseif l.trim == 2 then for i = 0, 3 do c:rect(x + w / 2 - px(4), y + h * 0.86 + i * px(9) - px(2), px(8), px(5), line, 3) end
    elseif l.trim == 3 then c:rect(x + px(6), y + px(12), w - px(12), px(18), line, 4)
    elseif l.trim == 5 then Scene.stroke(c.bb, { { x + px(8), y + h - px(34) }, { x + w / 2, y + h - px(20) }, { x + w - px(8), y + h - px(34) } }, px(3), line, l.seed, px(1)) end
    outline(c, x, y, w, h, l.seed)
    upright(c, t.name, x + px(4), y + h * 0.13, w - px(8), h * 0.73, 30, dark and 255 or 0x11, l.tone)
    if t.item.status == "complete" then Scene.stand(c.bb, "i-check", x + w / 2, y - px(4), px(30), 0x55, 255) end
end

-- The cover of a book that is not on the Kindle, from a small picture that was fetched. Kept as it is drawn.
local kept, order = {}, {}
function Shelves.picture(book, w, h)
    local file, there = require("coreader_bookget").cover(book)
    if not there then return nil end
    local key = file .. w .. "x" .. h
    if not kept[key] then
        local ok, bb = pcall(function() return require("ui/renderimage"):renderImageFile(file, false, w, h) end)
        if not ok or not bb then return nil end
        local grey = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
        grey:fill(Blitbuffer.COLOR_WHITE)
        local k = math.min(w / bb:getWidth(), h / bb:getHeight())
        if math.abs(k - 1) > 0.01 then bb = require("ui/renderimage"):scaleBlitBuffer(bb, math.max(1, math.floor(bb:getWidth() * k)), math.max(1, math.floor(bb:getHeight() * k)), true) end
        grey:blitFrom(bb, math.floor((w - bb:getWidth()) / 2), math.floor((h - bb:getHeight()) / 2), 0, 0, bb:getWidth(), bb:getHeight())
        bb:free()
        kept[key], order[#order + 1] = grey, key
        if #order > 40 then
            local old = table.remove(order, 1)
            kept[old]:free()
            kept[old] = nil
        end
    end
    return kept[key]:copy()
end

-- A cover standing on a shelf, w wide and h high. A book without one gets a plain one with its title and a drawing.
function Shelves.cover(c, book, x, floor, w, h, wanted)
    local name = Shelves.short(Index.title(book))
    local l, y = looks(name), floor - h
    local bb, missing
    if book.file then bb, missing = Covers.get(book.file, w, h) elseif book.cover then bb = Shelves.picture(book, w, h) end
    if missing and wanted then wanted[#wanted + 1] = { book.file, w, h } end
    if bb then
        c:rect(x, y, w, h, 0xDD)
        c.bb:blitFrom(bb, x + math.floor((w - bb:getWidth()) / 2), y + math.floor((h - bb:getHeight()) / 2), 0, 0, bb:getWidth(), bb:getHeight())
        bb:free()
    else
        local dark = l.tone < 0x99
        local ink, k = dark and 255 or 0x11, w / px(FRONT_W)
        c:rect(x, y, w, h, l.tone)
        Scene.round(c.bb, x + px(10), y + px(10), w - px(20), h - px(20), 0, ink, px(2))
        c:para(name, x + px(18), y + px(24) * k, w - px(36), 27 * k, 4, { face = "display", align = "center", tone = ink, back = l.tone })
        Scene.rest(c.bb, ({ "d-cat", "d-star", "d-plant", "d-leaf", "d-globe", "d-mug" })[l.seed % 6 + 1], x + w / 2, floor - px(50) * k, px(96) * k, ink, l.tone)
        local author = Index.author(book) or book.author
        if author then c:text(author, x + w / 2, floor - px(24) * k, 16 * k, { align = "center", tone = ink, width = w - px(36) }) end
    end
    outline(c, x, y, w, h, l.seed)
    -- a bookmark hanging out, as far down as you've read
    local read = book.status == "reading" and Listen.part(book.file, book.percent) or 0
    if read > 0 then
        local bw = px(26) * (w > px(FRONT_W) and 1.25 or 1)
        local bx, len = x + w - bw - px(22), px(40) + (h - px(70)) * math.min(1, read)
        c:rect(bx, y - px(8), bw, len, 255, 3)
        c:rect(bx + px(3), y - px(8), bw - px(6), len - px(3), 0x55, 3)
    end
end
local function front(c, t, x, floor, wanted) Shelves.cover(c, t.item, x, floor, px(FRONT_W), px(FRONT_H), wanted) end

local DOODLES = { "d-plant", "d-cat", "d-lamp", "d-globe", "d-mug", "d-clock" }

Shelves.LABEL, Shelves.STEP = 44, RISE + PLANK + 8

-- How many planks fit, for a height. The first one may have a label, and so may the second.
function Shelves.fit(height) return math.max(1, math.floor((height - px(96)) / px(Shelves.STEP))) end

-- The board, drawn by hand, and in what room is left on it whoever lives here.
function Shelves.board(c, floor, i, edge, room)
    local x, n = edge, 0
    while room > px(190) and n < 2 do
        local w = Scene.rest(c.bb, DOODLES[((i * 2 + n) * 5 + 1) % #DOODLES + 1], x - px(76), floor + px(3), px(150), 0x44, 255)
        x, room, n = x - w - px(60), room - w - px(120), n + 1
    end
    c:rect(0, floor, c.W, px(PLANK), 0xEE)
    Scene.stroke(c.bb, { { -5, floor + px(2) }, { c.W * 0.35, floor + px(1) }, { c.W * 0.7, floor + px(3) }, { c.W + 5, floor + px(1) } }, px(4), 0x33, i, px(1.2))
    Scene.stroke(c.bb, { { -5, floor + px(PLANK) }, { c.W * 0.5, floor + px(PLANK + 1) }, { c.W + 5, floor + px(PLANK - 1) } }, px(4), 0x33, i + 9, px(1.2))
    Scene.stroke(c.bb, { { c.W * (0.15 + i % 3 * 0.2), floor + px(PLANK) * 0.55 }, { c.W * (0.32 + i % 3 * 0.2), floor + px(PLANK) * 0.5 } }, px(2), 0xAA, i + 3, px(1))
end

-- One plank with its books, its upper edge at y. Says where the next one begins.
function Shelves.plank(c, p, i, y, side, width, wanted)
    if p.label then
        c:text(p.label, side, y + px(34), 30, { tone = 0x55 })
        y = y + px(Shelves.LABEL)
    end
    local floor = y + px(RISE)
    for _, t in ipairs(p.things) do
        local x = side + t.x
        if t.kind == "front" then front(c, t, x, floor, wanted) else spine(c, t, x, floor) end
        c:hit(x - px(3), y, t.w + math.min(t.gap, px(20)), px(RISE + PLANK), t.kind, t.item)
    end
    Shelves.board(c, floor, i, side + width, p.room or width)
    return floor + px(PLANK + 8)
end

-- One page of the bookcase. o: width, height, planks, from (the first plank), count, wanted, tapped(kind, book), held(kind, book)
function Shelves.page(o)
    local side = math.floor((Screen:getWidth() - o.width) / 2)
    return Canvas:new{ width = o.width, height = o.height, left = side, tapped = o.tapped, held = o.held, draw = function(c)
        local y = 0
        for i = o.from, math.min(#o.planks, o.from + o.count - 1) do y = Shelves.plank(c, o.planks[i], i, y, side, o.width, o.wanted) end
    end }
end

return Shelves
