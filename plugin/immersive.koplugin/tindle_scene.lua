--[[
Ink landscapes: a month as hills, one for each week. From Tindle OS (github.com/tejalgoyal2/tindle-os) by
tejalgoyal2, AGPL-3.0, scene.lua. Changed for Immersive Reader: one look, no store of its own (what was read on
a day is given to it), and what it keeps on disk is in KOReader's cache folder.

It's worked out once per state and kept on disk, because this is a slow machine.
]]
local Blitbuffer = require("ffi/blitbuffer")
local RenderImage = require("ui/renderimage")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local DataStorage = require("datastorage")
local Screen = require("device").screen

local floor, max, min, sin, sqrt, pi = math.floor, math.max, math.min, math.sin, math.sqrt, math.pi
local Scene = {}

local HERE, VERSION = "plugins/immersive.koplugin/tindle/", 1
local function look() return require("tindle_valley") end

-- Sizes are given for a 1264-wide screen and scaled to the real one.
function Scene.px(n) return floor(n * min(Screen:getWidth(), Screen:getHeight()) / 1264 + 0.5) end
local px = Scene.px
local function row(bb, y) return ffi.cast("uint8_t *", bb:getPixelP(0, y)) end
Scene.row = row
function Scene.line(W) return ffi.new("float[?]", W) end -- a height for every column

-- Grain: which way each pixel leans when a grey falls between two of the sixteen.
local grain
local function lean()
    if not grain then
        local bytes = util.readFromFile(HERE .. "grain")
        grain = ffi.new("float[4096]")
        for i = 0, 4095 do grain[i] = (bytes:byte(i + 1) - 127.5) / 256 * 19 + 8.5 end
    end
    return grain
end
Scene.grain = lean

-- The same month always has the same hills.
function Scene.dice(seed)
    local s = (seed * 7919 + 104729) % 2147483647
    return function() s = (s * 48271) % 2147483647; return s / 2147483647 end
end
local dice = Scene.dice

function Scene.crest(W, base, roll, waves)
    local c, p = ffi.new("float[?]", W), {}
    for i, w in ipairs(waves) do p[i] = { 2 * pi / (w[1] * (0.8 + roll() * 0.45)), roll() * 2 * pi, w[2] * (0.7 + roll() * 0.6) } end
    for x = 0, W - 1 do
        local y = base
        for i = 1, #p do y = y + sin(x * p[i][1] + p[i][2]) * p[i][3] end
        c[x] = y
    end
    return c
end

-- Far mountains have peaks, not waves.
function Scene.peaks(W, base, tall, roll, n)
    local c, at = ffi.new("float[?]", W), {}
    for i = 0, n + 1 do at[i] = { (i - 0.5 + (roll() - 0.5) * 0.7) * W / n, base - (i % 2 == 0 and 0.15 or 1) * tall * (0.6 + roll() * 0.4) } end
    local i = 0
    local a, b = roll() * 6, roll() * 6
    for x = 0, W - 1 do
        while i < n and x > at[i + 1][1] do i = i + 1 end
        local t = max(0, min(1, (x - at[i][1]) / (at[i + 1][1] - at[i][1])))
        c[x] = at[i][2] + (at[i + 1][2] - at[i][2]) * t + (sin(x * 0.031 + a) * 5 + sin(x * 0.083 + b) * 3 + sin(x * 0.21 + a) * 1.4) * W / 1264
    end
    return c
end

-- What hour it is: whether there's a sun in the sky or a moon.
Scene.HOURS = { "dawn", "day", "dusk", "night" }
function Scene.hour(h)
    if h < 5 or h >= 20 then return "night" elseif h < 8 then return "dawn" elseif h < 17 then return "day" else return "dusk" end
end
-- How far through its month the moon is: 0 new, half full.
function Scene.moon(t) return ((t - 947182440) / 86400 / 29.530588853) % 1 end

-- The lines of the land.
function Scene.shape(o) return look().shape(o, dice(o.year * 12 + o.month), o.k or o.W / 1264) end

local function folder()
    local cache = DataStorage:getDataDir() .. "/cache"
    lfs.mkdir(cache)
    lfs.mkdir(cache .. "/immersive-land")
    return cache .. "/immersive-land/"
end
Scene.folder = folder

-- Each hour of a place is worked out once and then kept ready, until the month or the moon moves on.
local function kept(o, keep)
    local prefix = "land-" .. keep .. "-" .. o.hour .. "-"
    return folder(), prefix, prefix .. table.concat({ VERSION, o.W, floor(o.H), o.year, o.month, o.weeks, floor(o.first), floor(o.pitch),
        o.moon and floor(o.moon * 29.5) or "x", o.upto or "x", floor(o.pitch * 7 + (o.tall or 1) * 100) }, "-")
