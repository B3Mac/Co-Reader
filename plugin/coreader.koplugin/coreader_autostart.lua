-- Whether Immersive Reader opens by itself when the Kindle starts: one file next to Amazon's
-- start files, put there and taken away by co-reader/autostart/setup.sh.

local M = {
    job = "/etc/upstart/immersive.conf",
    setup = "/mnt/us/co-reader/autostart/setup.sh",
}

local function there(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end

function M.available() return there(M.setup) end

function M.on() return there(M.job) end

-- true if it is as wanted afterwards
function M.set(on)
    os.execute("sh '" .. M.setup .. "' " .. (on and "on" or "off") .. " >/dev/null 2>&1")
    return M.on() == on
end

return M
