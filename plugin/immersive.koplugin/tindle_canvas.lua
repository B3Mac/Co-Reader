-- A picture that is drawn once and then only shown, with places on it that can be tapped. From Tindle OS by
-- tejalgoyal2, AGPL-3.0, page.lua; made into a part that fits into a page of ours.
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local Scene = require("tindle_scene")
local px = Scene.px

-- width, height: the room it takes. wide: the width of the picture, which may stick out by `left` at both sides.
-- draw(canvas): paints into canvas.bb. tapped(what, arg), held(what, arg): a place was tapped or held.
local Canvas = InputContainer:extend{ width = 0, height = 0, left = 0, draw = nil, tapped = nil, held = nil }

local FACES = {
    display = "../plugins/immersive.koplugin/tindle/Tindle-Display.ttf", serif = "NotoSerif-Regular.ttf", italic = "NotoSerif-Italic.ttf",
    sans = "NotoSans-Regular.ttf", strong = "NotoSans-Bold.ttf",
}
local unit = Screen:scaleBySize(1000) / 1000

function Canvas:init()
    self.W, self.H, self.hits = self.width + 2 * self.left, self.height, {}
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.area = Geom:new{ x = 0, y = 0, w = self.W, h = self.H }
    self.ges_events = {
        CanvasTap = { GestureRange:new{ ges = "tap", range = function() return self.area end } },
        CanvasHold = { GestureRange:new{ ges = "hold", range = function() return self.area end } },
    }
    self.bb = Blitbuffer.new(self.W, self.H, Blitbuffer.TYPE_BB8)
    self.bb:fill(Blitbuffer.COLOR_WHITE)
    if self.draw then self.draw(self) end
end

function Canvas:getSize() return self.dimen end
function Canvas:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.area.x, self.area.y = x - self.left, y
    if self.bb then bb:blitFrom(self.bb, x - self.left, y, 0, 0, self.W, self.H) end
end
function Canvas:free()
    if self.bb then self.bb:free() end
    self.bb = nil
end
Canvas.onCloseWidget = Canvas.free

function Canvas.face(name, size) return Font:getFace(FACES[name or "sans"], math.max(1, px(size) / unit)) end

-- Writes on the line `base`. Says how wide that is; measure: only that.
function Canvas:text(str, x, base, size, opt)
    opt = opt or {}
    local w = TextWidget:new{ text = str, face = Canvas.face(opt.face, size), padding = 0, fgcolor = Blitbuffer.Color8(opt.tone or 0x22),
        max_width = opt.width and math.max(1, math.floor(opt.width)) }
    local wide = w:getSize().w
    if opt.align == "right" then x = x - wide elseif opt.align == "center" then x = x - wide / 2 end
    if not opt.measure then w:paintTo(self.bb, math.floor(x), math.floor(base - w:getBaseline())) end
    w:free()
    return wide
end

function Canvas:rect(x, y, w, h, tone, radius)
    x, y, w, h = math.floor(x), math.floor(y), math.floor(w), math.floor(h)
    if radius then Scene.round(self.bb, x, y, w, h, px(radius), tone) else self.bb:paintRect(x, y, w, h, Blitbuffer.Color8(tone)) end
end

-- One of the drawings, its middle at x, y.
function Canvas:icon(name, x, y, size, tone) return Scene.stand(self.bb, name, x, y + px(size) / 2, px(size), tone or 0x22, 255) end

function Canvas:hit(x, y, w, h, what, arg) self.hits[#self.hits + 1] = { x = x, y = y, w = w, h = h, what = what, arg = arg } end
function Canvas:at(ges)
    local x, y = ges.pos.x - self.area.x, ges.pos.y - self.area.y
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if x >= h.x and x < h.x + h.w and y >= h.y and y < h.y + h.h then return h end
    end
end
function Canvas:onCanvasTap(_, ges)
    local h = self:at(ges)
    if not h or not self.tapped then return false end
    self.tapped(h.what, h.arg)
    return true
end
function Canvas:onCanvasHold(_, ges)
    local h = self:at(ges)
    if not h or not self.held then return false end
    self.held(h.what, h.arg)
    return true
end

return Canvas