end
-- keep: the name of the place. Paints into bb, which is o.W wide and at least o.H high, and gives back the hills.
function Scene.paint(bb, o, keep)
    local dir, prefix, name = kept(o, keep)
    if lfs.attributes(dir .. name, "size") == o.W * o.H then
        local f = io.open(dir .. name, "rb")
        for y = 0, o.H - 1 do ffi.copy(row(bb, y), f:read(o.W), o.W) end
        f:close()
        local _far, weeks = Scene.shape(o)
        return weeks
    end
    local far, weeks = Scene.shape(o)
    look().paint(bb, o, weeks, far)
    if bb:getHeight() > o.H then bb:paintRect(0, floor(o.H), o.W, bb:getHeight() - floor(o.H), Blitbuffer.COLOR_WHITE) end -- nothing runs on below it
    for old in lfs.dir(dir) do if old:sub(1, #prefix) == prefix then os.remove(dir .. old) end end
    local f = io.open(dir .. name .. ".tmp", "wb")
    if f then
        for y = 0, o.H - 1 do f:write(ffi.string(row(bb, y), o.W)) end
        f:close()
        os.rename(dir .. name .. ".tmp", dir .. name)
    end
    return weeks
end

-- Drawings ---------------------------------------------------------------------------------
-- In the files, black stands for "the tone asked for" and white for "the light one".
local cut = {}
local function sprite(name, h)
    local key = name .. h
    if cut[key] ~= nil then return cut[key] end
    local bb = RenderImage:renderSVGImageFile(HERE .. name .. ".svg", nil, h)
    if not bb then cut[key] = false return false end
    local w, hh = bb:getWidth(), bb:getHeight()
    local s = { w = w, h = hh, lum = ffi.new("uint8_t[?]", w * hh), alpha = ffi.new("uint8_t[?]", w * hh) }
    for y = 0, hh - 1 do
        local p = bb:getPixelP(0, y)
        for x = 0, w - 1 do s.lum[y * w + x], s.alpha[y * w + x] = p[x].r, p[x].alpha end
    end
    bb:free()
    s.foot = hh -- where the drawing itself ends; below that is only air
    while s.foot > 1 do
        local seen = false
        for x = 0, w - 1 do if s.alpha[(s.foot - 1) * w + x] > 60 then seen = true break end end
        if seen then break end
        s.foot = s.foot - 1
    end
    cut[key] = s
    return s
end
function Scene.forget() cut = {} end

-- Stand a drawing at x (its middle) with its foot at y. Says how wide it is.
function Scene.stand(bb, name, x, y, h, tone, light, flip)
    local s = sprite(name, max(4, floor(h + 0.5)))
    if not s then return 0 end
    local W, H, g = bb:getWidth(), bb:getHeight(), lean()
    local left, top = floor(x - s.w / 2), floor(y - s.h + 0.5)
    for sy = max(0, -top), min(s.h - 1, H - 1 - top) do
        local q, at, gr = row(bb, top + sy), sy * s.w, g + ((top + sy) % 64) * 64
        for sx = max(0, -left), min(s.w - 1, W - 1 - left) do
            local i = at + (flip and s.w - 1 - sx or sx)
            local a = s.alpha[i]
            if a > 0 then
                local v = tone + (light - tone) * s.lum[i] / 255
                local X = left + sx
                local n = floor((q[X] + (v - q[X]) * a / 255 + gr[X % 64]) / 17)
                q[X] = (n < 0 and 0 or n > 15 and 15 or n) * 17
            end
        end
    end
    return s.w
end

-- The same, standing with its lowest line right on y, however much air the drawing has below it.
function Scene.rest(bb, name, x, y, h, tone, light, flip)
    local s = sprite(name, max(4, floor(h + 0.5)))
    if not s then return 0 end
    return Scene.stand(bb, name, x, y + s.h - s.foot, h, tone, light, flip)
end

-- A shape with round corners and smooth edges; KOReader's own are stepped.
function Scene.round(bb, x, y, w, h, r, tone, line)
    x, y, w, h = floor(x), floor(y), floor(w), floor(h)
    r = min(r, w / 2, h / 2)
    for sy = max(0, -y), min(h - 1, bb:getHeight() - 1 - y) do
        local q = row(bb, y + sy)
        local cy = sy + 0.5 < r and r - sy - 0.5 or sy + 0.5 > h - r and sy + 0.5 - h + r or 0
        for sx = max(0, -x), min(w - 1, bb:getWidth() - 1 - x) do
            local cx = sx + 0.5 < r and r - sx - 0.5 or sx + 0.5 > w - r and sx + 0.5 - w + r or 0
            local d = (cx > 0 and cy > 0) and r - sqrt(cx * cx + cy * cy) or min(sx + 0.5, sy + 0.5, w - sx - 0.5, h - sy - 0.5)
            local a = max(0, min(1, d + 0.5))
            if line then a = a * max(0, min(1, line - d + 0.5)) end
            if a > 0 then q[x + sx] = floor((q[x + sx] * (1 - a) + tone * a) / 17 + 0.5) * 17 end
        end
    end
end

-- A line drawn by hand: through the points, a little unsure of itself. `seed` keeps it the same
-- every time it's drawn.
function Scene.stroke(bb, points, width, tone, seed, shake)
    local roll, W, H = dice(seed or 1), bb:getWidth(), bb:getHeight()
    shake = shake or 0
    local r = width / 2
    local a, b, c = roll() * 6, roll() * 6, 0
    for i = 1, #points - 1 do
        local p, q = points[i], points[i + 1]
        local long = sqrt((q[1] - p[1]) ^ 2 + (q[2] - p[2]) ^ 2)
        local steps = max(1, floor(long / max(1, r * 0.7)))
        for s = 0, steps do
            local t = s / steps
            c = c + 0.7 * max(1, r * 0.7) / 30
            local x = p[1] + (q[1] - p[1]) * t + sin(c + a) * shake
            local y = p[2] + (q[2] - p[2]) * t + sin(c * 1.3 + b) * shake
            local rr = r * (0.82 + 0.18 * sin(c * 0.9 + a))
            for sy = max(0, floor(y - rr - 1)), min(H - 1, floor(y + rr + 1)) do
                local line = row(bb, sy)
                for sx = max(0, floor(x - rr - 1)), min(W - 1, floor(x + rr + 1)) do
                    local cover = min(1, rr - sqrt((sx - x) ^ 2 + (sy - y) ^ 2) + 0.5)
                    if cover > 0 then
                        local v = floor((255 - (255 - tone) * cover) / 17 + 0.5) * 17
                        if v < line[sx] then line[sx] = v end
                    end
                end
            end
        end
    end
end

-- A clean line through the points, just as wide all along, in any tone: also light on dark.
function Scene.trace(bb, points, width, tone)
    local W, H, r = bb:getWidth(), bb:getHeight(), width / 2
    for i = 1, #points - 1 do
        local p, q = points[i], points[i + 1]
        local dx, dy = q[1] - p[1], q[2] - p[2]
        local long = dx * dx + dy * dy
        local left, right = min(p[1], q[1]) - r - 1, max(p[1], q[1]) + r + 1
        local reach = math.abs(dy) > 0.01 and (r + 1) * sqrt(long) / math.abs(dy)
        for sy = max(0, floor(min(p[2], q[2]) - r - 1)), min(H - 1, floor(max(p[2], q[2]) + r + 1)) do
            local line, a, b = row(bb, sy), left, right
            if reach then
                local mid = p[1] + (sy - p[2]) / dy * dx
                a, b = max(a, mid - reach), min(b, mid + reach)
            end
            for sx = max(0, floor(a)), min(W - 1, floor(b)) do
                local t = long > 0 and max(0, min(1, ((sx - p[1]) * dx + (sy - p[2]) * dy) / long)) or 0
                local cover = min(1, r - sqrt((sx - p[1] - dx * t) ^ 2 + (sy - p[2] - dy * t) ^ 2) + 0.5)
                if cover > 0 then line[sx] = floor((line[sx] + (tone - line[sx]) * cover) / 17 + 0.5) * 17 end
            end
        end
    end
end

-- A moon in two tones: its dark side in ink, `lit` of the way through its month, and a ring around it.
function Scene.phase(bb, mx, my, r, lit, tone, line)
    for y = max(0, floor(my - r)), min(bb:getHeight() - 1, floor(my + r)) do
        local q, dy = row(bb, y), (y - my) / r
        local half = sqrt(max(0, 1 - dy * dy))
        local edge = half * math.cos(2 * pi * lit)
        for x = max(0, floor(mx - half * r)), min(bb:getWidth() - 1, floor(mx + half * r)) do
            local dx = (x - mx) / r
            q[x] = (lit < 0.5 and dx - edge or -dx - edge) > 0 and 255 or tone
        end
    end
    Scene.round(bb, mx - r, my - r, 2 * r, 2 * r, r, tone, line)
end

-- Which tree stands for a day of reading, by month (northern half of the world).
local GROW = { "pine-snow", "pine-snow", "blossom", "blossom", "round", "round", "round", "round", "round", "bare", "bare", "pine-snow" }
function Scene.tree(month) return GROW[month] end

-- What grew on a day: a tree, taller the longer it was read or listened, with a small one beside it after an hour.
-- o.minutes: by day of the month.
function Scene.day(bb, o, d, x, w, week)
    local c, near = o.crests[week], o.weeks > 1 and (week - 1) / (o.weeks - 1) or 1
    local tone, size, minutes = floor(0x86 - 0x4E * near), o.size or 1, o.minutes and o.minutes[d] or 0
    local function top(at) return c[max(0, min(o.W - 1, floor(at)))] end
    if minutes >= 1 then
        local at = x + w * (o.alone and 0.5 or 0.68)
        if minutes >= 60 then Scene.stand(bb, Scene.tree(o.month), at + px(27) * size, top(at + px(27) * size) + px(5), px(44 * size), tone, 250, true) end
        Scene.stand(bb, Scene.tree(o.month), at, top(at) + px(5), px((46 + min(34, minutes / 2)) * size), tone, 250)
    end
end

return Scene
