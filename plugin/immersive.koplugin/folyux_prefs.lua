-- Folyux's own settings, with their defaults. Kept in KOReader's settings file.
local DEFAULTS = {
    sideways_mode = 3,          -- the last sideways position used
    home = true,                -- start on the home screen
    plain_footer = false,       -- whether the line under the page was set to the page number
    short_menu = true,          -- tapping the top opens the controls
    simple_highlight = true,    -- the short menu for selected text
    highlight_labels = false,   -- ask for a label of one's own when highlighting
    -- labels: { next, list = { { id, name } } }, the person's own, none at first
    library_view = "covers",    -- or "list" or "shelves"
    library_order = "title",    -- "title", "read", "added", "author" or "series"
    asleep = "koreader",        -- what the sleeping screen shows: as set in KOReader, or "month" or "cover"
    home_shelf = "recent",      -- the row of books on Home: or "next"
    -- goal: books to finish this year, not set at first
    -- daily_goal: minutes to read each day, not set at first
    -- streak: { days, date } brought along from another app, not set at first
}

local Prefs = {}

function Prefs.get(key)
    local saved = (G_reader_settings:readSetting("folyux") or {})[key]
    if saved == nil then return DEFAULTS[key] end
    return saved
end

function Prefs.set(key, value)
    local all = G_reader_settings:readSetting("folyux") or {}
    all[key] = value
    G_reader_settings:saveSetting("folyux", all)
end

function Prefs.toggle(key) Prefs.set(key, not Prefs.get(key)) end

return Prefs
