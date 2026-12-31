-- Keeps KOReader's own sleep timer (the autosuspend plugin) from freezing everything.
--
-- When the screen has not been touched for the time set there (15 minutes), KOReader asks the Kindle
-- to sleep. While a book is being heard, or downloaded, the Kindle refuses. KOReaders from the autumn of
-- 2025 to at least the spring of 2026 then put their next look at the timer into the past, and so do
-- nothing but look at it from then on: no tap and no wake-up is answered any more. Newer ones look again
-- some minutes later, which is what is done here for all of them.

local M = {}

M.LATER = 4 * 60    -- seconds; well below the 10 minutes after which the Kindle sleeps by itself

-- ui: KOReader's reader or file browser, with its plugins. True if there is a timer to look after.
function M.guard(ui)
    local timer = ui and ui.autosuspend
    if type(timer) ~= "table" or type(timer._schedule_kindle) ~= "function" then return false end
    if timer.coreader_guarded then return true end
    local UIManager = require("ui/uimanager")
    local time = require("ui/time")
    local look = timer._schedule_kindle
    timer.coreader_guarded = true
    timer._schedule_kindle = function(this, ...)
        local limit, last = tonumber(this.auto_suspend_timeout_seconds) or 0, this.last_action_time
        if limit > 0 and last and this.kindle_task
                and time.to_number(UIManager:getElapsedTimeSinceBoot() - last) >= limit then
            return UIManager:scheduleIn(M.LATER, this.kindle_task)
        end
        return look(this, ...)
    end
    return true
end

return M
