-- The plugin's own screen pieces: a slider that looks and works like the one
-- in the Kindle's quick settings, a box that can be tapped, and a sheet at the
-- bottom of the screen that holds them.

local Blitbuffer = require("ffi/blitbuffer")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = Device.screen

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

local M = { icon_dir = "" }

local function px(n) return Screen:scaleBySize(n) end
M.px = px

local function screenRange(ges)
    return { GestureRange:new{ ges = ges, range = function()
        return Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    end } }
end

function M.icon(name, size)
    return ImageWidget:new{
        file = M.icon_dir .. name .. ".svg",
        width = px(size), height = px(size),
        scale_factor = 0, alpha = true,
    }
end

function M.text(str, size, bold, max_width)
    return TextWidget:new{
        text = str, face = Font:getFace("cfont", size or 18), bold = bold, max_width = max_width,
    }
end

------------------------------------------------------------------ slider

-- value goes from min to max in whole steps. on_change(value) is called for
-- every step the finger passes when live is set, otherwise once, when the
-- finger is lifted. The icons at the ends go one step down and up.
local Slider = InputContainer:extend{
    label = "", icon_less = nil, icon_more = nil,
    min = 0, max = 10, value = 0,
    live = false,
    format = tostring,
    on_change = nil,
    width = nil,
}
M.Slider = Slider

function Slider:init()
    self.icon_size = px(32)
    self.label_h = px(34)
    self.bar_h = px(52)
    self.knob_r = px(12)
    self.less = M.icon(self.icon_less, 32)
    self.more = M.icon(self.icon_more, 32)
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.label_h + self.bar_h }
    self.ges_events = {
        SliderTap = screenRange("tap"),
        SliderPan = screenRange("pan"),
        SliderPanRelease = screenRange("pan_release"),
        SliderSwipe = screenRange("swipe"),
        -- the same finger, resting on the knob first or going back and forth
        SliderHold = screenRange("hold"),
        SliderHoldPan = screenRange("hold_pan"),
        SliderHoldRelease = screenRange("hold_release"),
        SliderMultiswipe = screenRange("multiswipe"),
    }
end

function Slider:track()
    local inset = self.icon_size + px(14) + self.knob_r
    return self.dimen.x + inset, self.dimen.w - 2 * inset
end

function Slider:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, WHITE)
    local label = M.text(self.label, 18, true)
    local value = M.text(self.format(self.value), 18)
    label:paintTo(bb, x, y)
    value:paintTo(bb, x + self.dimen.w - value:getSize().w, y)
    label:free()
    value:free()
    local mid = y + self.label_h + math.floor(self.bar_h / 2)
    local icon_y = mid - math.floor(self.icon_size / 2)
    self.less:paintTo(bb, x, icon_y)
    self.more:paintTo(bb, x + self.dimen.w - self.icon_size, icon_y)
    local tx, tw = self:track()
    local kx = tx + math.floor(tw * (self.value - self.min) / (self.max - self.min) + 0.5)
    local thin, thick = px(2), px(6)
    bb:paintRect(kx, mid - math.floor(thin / 2), tx + tw - kx, thin, BLACK)
    bb:paintRoundedRect(tx, mid - math.floor(thick / 2), math.max(thick, kx - tx), thick, BLACK,
        math.floor(thick / 2))
    bb:paintCircle(kx, mid, self.knob_r, BLACK)
end

function Slider:redraw(mode)
    UIManager:widgetRepaint(self, self.dimen.x, self.dimen.y)
    UIManager:setDirty(nil, function() return mode or "ui", self.dimen end)
end

-- show a value without calling on_change
function Slider:setValue(v)
    v = math.max(self.min, math.min(self.max, v))
    if v == self.value then return end
    self.value = v
    self:redraw("ui")
end

function Slider:change(v, mode, quiet)
    v = math.max(self.min, math.min(self.max, v))
    if v ~= self.value then
        self.value = v
        self:redraw(mode)
        self.pending = true
    end
    if self.pending and not quiet then
        self.pending = nil
        self.on_change(self.value)
    end
end

function Slider:valueAt(pos_x)
    local tx, tw = self:track()
    local f = math.max(0, math.min(1, (pos_x - tx) / tw))
    return self.min + math.floor(f * (self.max - self.min) + 0.5)
