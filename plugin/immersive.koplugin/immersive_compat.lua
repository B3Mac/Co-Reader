-- What KOReader versions before 2026 lack, so that this runs on those too.
local util = require("util")

local Compat = {}

-- Small letters, also for those with accents.
function Compat.lower(text)
    if util.stringLower then return util.stringLower(text) end
    return require("ffi/utf8proc").lowercase(text)
end

function Compat.openFile(ui, file)
    local fm = require("apps/filemanager/filemanagerutil")
    if fm.openFile then return fm.openFile(ui, file) end
    ui:openFile(file)
end

-- Highlights the selected text. Newer versions ask for the look first.
function Compat.highlight(module)
    if module.showHighlightPrompt then return module:showHighlightPrompt() end
    module:saveHighlight(true)
    module:onClose()
end

-- A note on it. Older versions leave closing the menu to the caller.
function Compat.note(module)
    module:addNote()
    if not module.showHighlightPrompt then module:onClose() end
end

return Compat
