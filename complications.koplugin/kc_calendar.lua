local Blitbuffer = require("ffi/blitbuffer")
local Canvas = require("kc_canvas")
local Screen = require("device").screen

local Calendar = {}

function Calendar.paintGrid(c, now, x, w, top, bottom, pitch)
    pitch = pitch or 54
    local first = os.date("*t", os.time{ year = now.year, month = now.month, day = 1, hour = 12 })
    local lead = (first.wday + 5) % 7 -- Monday first
    local days = os.date("*t", os.time{ year = now.year, month = now.month + 1, day = 0, hour = 12 }).day
    local weeks = math.ceil((lead + days) / 7)
    local col = w / 7
    local gy = top + (bottom - top - (44 + weeks * pitch)) / 2
    for i, letter in ipairs({ "M", "T", "W", "T", "F", "S", "S" }) do
        c:text(letter, x + (i - 0.5) * col, gy + 12, { size = 17, weight = 800, align = "center" })
    end
    for d = 1, days do
        local cell = lead + d - 1
        local cx, cy = x + (cell % 7 + 0.5) * col, gy + 68 + math.floor(cell / 7) * pitch
        if d == now.day then c:dot(cx, cy, 24, true) end
        c:text(tostring(d), cx, cy - 12.6, { size = 21, weight = 700, align = "center",
            color = d == now.day and Canvas.WHITE or Canvas.BLACK })
    end
end

function Calendar.writeSleepImage(path, timestamp)
    local w, h = Screen:getWidth(), Screen:getHeight()
    local bb = Blitbuffer.new(math.min(w, h), math.max(w, h))
    local ok, err = pcall(function()
        bb:fill(Canvas.WHITE)
        local c = Canvas:new(bb, 0, 0, bb:getWidth(), bb:getHeight(), 618)
        local now = os.date("*t", timestamp)
        local center, margin = c.W / 2, 40
        local offset = (c.H - 824) / 2
        c:text(os.date("%B %Y", timestamp), center, offset + 67,
            { size = 27, weight = 700, align = "center" })
        c:rect(margin, offset + 123, c.W - 2 * margin, 2)
        c:text(os.date("%A", timestamp), center, offset + 175,
            { size = 24, weight = 600, align = "center" })
        c:text(tostring(now.day), center, offset + 213,
            { size = 218, weight = 800, lh = 1, align = "center" })
        c:rect(margin, offset + 451, c.W - 2 * margin, 1)
        Calendar.paintGrid(c, now, margin, c.W - 2 * margin, offset + 466, offset + 810, 47)
        bb:writePNG(path)
    end)
    bb:free()
    if not ok then return nil, err end
    return true
end

return Calendar