end

function Slider:holds(pos)
    local d = self.dimen
    return pos and pos.x >= d.x and pos.x < d.x + d.w and pos.y >= d.y and pos.y < d.y + d.h
end

function Slider:onSliderTap(_arg, ev)
    if not self:holds(ev.pos) then return false end
    local tx, tw = self:track()
    if ev.pos.x < tx - self.knob_r then self:change(self.value - 1)
    elseif ev.pos.x > tx + tw + self.knob_r then self:change(self.value + 1)
    else self:change(self:valueAt(ev.pos.x)) end
    return true
end

function Slider:onSliderPan(_arg, ev)
    if not self.dragging then
        if not self:holds(ev.start_pos) then return false end
        self.dragging = true
    end
    self:change(self:valueAt(ev.pos.x), "fast", not self.live)
    return true
end

function Slider:finish(pos)
    self.dragging = nil
    if pos then self:change(self:valueAt(pos.x)) end
    if self.pending then self:change(self.value) end
    self:redraw("ui")
    return true
end

function Slider:onSliderPanRelease(_arg, ev)
    if not self.dragging then return false end
    return self:finish(ev.pos)
end

-- a quick drag ends as a swipe; one going up or down is not for the slider
function Slider:onSliderSwipe(_arg, ev)
    local sideways = ev.direction == "east" or ev.direction == "west"
    if not self.dragging and not (sideways and self:holds(ev.pos)) then return false end
    return self:finish(ev.end_pos)
end

function Slider:onSliderMultiswipe(_arg, ev)
    if not self.dragging then return false end
    return self:finish(ev.end_pos)
end

function Slider:onSliderHold(_arg, ev)
    if not self:holds(ev.pos) then return false end
    self.dragging = true
    return true
end

function Slider:onSliderHoldPan(_arg, ev)
    if not self.dragging then return false end
    self:change(self:valueAt(ev.pos.x), "fast", not self.live)
    return true
end

-- a finger that only rested on an icon or the line counts as a tap
function Slider:onSliderHoldRelease(_arg, ev)
    if not self.dragging then return false end
    local tx, tw = self:track()
    if ev.pos.x < tx - self.knob_r or ev.pos.x > tx + tw + self.knob_r then
        self.dragging = nil
        return self:onSliderTap(nil, ev)
    end
    return self:finish(ev.pos)
end

function Slider:onCloseWidget()
    self.less:free()
    self.more:free()
end

------------------------------------------------------------------ faders

-- upright sliders side by side, for the equalizer. values go from -range to
-- range; on_change(values) is called for every step. A finger moves the fader
-- it was put on; a tap on the number above or the name below is one step.
local Faders = InputContainer:extend{
    names = nil, values = nil, range = 12, on_change = nil, width = nil, height = nil,
}
M.Faders = Faders

function Faders:init()
    self.text_h = px(26)
    self.knob_r = px(10)
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.ges_events = {
        FaderTap = screenRange("tap"),
        FaderPan = screenRange("pan"),
        FaderPanRelease = screenRange("pan_release"),
        FaderSwipe = screenRange("swipe"),
        FaderMultiswipe = screenRange("multiswipe"),
        FaderHold = screenRange("hold"),
        FaderHoldPan = screenRange("hold_pan"),
        FaderHoldRelease = screenRange("hold_release"),
    }
end

function Faders:column(i)
    local w = self.dimen.w / #self.values
    return math.floor(self.dimen.x + w * (i - 1)), math.floor(w)
end

function Faders:track()
    local top = self.dimen.y + self.text_h + self.knob_r + px(4)
    return top, self.dimen.y + self.dimen.h - self.text_h - self.knob_r - px(4) - top
end

