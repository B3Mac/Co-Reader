-- What the buttons of the home screen and the panels do.
local Event = require("ui/event")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local Prefs = require("folyux_prefs")

local Actions = {}

function Actions.sideways() return Screen:getScreenMode() == "landscape" end

function Actions.fileManager() return require("apps/filemanager/filemanager").instance end

-- Before a book is left: the player pauses and keeps the place.
local function leave(ui)
    if ui.document and ui.coreader and ui.coreader.leave then ui.coreader:leave() end
end

-- Leaves the book and shows the home screen.
function Actions.home(ui)
    local Home = require("folyux_home")
    if not ui.document then return Home.show(ui) end
    leave(ui)
    ui:onHome()
    UIManager:nextTick(function() Home.show(Actions.fileManager()) end)
end

function Actions.exit(ui)
    leave(ui)
    UIManager:broadcastEvent(Event:new("Exit"))
end

function Actions.rotate(ui)
    ui:handleEvent(Event:new("SetRotationMode", Actions.sideways() and Screen.DEVICE_ROTATED_UPRIGHT or Prefs.get("sideways_mode")))
end

return Actions
