-- The Sound page of the main window: volume, equalizer and headphones, without a book.
local Parts = require("immersive_parts")
local UI = require("folyux_ui")

local SoundPage = {}
SoundPage.__index = SoundPage

function SoundPage.new(window)
    local page = setmetatable({ window = window }, SoundPage)
    local sound = require("coreader_sound").new("plugins/coreader.koplugin")
    -- the window is drawn again when Bluetooth changes, as long as this page is open
    function sound:btSheet()
        if window.closed or window.tab ~= "sound" then return nil end
        return { rebuild = function() window:refresh() end }
    end
    page.sound = sound
    return page
end

function SoundPage:build(width, height)
    local px = UI.px
    local volume = Parts.volume(self.window, self.sound, width)
    local phones = Parts.headphones(self.window, self.sound, width, px(58))
    local title = UI.column("left", UI.text("Sound", "bold", 30), UI.hills(width, 79))
    local rest = height - title:getSize().h - volume:getSize().h - phones:getSize().h - px(142)
    local body = UI.column("left",
        title, UI.gap(6), volume, UI.gap(10), UI.rule(width), UI.gap(10),
        rest >= px(130) and Parts.equalizer(self.window, self.sound, width, math.min(rest, px(300))),
        UI.gap(14), UI.rule(width), UI.gap(10), UI.text("Headphones", "bold", 17), UI.gap(2), phones)
    return body
end

function SoundPage:opened() self.sound:btWatch() end
function SoundPage:content() return "sound" end
function SoundPage:back() return false end
function SoundPage:turn() end

return SoundPage