function Faders:paintColumn(bb, i)
    local x, w = self:column(i)
    local top, h = self:track()
    local v = self.values[i]
    bb:paintRect(x, self.dimen.y, w, self.dimen.h, WHITE)
    local mid = x + math.floor(w / 2)
    local function centered(str, y, bold)
        local t = M.text(str, 15, bold)
        t:paintTo(bb, mid - math.floor(t:getSize().w / 2), y)
        t:free()
    end
    centered(v > 0 and "+" .. v or tostring(v):gsub("^-", "−"), self.dimen.y, true)
    centered(self.names[i], self.dimen.y + self.dimen.h - self.text_h, false)
    local zero = top + math.floor(h / 2)
    local ky = top + math.floor(h * (self.range - v) / (2 * self.range) + 0.5)
    local thin, thick = px(2), px(6)
    bb:paintRect(mid - math.floor(thin / 2), top, thin, h, BLACK)
    bb:paintRect(mid - px(9), zero - math.floor(thin / 2), px(18), thin, BLACK)
    if ky ~= zero then
        bb:paintRect(mid - math.floor(thick / 2), math.min(ky, zero), thick, math.abs(ky - zero), BLACK)
    end
    bb:paintCircle(mid, ky, self.knob_r, BLACK)
end

function Faders:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    for i = 1, #self.values do self:paintColumn(bb, i) end
end

function Faders:redraw(i, mode)
    self:paintColumn(Screen.bb, i)
    local x, w = self:column(i)
    UIManager:setDirty(nil, function()
        return mode, Geom:new{ x = x, y = self.dimen.y, w = w, h = self.dimen.h }
    end)
end

function Faders:change(i, v, mode)
    v = math.max(-self.range, math.min(self.range, v))
    if v == self.values[i] then return end
    self.values[i] = v
    self:redraw(i, mode or "ui")
    self.on_change(self.values)
end

