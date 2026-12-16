--[[
Drawing helpers for the home screen.

Layouts are written in design units: 618 across in portrait, 824 in landscape, which is half the
Paperwhite 5 panel. The canvas scales them to whatever screen it is given and collects tap zones.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")

local PLUGIN_DIR = debug.getinfo(1, "S").source:match("^@(.*/)[^/]*$") or "./"

local Canvas = {}
Canvas.__index = Canvas

Canvas.BLACK = Blitbuffer.COLOR_BLACK
Canvas.WHITE = Blitbuffer.COLOR_WHITE
Canvas.GRAY = Blitbuffer.Color8(0x44)   -- secondary text
Canvas.TRACK = Blitbuffer.Color8(0x66)  -- progress track on black
Canvas.FAINT = Blitbuffer.Color8(0xD4)  -- the big date numeral

-- Fonts shipped with the plugin (paths are relative to KOReader's fonts folder) and ones KOReader has.
local INTER = { [400] = "Inter-Regular.ttf", [600] = "Inter-SemiBold.ttf", [700] = "Inter-Bold.ttf",
                [800] = "Inter-ExtraBold.ttf" }
local FALLBACK = { [400] = "noto/NotoSans-Regular.ttf", [600] = "noto/NotoSans-Bold.ttf",
                   [700] = "noto/NotoSans-Bold.ttf", [800] = "noto/NotoSans-Bold.ttf" }
local NAMED = { serif = "noto/NotoSerif-Bold.ttf", mono = "droid/DroidSansMono.ttf", icon = "nerdfonts/symbols.ttf" }

-- Weather Icons glyphs in KOReader's bundled symbols font.
Canvas.ICON = {
    sun = "\u{E30D}", sun_cloud = "\u{E302}", cloud = "\u{E312}", fog = "\u{E313}",
    rain = "\u{E318}", snow = "\u{E31A}", storm = "\u{E31D}",
}

function Canvas:new(bb, x, y, w, h, base)
    local o = setmetatable({}, self)
    o.bb, o.x0, o.y0 = bb, x, y
    o.unit = w / base
    o.W, o.H = base, h / o.unit
    o.zones = {}
    return o
end

function Canvas:px(u) return math.floor(u * self.unit + 0.5) end

local function face_for(opts, px)
    -- Font:getFace scales its size argument by the screen; undo that so `px` is exact.
    local arg = (px - 0.5) * 600 / math.min(Screen:getWidth(), Screen:getHeight())
    if opts.font then return Font:getFace(NAMED[opts.font], arg) end
    local weight = opts.weight or 400
    return Font:getFace("../" .. PLUGIN_DIR .. "fonts/" .. INTER[weight], arg)
        or Font:getFace(FALLBACK[weight], arg)
end

--- Draw one line of text. (x, y) is the top left of its line box, or the right edge / centre for
-- align = "right" / "center". Sizes and positions are in design units. Returns the width drawn.
-- opts: size, weight (400/600/700/800), font ("serif"/"mono"/"icon"), color, align, max_w, lh, measure
function Canvas:text(str, x, y, opts)
    opts = opts or {}
    str = tostring(str or "")
    if str == "" then return 0 end
    local size = opts.size or 13
    local tw = TextWidget:new{
        text = str,
        face = face_for(opts, math.max(6, self:px(size))),
        fgcolor = opts.color or Canvas.BLACK,
        padding = 0,
        max_width = opts.max_w and self:px(opts.max_w) or nil,
    }
    local sz = tw:getSize()
    local w = sz.w / self.unit
    if not opts.measure then
        local X = self.x0 + self:px(x)
        if opts.align == "right" then X = self.x0 + self:px(x) - sz.w
        elseif opts.align == "center" then X = self.x0 + self:px(x) - math.floor(sz.w / 2) end
        -- Centre the glyph box in a CSS-like line box so layouts carry over from the mockups.
        local line = self:px(size * (opts.lh or 1.2))
        tw:paintTo(self.bb, X, self.y0 + self:px(y) + math.floor((line - sz.h) / 2))
    end
    tw:free()
    return w
end

function Canvas:measure(str, opts)
    local o = {}
    for k, v in pairs(opts or {}) do o[k] = v end
    o.measure = true
    return self:text(str, 0, 0, o)
end

function Canvas:rect(x, y, w, h, color)
    self.bb:paintRect(self.x0 + self:px(x), self.y0 + self:px(y), math.max(1, self:px(w)), math.max(1, self:px(h)),
        color or Canvas.BLACK)
end

--- Rounded box. opts: r (radius), bw (border width, 0 for none), fill, color
function Canvas:box(x, y, w, h, opts)
    opts = opts or {}
    local X, Y, W, H = self.x0 + self:px(x), self.y0 + self:px(y), self:px(w), self:px(h)
    local r = self:px(opts.r or 18)
    if opts.fill then self.bb:paintRoundedRect(X, Y, W, H, opts.fill, r) end
    local bw = opts.bw == nil and 2 or opts.bw
    if bw > 0 then self.bb:paintBorder(X, Y, W, H, math.max(1, self:px(bw)), opts.color or Canvas.BLACK, r) end
end

--- Progress bar: outlined on white, or a light fill on a grey track when `on_black`.
function Canvas:bar(x, y, w, h, pct, on_black)
    pct = math.max(0, math.min(100, tonumber(pct) or 0))
    local r = h / 2
    if on_black then
        self:box(x, y, w, h, { r = r, bw = 0, fill = Canvas.TRACK })
        if pct > 0 then self:box(x, y, math.max(h, w * pct / 100), h, { r = r, bw = 0, fill = Canvas.WHITE }) end
    else
        self:box(x, y, w, h, { r = r, bw = 1.5 })
        if pct > 0 then self:box(x, y, math.max(h, w * pct / 100), h, { r = r, bw = 0, fill = Canvas.BLACK }) end
    end
end

function Canvas:dot(cx, cy, r, filled, color)
    local R = math.max(2, self:px(r))
    self.bb:paintCircle(self.x0 + self:px(cx), self.y0 + self:px(cy), R, color or Canvas.BLACK,
        (not filled) and math.max(1, self:px(2)) or nil)
end

--- A pill-shaped button with centred text. Returns nothing; registers `fn` as its tap action.
function Canvas:button(label, x, y, w, h, fn, opts)
    opts = opts or {}
    self:box(x, y, w, h, { r = h / 2, fill = opts.inverted and Canvas.BLACK or nil })
    self:text(label, x + w / 2, y + (h - (opts.size or 15) * 1.2) / 2,
        { size = opts.size or 15, weight = 700, align = "center", color = opts.inverted and Canvas.WHITE or nil,
          max_w = w - 16 })
    if fn then self:zone(x, y, w, h, fn) end
end

--- Items spread evenly across a row, first flush left and last flush right.
function Canvas:spread(items, x, y, w, opts)
    local widths, total = {}, 0
    for i, s in ipairs(items) do
        widths[i] = self:measure(s, opts)
        total = total + widths[i]
    end
    local gap = #items > 1 and (w - total) / (#items - 1) or 0
    local cx = x
    for i, s in ipairs(items) do
        self:text(s, cx, y, opts)
        cx = cx + widths[i] + gap
    end
end

function Canvas:zone(x, y, w, h, tap, hold)
    table.insert(self.zones, { x = self.x0 + self:px(x), y = self.y0 + self:px(y), w = self:px(w), h = self:px(h),
                               tap = tap, hold = hold })
end

--- The most recently registered zone containing the point wins, so inner zones beat the tile under them.
function Canvas.hit(zones, pos, kind)
    for i = #zones, 1, -1 do
        local z = zones[i]
        if z[kind] and pos.x >= z.x and pos.x < z.x + z.w and pos.y >= z.y and pos.y < z.y + z.h then
            return z[kind]
        end
    end
end

return Canvas
