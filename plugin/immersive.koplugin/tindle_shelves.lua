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

-- Lays the books out on planks. room: the width of a plank. face_out: "some" for the ones being read, four of them at
-- most, or "all". last: when each file was read last, to know which four.
function Shelves.layout(items, room, face_out, last)
    local planks, plank, left = {}, nil, 0
    local function put(t, label)
        if not plank or t.w > left or label then
            plank = { things = {}, label = label }
            left = room
            planks[#planks + 1] = plank
        end
        t.x = room - left
        left = left - t.w - t.gap
        plank.things[#plank.things + 1], plank.room = t, left
    end
    local fronts, rest = {}, {}
    if face_out == "all" then fronts = items
    else
        for _, b in ipairs(items) do if face_out and b.status == "reading" then fronts[#fronts + 1] = b end end
        table.sort(fronts, function(a, b)
            local x, y = last and last[a.file] or 0, last and last[b.file] or 0
            if x ~= y then return x > y end
            return a.file < b.file
        end)
        local shown = {}
        for i = #fronts, 1, -1 do if i > FACE_OUT then table.remove(fronts, i) else shown[fronts[i]] = true end end
        for _, b in ipairs(items) do if not shown[b] then rest[#rest + 1] = b end end
    end
    for i, b in ipairs(fronts) do
        put({ kind = "front", item = b, name = Shelves.short(Index.title(b)), w = px(FRONT_W), gap = px(66) }, i == 1 and #rest > 0 and "Reading now" or nil)
    end
    for i, b in ipairs(rest) do
        local name = Shelves.short(Index.title(b))
        put({ kind = "spine", item = b, name = name, gap = px(5),
            w = px(60 + math.min(36, (b.size or 0) / 90000) + math.max(0, math.min(14, #name - 20))) }, i == 1 and #fronts > 0 and "On the shelves" or nil)
    end
    return planks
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

local function front(c, t, x, floor, wanted)
    local w, h = px(FRONT_W), px(FRONT_H)
    local y = floor - h
    local bb, missing = Covers.get(t.item.file, w, h)
    if missing then wanted[#wanted + 1] = { t.item.file, w, h } end
    c:rect(x, y, w, h, 0x55)
    if bb then
        c.bb:blitFrom(bb, x + math.floor((w - bb:getWidth()) / 2), y + math.floor((h - bb:getHeight()) / 2), 0, 0, bb:getWidth(), bb:getHeight())
        bb:free()
    else c:text(t.name, x + w / 2, y + h / 2, 30, { face = "display", tone = 255, align = "center", width = w - px(20) }) end
    outline(c, x, y, w, h, looks(t.name).seed)
    -- a bookmark hanging out, as far down as you've read
    local read = t.item.status == "reading" and Listen.part(t.item.file, t.item.percent) or 0
    if read > 0 then
        local bx, len = x + w - px(48), px(40) + (h - px(70)) * math.min(1, read)
        c:rect(bx, y - px(8), px(26), len, 255, 3)
        c:rect(bx + px(3), y - px(8), px(20), len - px(3), 0x66, 3)
    end
end

local DOODLES = { "d-plant", "d-cat", "d-lamp", "d-globe", "d-mug", "d-clock" }

-- How many planks fit, for a height. The first one may have a label, and so may the second.
function Shelves.fit(height) return math.max(1, math.floor((height - px(96)) / px(RISE + PLANK + 8))) end

-- One page of the bookcase. o: width, height, planks, from (the first plank), count, wanted, tapped(kind, book), held(kind, book)
function Shelves.page(o)
    local side = math.floor((Screen:getWidth() - o.width) / 2)
    return Canvas:new{ width = o.width, height = o.height, left = side, tapped = o.tapped, held = o.held, draw = function(c)
        local y = 0
        for i = o.from, math.min(#o.planks, o.from + o.count - 1) do
            local p = o.planks[i]
            if p.label then
                c:text(p.label, side, y + px(34), 30, { tone = 0x55 })
                y = y + px(44)
            end
            local floor = y + px(RISE)
            for _, t in ipairs(p.things) do
                local x = side + t.x
                if t.kind == "front" then front(c, t, x, floor, o.wanted) else spine(c, t, x, floor) end
                c:hit(x - px(3), y, t.w + math.min(t.gap, px(20)), px(RISE + PLANK), t.kind, t.item)
            end
            -- What's left of the shelf belongs to whoever lives here.
            local room, x, n = p.room, side + o.width, 0
            while room > px(190) and n < 2 do
                local w = Scene.rest(c.bb, DOODLES[((i * 2 + n) * 5 + 1) % #DOODLES + 1], x - px(76), floor + px(3), px(150), 0x44, 255)
                x, room, n = x - w - px(60), room - w - px(120), n + 1
            end
            -- The plank, drawn by hand.
            c:rect(0, floor, c.W, px(PLANK), 0xEE)
            Scene.stroke(c.bb, { { -5, floor + px(2) }, { c.W * 0.35, floor + px(1) }, { c.W * 0.7, floor + px(3) }, { c.W + 5, floor + px(1) } }, px(4), 0x33, i, px(1.2))
            Scene.stroke(c.bb, { { -5, floor + px(PLANK) }, { c.W * 0.5, floor + px(PLANK + 1) }, { c.W + 5, floor + px(PLANK - 1) } }, px(4), 0x33, i + 9, px(1.2))
            y = floor + px(PLANK + 8)
        end
    end }
end

return Shelves
