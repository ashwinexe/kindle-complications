-- Each tile gets a home widget, a canvas and a rectangle in design units.
local Canvas = require("kc_canvas")
local tiles = {}

function tiles.battery(home, c, x, y, w, h)
    local power = require("device"):getPowerDevice()
    local pct = power:getCapacity() or 0
    c:box(x, y, w, h)
    c:text(power:isCharging() and "Charging" or "Battery", x+18, y+16, {size=15, weight=800})
    c:text(pct .. "%", x+18, y+h/2-25, {size=40, weight=800})
    c:bar(x+18, y+h-30, w-36, 10, pct)
end

function tiles.note(home, c, x, y, w, h)
    c:box(x, y, w, h)
    c:text("Note", x+18, y+16, {size=15, weight=800})
    local opts = {size=19, font="serif"}
    local line, cy = "", y+46
    local function draw()
        c:text(line, x+18, cy, {size=19, font="serif", max_w=w-36})
        cy = cy + 25
    end
    for word in (home.cfg.note or "Read a little every day."):gmatch("%S+") do
        local next_line = line == "" and word or line .. " " .. word
        if line ~= "" and c:measure(next_line, opts) > w-36 then
            draw()
            if cy+25 > y+h-10 then return end
            line = word
        else line = next_line end
    end
    draw()
end

function tiles.usage(home, ...) home:usageTile(...) end
function tiles.rex(home, ...) home:rexTile(...) end

function tiles.paint(name, home, c, x, y, w, h)
    local count = #c.zones
    local ok = pcall(function()
        local draw = name ~= "paint" and tiles[name]
        if not draw and name:match("^[%w_]+$") then draw = require("kc_tile_" .. name) end
        draw(home, c, x, y, w, h)
    end)
    if ok then return end
    while #c.zones > count do table.remove(c.zones) end
    c:rect(x, y, w, h, Canvas.WHITE)
    c:box(x, y, w, h)
    c:text("Check tile " .. tostring(name), x+16, y+16, {size=15, weight=700, max_w=w-32})
end

return tiles