function Faders:at(pos)
    if not Slider.holds(self, pos) then return nil end
    return math.min(#self.values, math.floor((pos.x - self.dimen.x) / (self.dimen.w / #self.values)) + 1)
end

function Faders:valueAt(y)
    local top, h = self:track()
    return math.floor(self.range - (y - top) / h * 2 * self.range + 0.5)
end

function Faders:onFaderTap(_arg, ev)
    local i = self:at(ev.pos)
    if not i then return false end
    local top, h = self:track()
    if ev.pos.y < top - self.knob_r then self:change(i, self.values[i] + 1)
    elseif ev.pos.y > top + h + self.knob_r then self:change(i, self.values[i] - 1)
    else self:change(i, self:valueAt(ev.pos.y)) end
    return true
end

function Faders:drag(start, pos)
    self.dragging = self.dragging or self:at(start)
    if not self.dragging then return false end
    self:change(self.dragging, self:valueAt(pos.y), "fast")
    return true
end

function Faders:finish(pos)
    local i = self.dragging
    if not i then return false end
    self.dragging = nil
    if pos then self:change(i, self:valueAt(pos.y)) end
    self:redraw(i, "ui")
    return true
end

function Faders:onFaderPan(_arg, ev) return self:drag(ev.start_pos, ev.pos) end
function Faders:onFaderPanRelease(_arg, ev) return self:finish(ev.pos) end
function Faders:onFaderMultiswipe(_arg, ev) return self:finish(ev.end_pos) end
function Faders:onFaderHoldPan(_arg, ev) return self.dragging ~= nil and self:drag(nil, ev.pos) end

-- a quick push up or down on a fader ends as a swipe
function Faders:onFaderSwipe(_arg, ev)
    if ev.direction == "north" or ev.direction == "south" then self.dragging = self.dragging or self:at(ev.pos) end
    return self:finish(ev.end_pos)
end

function Faders:onFaderHold(_arg, ev)
    self.dragging = self:at(ev.pos)
    self.held = ev.pos
    return self.dragging ~= nil
end

function Faders:onFaderHoldRelease(_arg, ev)
    if not self.dragging then return false end
    -- a finger that did not move is a tap
    if self.held and math.abs(ev.pos.y - self.held.y) < px(4) then
        self.dragging = nil
        return self:onFaderTap(nil, ev)
    end
    return self:finish(ev.pos)
end

------------------------------------------------------------------ a box to tap

local TapBox = InputContainer:extend{ callback = nil, width = nil, height = nil, border = 0, selected = false }
M.TapBox = TapBox

function TapBox:init()
    local b = px(self.selected and 3 or self.border)
    self[1] = FrameContainer:new{
        bordersize = b, padding = 0, margin = 0, radius = self.selected and 0 or px(8), background = WHITE,
        CenterContainer:new{
            dimen = Geom:new{ w = self.width - 2 * b, h = self.height - 2 * b },
            self.content,
        },
    }
    self.dimen = self[1]:getSize()
    self.ges_events = {
        TapBox = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
    }
end

function TapBox:onTapBox()
    if self.callback then self.callback() end
    return true
end

-- a row of equal boxes; items: { icon=, text=, callback=, selected= }
function M.row(items, width, height, opts)
    opts = opts or {}
    local gap = px(8)
    local w = math.floor((width - gap * (#items - 1)) / #items)
    local row = HorizontalGroup:new{ align = "center" }
    for i, it in ipairs(items) do
        local content = VerticalGroup:new{ align = "center" }
        if it.widget then table.insert(content, it.widget) end
        if it.icon then table.insert(content, M.icon(it.icon, it.icon_size or 32)) end
        if it.icon and it.text then table.insert(content, VerticalSpan:new{ width = px(4) }) end
        if it.text then table.insert(content, M.text(it.text, it.text_size or 16, it.bold, w - px(8))) end
        table.insert(row, TapBox:new{
            width = w, height = height, content = content,
            callback = it.callback, selected = it.selected, border = opts.border or 0,
        })
        if i < #items then table.insert(row, HorizontalSpan:new{ width = gap }) end
    end
    return row
end

function M.span(n) return VerticalSpan:new{ width = px(n) } end

function M.line(width, thick)
    return LineWidget:new{ background = BLACK, dimen = Geom:new{ w = width, h = px(thick or 1) } }
end

------------------------------------------------------------------ the sheet

-- build(sheet, width) returns the widgets of the sheet, top to bottom. A tap
-- above the sheet or a swipe down closes it.
local Sheet = InputContainer:extend{ covers_footer = true, build = nil, on_close = nil }
M.Sheet = Sheet

function Sheet:init()
    self.ges_events = {
        SheetTap = screenRange("tap"),
        SheetSwipe = screenRange("swipe"),
    }
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end
    self:layout()
end

function Sheet:layout()
    local w = Screen:getWidth()
    local pad = px(22)
    local group = VerticalGroup:new{ align = "center" }
    for _i, widget in ipairs(self.build(self, w - 2 * pad)) do table.insert(group, widget) end
    self.frame = FrameContainer:new{
        background = WHITE, bordersize = 0, padding = 0,
        VerticalGroup:new{
            align = "center",
            M.line(w, 2),
            CenterContainer:new{
                dimen = Geom:new{ w = w, h = group:getSize().h + px(24) },
                group,
            },
        },
    }
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = Screen:getHeight() }
    -- known before it is painted: a tap can come first, right after a rebuild
    local h = self.frame:getSize().h
    self.frame.dimen = Geom:new{ x = 0, y = self.dimen.h - h, w = w, h = h }
    self[1] = BottomContainer:new{ dimen = self.dimen:copy(), self.frame }
end

function Sheet:rebuild()
    if self.closed then return end
    local old = self.frame.dimen and self.frame.dimen:copy()
    if self[1] then self[1]:free() end
    self:layout()
    -- a sheet that got smaller uncovers part of the page
    local smaller = old and self.frame:getSize().h < old.h
    UIManager:setDirty(smaller and "all" or self, function()
        local d = self.frame.dimen
        return "ui", old and old:combine(d) or d
    end)
end

function Sheet:open()
    UIManager:show(self, "ui")
    return self
end

function Sheet:onShow()
    UIManager:setDirty(self, function() return "ui", self.frame.dimen end)
    return true
end

function Sheet:close()
    if self.closed then return end
    self.closed = true
    UIManager:close(self)
    if self.on_close then self.on_close() end
end

function Sheet:onCloseWidget()
    UIManager:setDirty(nil, function() return "ui", self.frame.dimen end)
end

function Sheet:onClose()
    self:close()
    return true
end

function Sheet:onSheetTap(_arg, ev)
    if ev.pos.y < self.frame.dimen.y then self:close() end
    return true
end

function Sheet:onSheetSwipe(_arg, ev)
    if ev.direction == "south" then self:close() end
    return true
end

return M
