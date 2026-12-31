-- Version and credits.
local Build = require("folyux_build")
local Page = require("folyux_page")
local UI = require("folyux_ui")

local About = Page:extend{ name = "immersive_about", title = "About" }

function About:build(width)
    local function part(title, text)
        return UI.column("left", UI.gap(18), UI.text(title, "strong", 15), UI.gap(3), UI.lines(text, "serif", 16, width, 6))
    end
    return UI.column("left",
        UI.gap(6), UI.text(Build.name, "bold", 26), UI.text("Version " .. Build.version, "sans", 14, nil, UI.GRAY),
        part("The interface", "Based on Folyux by LuffyxChan (github.com/LuffyxChan/folyux), AGPL-3.0, changed for listening. Its updater, phone upload and manga parts are left out."),
        part("Bookcase, month, drawings and sleeping screen", "From Tindle OS by tejalgoyal2 (github.com/tejalgoyal2/tindle-os), AGPL-3.0. Lettering: Kaisei Tokumin and Zen Kaku Gothic New, SIL Open Font License."),
        part("Get books", "After KindleFetch by william-spongberg (github.com/william-spongberg/KindleFetch.koplugin), MIT. Books from Project Gutenberg and the Internet Archive."),
        part("The player", "Based on aloudsync by baltov (github.com/baltov/aloudsync), MIT."),
        part("Underneath", "KOReader, AGPL-3.0. Sound is decoded by FFmpeg, LGPL.")
    )
end

return About
