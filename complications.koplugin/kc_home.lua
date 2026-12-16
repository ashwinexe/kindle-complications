--[[
Home screen: one full-screen widget with three faces (modular, big date, dock) and two task views
(reading stack, Rex pane). Clock, battery and the stack are read on the Kindle; weather, usage and Rex
come from the companion feed (see scripts/feed.py) and stay on screen with their age when it is unreachable.
]]
local Device = require("device")
local DocSettings = require("docsettings")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Tiles = require("kc_tiles")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local Screen = Device.screen

local Canvas = require("kc_canvas")
local Calendar = require("kc_calendar")
local BLACK, WHITE, GRAY = Canvas.BLACK, Canvas.WHITE, Canvas.GRAY

local ok_json, json = pcall(require, "rapidjson")
if not ok_json then json = require("json") end

local STATE_WORD = { needs_you = "needs you", working = "working", running = "running", idle = "idle" }
local SERIF = "serif"

local Home = InputContainer:extend{
    name = "kc_home",
    covers_fullscreen = true,
    plugin = nil,      -- the Complications instance (config, state, sync, opening files)
    view = "home",     -- home | stack | rex
    start = nil,       -- optional "face" or "view" to open on (used by previews)
}

------------------------------------------------------------------ small helpers
--- Drop JSON nulls (a userdata in rapidjson) so a missing value is just nil everywhere below.
local function scrub(t)
    for k, v in pairs(t) do
        if type(v) == "table" then scrub(v)
        elseif type(v) == "userdata" or type(v) == "function" then t[k] = nil end
    end
    return t
end

local function read_json(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local raw = f:read(2 * 1024 * 1024)
    f:close()
    local ok, t = pcall(json.decode, raw)
    return ok and type(t) == "table" and scrub(t) or nil
end

--- Join the parts that exist with a middle dot.
local function dotted(...)
    local out = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v and v ~= "" then table.insert(out, tostring(v)) end
    end
    return table.concat(out, " · ")
end

local function shell_quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

--- "7:42", "PM" for a time (now when omitted).
local function clock_parts(t)
    local h = tonumber(os.date("%H", t))
    return ((h + 11) % 12 + 1) .. os.date(":%M", t), h < 12 and "AM" or "PM"
end
local function clock_text(t)
    local digits, ampm = clock_parts(t)
    return digits .. " " .. ampm
end
--- The feed sends sunrise and sunset as "17:55".
local function hm12(s)
    local h, m = tostring(s):match("^(%d+):(%d+)$")
    if not h then return tostring(s) end
    h = tonumber(h)
    return ((h + 11) % 12 + 1) .. ":" .. m .. (h < 12 and " AM" or " PM")
end
--- The big clock: digits with a small AM/PM on their baseline, shrunk together to fit max_w.
local function paint_clock(c, x, y, max_w, size)
    local digits, ampm = clock_parts()
    local function width(s)
        local dw = c:measure(digits, { size = s, weight = 800 })
        return dw, dw + s * 0.05 + c:measure(ampm, { size = s * 0.2, weight = 800 })
    end
    local full = size
    local dw, total = width(size)
    if total > max_w then
        size = math.floor(size * max_w / total)
        dw = width(size)
    end
    y = y + (full - size) * 0.45  -- stay centred in the line box the full size would have had
    c:text(digits, x, y, { size = size, weight = 800, lh = 0.9 })
    c:text(ampm, x + dw + size * 0.05, y + size * 0.62, { size = size * 0.2, weight = 800 })
end
local function date_text() return tostring(tonumber(os.date("%d"))) .. os.date(" %B") end

local function pretty_name(file)
    local s = file:gsub("%.epub$", ""):gsub("^%d%d%d%d%-%d%d%-%d%d%-", ""):gsub("-", " ")
    return (s:gsub("^%l", string.upper))
end

local function domain(url)
    local host = url and url:match("^%a+://([^/]+)")
    return host and (host:gsub("^www%.", "")) or nil
end

--- "added 14 Dec" from the date the build put at the front of the file name.
local function added_text(file)
    local y, m, d = file:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)%-")
    if not y then return nil end
    return "added " .. tonumber(d) .. os.date(" %b", os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
end

local function minutes_text(mins)
    if not mins then return nil end
    if mins < 60 then return mins .. " min" end
    return string.format("%d h %d min", math.floor(mins / 60), mins % 60)
end

------------------------------------------------------------------ lifecycle
function Home:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local range = function() return self.dimen end
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = range } },
        Hold = { GestureRange:new{ ges = "hold", range = range } },
        Swipe = { GestureRange:new{ ges = "swipe", range = range } },
    }
    self.cfg = self.plugin.cfg
    self.prefs = G_reader_settings:readSetting("kc_home") or {}
    self.prefs.face = self.prefs.face == "date" and "date" or "modular"
    self.orig_rotation = Screen:getRotationMode()
    self.zones = {}
    self.stack_page, self.rex_index, self.rex_page = 1, 1, 0
    self.dock = self:dockWanted()
    if self.start == "dock" then self.dock = true
    elseif self.start == "date" or self.start == "modular" then self.prefs.face, self.dock = self.start, false
    elseif self.start == "stack" or self.start == "rex" then self.view = self.start end
    self.tick = function() self:onTick() end
    self.redock = function()
        if not self.shown or Device.screen_saver_mode then return end
        local want = self:dockWanted()
        if want ~= self.dock then self:setDock(want) end
    end
    self:loadStack()
    self:loadFeed()
end

function Home:onShow()
    self.shown = true
    self:applyDock()
    self:fetchFeed()
    self:scheduleTick()
    UIManager:setDirty(self, "full")
    return true
end

function Home:onCloseWidget()
    self.shown = false
    UIManager:unschedule(self.tick)
    UIManager:unschedule(self.redock)
    self:keepAwake(false)
    self.plugin:homeClosed(self)
    UIManager:setDirty(nil, "full")
end

--- Leave the home screen, putting the screen back the way the file browser had it.
function Home:close()
    self:keepAwake(false)
    if Screen:getRotationMode() ~= self.orig_rotation then
        Screen:setRotationMode(self.orig_rotation)
    end
    UIManager:close(self)
end

--- Re-read the stack and the feed files, e.g. after a sync.
function Home:reload()
    self:loadStack()
    self:loadFeed()
    self:refresh()
end

function Home:refresh(kind)
    if self.shown then UIManager:setDirty(self, kind or "ui") end
end

function Home:savePrefs() G_reader_settings:saveSetting("kc_home", self.prefs) end

function Home:scheduleTick()
    UIManager:unschedule(self.tick)
    UIManager:scheduleIn(61 - tonumber(os.date("%S")), self.tick)
end

function Home:onTick()
    if not self.shown then return end
    if self.dock or tonumber(os.date("%M")) % 5 == 0 then self:fetchFeed() end
    self:refresh()
    self:scheduleTick()
end

function Home:onResume()
    self:loadStack()
    self:fetchFeed()
    self:scheduleTick()
    self:refresh()
    UIManager:scheduleIn(1, self.redock) -- the charger may have been plugged or pulled while asleep
end

-- With a delayed sleep screen the 1 s above is too early; this fires once it is really gone.
function Home:onOutOfScreenSaver() UIManager:nextTick(self.redock) end

function Home:onNetworkConnected() self:fetchFeed() end

function Home:onShowingReader() self:close() end

------------------------------------------------------------------ dock (landscape while charging)
function Home:autoDock()
    if self.prefs.dock_on_charge ~= nil then return self.prefs.dock_on_charge end
    return self.cfg.dock_on_charge == true
end

function Home:dockWanted()
    return self:autoDock()
        and Device:getPowerDevice():isCharging() and true or false
end

function Home:keepAwake(on)
    if on == (self._awake or false) then return end
    self._awake = on
    if Device:isKindle() then
        os.execute("lipc-set-prop com.lab126.powerd preventScreenSaver " .. (on and "1" or "0"))
    end
end

function Home:applyDock()
    local want = self.orig_rotation
    if self.dock then
        want = self.prefs.dock_flipped and Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE or Screen.DEVICE_ROTATED_CLOCKWISE
    end
    self:keepAwake(self.dock and Device:getPowerDevice():isCharging())
    if Screen:getRotationMode() ~= want then
        Screen:setRotationMode(want)
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        UIManager:onRotation()
    end
end

function Home:setDock(on)
    if on ~= self.dock then self.view = "home" end
    self.dock = on
    self:applyDock()
    self:refresh("full")
end

-- While asleep the sleep screen owns the rotation, so only settle the dock on wake (see onResume).
function Home:onCharging()
    if not Device.screen_saver_mode then self:setDock(self:dockWanted()) end
end

function Home:onNotCharging()
    if Device.screen_saver_mode then self:keepAwake(false) else self:setDock(false) end
end

------------------------------------------------------------------ data: reading stack (on the Kindle)
function Home:loadStack()
    local st = read_json(self.cfg.root .. "/library.json") or {}
    local opened = {}
    pcall(function()
        for _, h in ipairs(require("readhistory").hist or {}) do opened[h.file] = h.time end
    end)
    local items = {}
    for _, f in ipairs(self.plugin:books()) do
        local meta = (st.items or {})[f.name] or {}
        local pct, done = 0, false
        if DocSettings:hasSidecarFile(f.path) then
            local ds = DocSettings:open(f.path)
            pct = tonumber(ds:readSetting("percent_finished")) or 0
            local summary = ds:readSetting("summary")
            done = type(summary) == "table" and summary.status == "complete"
        end
        if not done then
            local words = tonumber(meta.words) or 0
            table.insert(items, {
                path = f.path, name = f.name, title = meta.title or pretty_name(f.name),
                source = domain(meta.url), added = added_text(f.name), pct = pct, opened = opened[f.path] or 0,
                mins = words > 0 and math.max(1, math.floor(words / 230 + 0.5)) or nil,
            })
        end
    end
    table.sort(items, function(a, b) return a.name > b.name end) -- date-prefixed, so newest first
    local continue
    for _, it in ipairs(items) do
        if it.pct > 0 and it.pct < 1 and (not continue or it.opened > continue.opened) then continue = it end
    end
    self.stack, self.continue = items, continue
end

local function left_text(it)
    if not it.mins then return string.format("%d%%", it.pct * 100) end
    return math.max(1, math.floor(it.mins * (1 - it.pct) + 0.5)) .. " min left"
end

local function meta_text(it)
    return dotted(it.source, it.mins and (it.mins .. " min"))
end

function Home:openItem(it)
    self:close()
    self.plugin:openFile(it.path)
end

function Home:confirmFinish(it)
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = "Mark as finished?\n\n" .. it.title .. "\n\nThis hides it from the stack and keeps the file.",
        ok_text = "Finished",
        ok_callback = function()
            local ds = DocSettings:open(it.path)
            local summary = ds:readSetting("summary") or {}
            summary.status = "complete"
            ds:saveSetting("summary", summary)
            ds:flush()
            self:loadStack()
            self:refresh()
        end,
    })
end

------------------------------------------------------------------ data: feed (from the companion)
function Home:loadFeed()
    local live = (self.cfg.feed_url or os.getenv("KC_START")) and read_json(self.cfg.root .. "/.feed.json") or {}
    local daily = read_json(self.cfg.root .. "/home.json") or {}
    self.feed = live
    if daily.weather and (not live.weather or (daily.generated or 0) > (live.generated or 0)) then
        self.weather = daily.weather
    else
        self.weather = live.weather
    end
end

--- Fetch in the background so an unreachable Mac never freezes the screen.
function Home:fetchFeed()
    if not self.cfg.feed_url or self._fetching then return end
    local dest = self.cfg.root .. "/.feed.json"
    local before = lfs.attributes(dest, "modification") or 0
    local url = (self.cfg.feed_url:gsub("/+$", "")) .. "/home.json"
    os.execute(string.format("(curl -sS -f --max-filesize 2097152 --connect-timeout 3 --max-time 10 -H %s -o %s %s && mv %s %s) >/dev/null 2>&1 &",
        shell_quote("Authorization: Bearer " .. (self.cfg.feed_token or "")),
        shell_quote(dest .. ".tmp"), shell_quote(url), shell_quote(dest .. ".tmp"), shell_quote(dest)))
    self._fetching = true
    local tries = 0
    local function check()
        tries = tries + 1
        if (lfs.attributes(dest, "modification") or 0) ~= before then
            self._fetching = false
            self:loadFeed()
            self:refresh()
        elseif tries < 7 and self.shown then
            UIManager:scheduleIn(2, check)
        else
            self._fetching = false
        end
    end
    UIManager:scheduleIn(1, check)
end

function Home:feedAge() return self.feed.generated and (os.time() - self.feed.generated) or nil end

function Home:syncedText()
    local age = self:feedAge()
    if not age then return self.cfg.feed_url and "Not synced yet" or "No feed set" end
    if age < 90 then return "Synced just now" end
    if age < 3600 then return string.format("Synced %d min ago", math.floor(age / 60)) end
    return "Synced " .. clock_text(self.feed.generated)
end

--- "as of 9:40 AM" once feed data is old enough to mislead, else nil.
function Home:staleText()
    local age = self:feedAge()
    if age and age > 20 * 60 then return "as of " .. clock_text(self.feed.generated) end
end

function Home:batteryText()
    local powerd = Device:getPowerDevice()
    return (powerd:isCharging() and "Charging " or "Battery ") .. (powerd:getCapacity() or 0) .. "%"
end

function Home:sessions() return self.feed.rex and self.feed.rex.sessions or {} end

------------------------------------------------------------------ input
function Home:onTap(_, ges)
    local fn = Canvas.hit(self.zones, ges.pos, "tap")
    if fn then
        local ok, err = pcall(fn)
        if not ok then logger.warn("complications home tap:", err) end
    end
    return true
end

function Home:onHold(_, ges)
    local fn = Canvas.hit(self.zones, ges.pos, "hold")
    if fn then pcall(fn) end
    return true
end

function Home:onSwipe(_, ges)
    local step = ges.direction == "west" and 1 or ges.direction == "east" and -1 or 0
    if step == 0 then return true end
    if self.view == "stack" then
        self:turnStack(step)
    elseif self.view == "rex" then
        self:turnRex(-step)
    elseif self.dock then
        self:setDock(false)
    else
        self.prefs.face = self.prefs.face == "modular" and "date" or "modular"
        self:savePrefs()
        self:refresh("full")
    end
    return true
end

function Home:show(view)
    self.view = view
    if view == "stack" then self:loadStack() end
    self.rex_page = 0
    self:refresh("full")
end

function Home:turnStack(step)
    local page = self.stack_page + step
    if page >= 1 and page <= (self.stack_pages or 1) then
        self.stack_page = page
        self:refresh()
    end
end

function Home:turnRex(step)
    local page = self.rex_page + step
    if page >= 0 and page <= (self.rex_pages or 1) - 1 then
        self.rex_page = page
        self:refresh()
    end
end

function Home:showMenu()
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local function row(text, fn)
        return { { text = text, callback = function() UIManager:close(dialog); fn() end } }
    end
    local auto = self:autoDock()
    dialog = ButtonDialog:new{ buttons = {
        row("Refresh", function() self:reload(); self:fetchFeed() end),
        row("Reading stack", function() self:show("stack") end),
        row(self.dock and "Leave dock face" or "Dock face (landscape)", function() self:setDock(not self.dock) end),
        row("Dock face when charging: " .. (auto and "on" or "off"), function()
            self.prefs.dock_on_charge = not auto
            self:savePrefs()
            self:setDock(self:dockWanted())
        end),
        row("Turn dock face upside down", function()
            self.prefs.dock_flipped = not self.prefs.dock_flipped
            self:savePrefs()
            if self.dock then self:setDock(true) end
        end),
        row("KOReader file browser", function() self:close() end),
    } }
    UIManager:show(dialog)
end

------------------------------------------------------------------ painting
function Home:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local w, h = self.dimen.w, self.dimen.h
    bb:paintRect(x, y, w, h, WHITE)
    local c = Canvas:new(bb, x, y, w, h, w > h and 824 or 618)
    local painter = self.paintModular
    if self.view == "stack" then painter = self.paintStack
    elseif self.view == "rex" then painter = self.paintRex
    elseif w > h then painter = self.paintDock
    elseif self.prefs.face == "date" then painter = self.paintDate end
    local ok, err = pcall(painter, self, c)
    if not ok then
        -- Never take KOReader down over a drawing bug: say what broke and offer the way out.
        logger.warn("complications home paint:", err)
        bb:paintRect(x, y, w, h, WHITE)
        c.zones = {}
        c:text("Home screen error", 26, 40, { size = 24, weight = 800 })
        c:text(tostring(err), 26, 80, { size = 13, max_w = c.W - 52 })
        c:text("Tap anywhere for the file browser.", 26, 110, { size = 15, weight = 600 })
        c:zone(0, 0, c.W, c.H, function() self:close() end)
    end
    self.zones = c.zones
end

local function menu_zone(self, c, x, y, w, h) c:zone(x, y, w, h, function() self:showMenu() end) end

--- Thin row of small readouts between two rules. Returns the y below it.
function Home:strip(c, x, y, w, rule_below)
    local items = {}
    local wx = self.weather
    if wx then
        table.insert(items, "Sunset " .. hm12(wx.sunset))
        table.insert(items, "Rain " .. tostring(wx.rain) .. "%")
        if w > 420 then table.insert(items, "UV " .. tostring(wx.uv)) end
    end
    if self.cfg.feed_url or self.feed.generated then table.insert(items, self:syncedText()) end
    table.insert(items, self:batteryText())
    local opts = { size = 13, weight = 600 }
    local total = 0
    for _, s in ipairs(items) do total = total + c:measure(s, opts) end
    if wx and total + 12 * (#items - 1) > w - 4 then table.remove(items, 2) end  -- crowded: drop Rain
    c:rect(x, y, w, 2)
    c:spread(items, x + 2, y + 10, w - 4, opts)
    if rule_below then c:rect(x, y + 34, w, 2) end
    return y + 36
end

function Home:forecast(c, x, y, col, gap, big)
    for i, d in ipairs(self.weather.days or {}) do
        if i > 4 then break end
        local cx = x + (i - 1) * (col + gap) + col / 2
        c:text(d.day, cx, y, { size = 13, weight = 700, align = "center" })
        c:text(Canvas.ICON[d.icon] or Canvas.ICON.cloud, cx, y + 20, { size = big and 24 or 20, font = "icon", align = "center" })
        c:text(tostring(d.hi) .. "°", cx, y + 52, { size = 16, weight = 700, align = "center" })
        c:text(tostring(d.lo) .. "°", cx, y + 74, { size = 13, color = GRAY, align = "center" })
    end
end

function Home:weatherTile(c, x, y, w)
    local h = 140
    if not self.weather then
        c:box(x, y, w, h)
        local now = os.date("*t")
        local monday = now.day - (now.wday + 5) % 7
        for i = 0, 6 do
            local day = os.time{year=now.year, month=now.month, day=monday+i, hour=12}
            local cx = x+10+(i+0.5)*(w-20)/7
            local today = monday+i == now.day
            c:text(os.date("%a", day), cx, y+24, {size=15, weight=700, align="center"})
            if today then c:dot(cx, y+86, 28, true) end
            c:text(tonumber(os.date("%d", day)), cx, y+71,
                {size=24, weight=800, color=today and WHITE or BLACK, align="center"})
        end
        c:zone(x, y, w, h, function() self.prefs.face="date"; self:savePrefs(); self:refresh("full") end)
        return y+h
    end
    c:box(x, y, w, h)
    local wx = self.weather
    c:text(Canvas.ICON[wx.icon] or Canvas.ICON.cloud, x + 20, y + 22, { size = 40, font = "icon" })
    c:text(tostring(wx.now) .. "°", x + 76, y + 14, { size = 68, weight = 800, lh = 0.95 })
    c:text(wx.cond, x + 20, y + 83, { size = 16, weight = 700, max_w = 250 })
    c:text(string.format("H %s° · L %s° · %s", wx.hi, wx.lo, wx.place or ""), x + 20, y + 106,
        { size = 13, color = GRAY, max_w = 250 })
    c:rect(x + w - 276, y + 16, 2, h - 32)
    self:forecast(c, x + w - 262, y + 23, 56, 6, true)
    c:zone(x, y, w, h, function() self:fetchFeed() end)
    return y + h
end

function Home:readingTile(c, x, y, w, max_rows)
    local items, continue = self.stack, self.continue
    local rest = {}
    for _, it in ipairs(items) do
        if it ~= continue and #rest < max_rows then table.insert(rest, it) end
    end
    local h = 16 + 24 + 8 + (continue and 58 or 0) + #rest * 49 + 12
    if #items == 0 then h = 16 + 24 + 8 + 44 + 12 end
    c:box(x, y, w, h)
    c:zone(x, y, w, h, function() self:show("stack") end)
    local ix, iw = x + 20, w - 40
    c:text("Reading stack", ix, y + 16, { size = 20, weight = 800 })
    c:text(#items .. " unread ›", ix + iw, y + 20, { size = 14, weight = 600, align = "right" })
    local cy = y + 48
    if #items == 0 then
        c:text("All caught up.", ix, cy + 6, { size = 17, font = SERIF, color = GRAY })
        return y + h
    end
    if continue then
        c:box(ix, cy, iw, 50, { r = 12, bw = 0, fill = BLACK })
        local label = "Continue · " .. left_text(continue)
        local lw = c:measure(label, { size = 12.5, weight = 600 })
        c:text(continue.title, ix + 14, cy + 8, { size = 17, font = SERIF, color = WHITE, max_w = iw - 28 - lw - 14 })
        c:text(label, ix + iw - 14, cy + 11, { size = 12.5, weight = 600, color = WHITE, align = "right" })
        c:bar(ix + 14, cy + 36, iw - 28, 5, continue.pct * 100, true)
        c:zone(ix, cy, iw, 50, function() self:openItem(continue) end)
        cy = cy + 58
    end
    for i, it in ipairs(rest) do
        c:text(it.title, ix + 2, cy + 5, { size = 17, font = SERIF, max_w = iw - 4 })
        c:text(meta_text(it), ix + 2, cy + 27, { size = 12.5, color = GRAY, max_w = iw - 4 })
        if i < #rest then c:rect(ix, cy + 47, iw, 1.5) end
        cy = cy + 49
    end
    return y + h
end

function Home:usageTile(c, x, y, w, h)
    c:box(x, y, w, h)
    c:zone(x, y, w, h, function() self:fetchFeed() end)
    local ix, iw = x + 16, w - 32
    c:text("Usage", ix, y + 14, { size = 15, weight = 800 })
    c:text(self:staleText() or "CodexBar", ix + iw, y + 17, { size = 11.5, color = GRAY, align = "right" })
    local meters = self.feed.usage or {}
    if #meters == 0 then
        c:text("No data yet", ix, y + 46, { size = 13, color = GRAY })
        return
    end
    local cy = y + 40
    local pitch = math.min(84, (h - 44) / math.min(3, #meters))  -- spread out in a tall tile
    for i, m in ipairs(meters) do
        if i > 3 then break end
        c:text(m.label, ix, cy, { size = 12.5, weight = 600, max_w = iw - 60 })
        if m.pct then
            c:text(m.pct .. "%", ix + iw, cy, { size = 12.5, weight = 600, align = "right" })
            c:bar(ix, cy + 18, iw, 8, m.pct)
        else
            c:text(m.error or "no data", ix + iw, cy, { size = 12.5, color = GRAY, align = "right" })
        end
        cy = cy + pitch
    end
end

--- A session name and machine, with its status on the right.
function Home:sessionRow(c, s, x, y, w, size)
    local cy = y + size * 0.6
    c:dot(x + 5, cy, 5, s.state ~= "idle")
    local lw = c:text(s.label, x + 18, y, { size = size, weight = 700, max_w = w * 0.5 })
    c:text(s.host, x + 18, y + size * 1.15, { size = size - 2, color = GRAY, max_w = w - 18 })
    if s.state == "needs_you" then
        local tw = c:measure("needs you", { size = size - 1.5, weight = 700 })
        c:box(x + w - tw - 18, y - 2, tw + 18, size * 1.2 + 4, { r = (size * 1.2 + 4) / 2, bw = 0, fill = BLACK })
        c:text("needs you", x + w - 9, y + 1, { size = size - 1.5, weight = 700, color = WHITE, align = "right" })
    else
        c:text(s.detail ~= "" and s.detail or STATE_WORD[s.state] or "", x + w, y + 1,
            { size = size - 1.5, color = GRAY, align = "right", max_w = w - 18 - lw - 12 })
    end
end

function Home:rexTile(c, x, y, w, h)
    c:box(x, y, w, h)
    c:zone(x, y, w, h, function() self:show("rex") end)
    local ix, iw = x + 16, w - 32
    local sessions = self:sessions()
    c:text("Rex", ix, y + 14, { size = 15, weight = 800 })
    local count = #sessions == 1 and "1 session ›" or (#sessions .. " sessions ›")
    c:text(self:staleText() or count, ix + iw, y + 17, { size = 11.5, color = GRAY, align = "right" })
    if #sessions == 0 then
        c:text(self.feed.rex and "No sessions open" or "No data yet", ix, y + 46, { size = 13, color = GRAY })
        return
    end
    local rows = math.min(#sessions, math.floor((h - 44) / 30))
    local pitch = math.min(44, (h - 44) / rows)  -- spread out in a tall tile
    for i = 1, rows do
        self:sessionRow(c, sessions[i], ix, y + 44 + (i - 1) * pitch, iw, 13)
    end
end

function Home:footer(c, index)
    local cy = c.H - 28
    for i = 1, 2 do
        c:dot(c.W / 2 + (i - 1.5) * 16, cy, 4, i == index)
    end
    c:text("Menu", c.W - 26, cy - 9, { size = 13, weight = 600, align = "right" })
    menu_zone(self, c, c.W - 130, c.H - 64, 130, 64)
end

-- A long press chooses a tile without editing files over USB. Automatic follows the feed.
function Home:pickTile(index)
    local ButtonDialog = require("ui/widget/buttondialog")
    local buttons, dialog = {}
    local function choice(name, label)
        table.insert(buttons, {{text=label, callback=function()
            UIManager:close(dialog)
            self.prefs["tile" .. index] = name
            self:savePrefs()
            self:refresh("full")
        end}})
    end
    choice(nil, "Use configured default")
    choice("note", "Note")
    choice("battery", "Battery")
    choice("year", "Year progress")
    choice("usage", "Usage")
    choice("rex", "Rex")
    dialog = ButtonDialog:new{buttons=buttons}
    UIManager:show(dialog)
end

function Home:paintModular(c)
    local x, w = 26, c.W - 52
    local day_w = c:text(os.date("%A"), x + w, 66, { size = 30, weight = 800, align = "right" })
    paint_clock(c, x - 3, 24, w - day_w - 20, 120)
    c:text(date_text(), x + w, 102, { size = 20, color = GRAY, align = "right" })
    menu_zone(self, c, c.W / 2, 0, c.W / 2, 132)
    local y = self:strip(c, x, 143, w, true) + 11
    y = self:weatherTile(c, x, y, w) + 11
    local rows = math.max(0, math.floor((c.H - 62 - y - 146 - 11 - 60 - (self.continue and 58 or 0)) / 49))
    y = self:readingTile(c, x, y, w, rows) + 11
    local half = (w - 12) / 2
    local h = math.max(146, c.H - 62 - y)  -- a short stack leaves room; the bottom row takes it
    local slots = self.cfg.tiles or {}
    c:zone(x, y, half, h, nil, function() self:pickTile(1) end)
    c:zone(x + half + 12, y, half, h, nil, function() self:pickTile(2) end)
    Tiles.paint(self.prefs.tile1 or slots[1] or (self.feed.usage and "usage" or "note"), self, c, x, y, half, h)
    Tiles.paint(self.prefs.tile2 or slots[2] or (self.feed.rex and "rex" or "year"), self, c, x + half + 12, y, half, h)
    self:footer(c, 1)
end

function Home:paintDate(c)
    local x, w = 26, c.W - 52
    local now = os.date("*t")
    c:text(os.date("%B %Y"), x, 24, { size = 24, weight = 800 })
    c:text(clock_text(), x + w, 24, { size = 24, weight = 800, align = "right" })
    menu_zone(self, c, c.W / 2, 0, c.W / 2, 70)

    -- month grid, Monday first, over the day numeral
    local top, bottom = 67, c.H - 192
    c:text(tostring(now.day), c.W / 2, top + (bottom - top - 440) / 2, { size = 440, weight = 800, lh = 1, color = Canvas.FAINT, align = "center" })
    Calendar.paintGrid(c, now, x, w, top, bottom)

    -- three complications
    local tw, ty, th = (w - 24) / 3, c.H - 178, 132
    local wx = self.weather
    c:box(x, ty, tw, th)
    if wx then
        c:text(Canvas.ICON[wx.icon] or Canvas.ICON.cloud, x + 16, ty + 22, { size = 28, font = "icon" })
        c:text(tostring(wx.now) .. "°", x + 58, ty + 16, { size = 44, weight = 800, lh = 1 })
        c:text(wx.cond, x + 16, ty + 84, { size = 12.5, weight = 600, max_w = tw - 32 })
        c:text(string.format("H %s° · L %s°", wx.hi, wx.lo), x + 16, ty + 100, { size = 12.5, color = GRAY })
    else
        Tiles.paint("year", self, c, x, ty, tw, th)
    end
    c:zone(x, ty, tw, th, function() self:fetchFeed() end)

    local sx = x + tw + 12
    c:box(sx, ty, tw, th, { bw = 0, fill = BLACK })
    c:text(tostring(#self.stack), sx + 16, ty + 16, { size = 44, weight = 800, lh = 1, color = WHITE })
    c:text("unread ›", sx + 16, ty + 84, { size = 12.5, weight = 600, color = WHITE })
    c:text("Reading stack", sx + 16, ty + 100, { size = 12.5, color = WHITE })
    c:zone(sx, ty, tw, th, function() self:show("stack") end)

    local ux = sx + tw + 12
    local m = (self.feed.usage or {})[1]
    c:box(ux, ty, tw, th)
    if m and m.pct then
        c:text(m.pct .. "%", ux + 16, ty + 16, { size = 44, weight = 800, lh = 1 })
        c:bar(ux + 16, ty + 80, tw - 32, 8, m.pct)
        c:text(m.label, ux + 16, ty + 98, { size = 12.5, weight = 600, max_w = tw - 32 })
    else
        Tiles.paint("battery", self, c, ux, ty, tw, th)
    end
    c:zone(ux, ty, tw, th, function() self:fetchFeed() end)
    self:footer(c, 2)
end

function Home:paintDock(c)
    local x, w = 26, 376
    -- left: date, clock, continue, readouts
    c:text(os.date("%A"), x, 26, { size = 30, weight = 800 })
    c:text(date_text(), x, 62, { size = 20, color = GRAY })
    c:text("Menu", x + w, 34, { size = 13, weight = 600, align = "right" })
    menu_zone(self, c, x + w - 120, 0, 120, 90)
    paint_clock(c, x - 4, 216, w, 168)
    local it = self.continue or self.stack[1]
    local by = c.H - 26 - 95
    c:box(x, by, w, 59, { bw = 0, fill = BLACK })
    if it then
        local right = #self.stack .. " unread ›"
        local rw = c:measure(right, { size = 15, weight = 700 })
        c:text(it.title, x + 18, by + 13, { size = 15, weight = 700, color = WHITE, max_w = w - 36 - rw - 14 })
        c:text(right, x + w - 18, by + 13, { size = 15, weight = 700, color = WHITE, align = "right" })
        c:bar(x + 18, by + 40, w - 36, 5, it.pct * 100, true)
        c:zone(x, by, w, 59, function() self:openItem(it) end)
    else
        c:text("All caught up.", x + 18, by + 20, { size = 15, weight = 700, color = WHITE })
        c:zone(x, by, w, 59, function() self:show("stack") end)
    end
    self:strip(c, x, by + 69, w, false)

    -- right: weather, agents, usage
    local rx = x + w + 20
    local wx = self.weather
    local sessions = self:sessions()
    if not self.feed.rex and not self.feed.usage then
        if wx then
            c:box(rx, 26, w, 162)
            c:text(tostring(wx.now) .. "°", rx+20, 44, {size=76, weight=800})
            c:text(wx.cond, rx+20, 135, {size=15, weight=700, max_w=150})
            self:forecast(c, rx+w-194, 62, 40, 4, false)
        else
            Tiles.paint("note", self, c, rx, 26, w, 162)
        end
        c:box(rx, 202, w, c.H-228)
        c:text(os.date("%B %Y"), rx+w/2, 222, {size=20, weight=800, align="center"})
        Calendar.paintGrid(c, os.date("*t"), rx+12, w-24, 252, c.H-32, 46)
        return
    end
    if wx then
        c:box(rx, 26, w, 162)
        c:text(tostring(wx.now) .. "°", rx + 20, 44, { size = 84, weight = 800, lh = 0.95 })
        c:text(wx.cond, rx + 20, 128, { size = 15, weight = 700, max_w = 150 })
        c:text(string.format("H %s° · L %s°", wx.hi, wx.lo), rx + 20, 150, { size = 13, color = GRAY })
        c:rect(rx + w - 206, 44, 2, 126)
        self:forecast(c, rx + w - 194, 62, 40, 4, false)
    else
        Tiles.paint("note", self, c, rx, 26, w, 162)
    end
    c:zone(rx, 26, w, 162, function() self:fetchFeed() end)

    local uy = c.H - 26 - 101
    local ay, ah = 202, uy - 14 - 202
    if not self.feed.rex then
        Tiles.paint("usage", self, c, rx, ay, w, c.H - 26 - ay)
        return
    end
    c:box(rx, ay, w, ah)
    c:zone(rx, ay, w, ah, function() self:show("rex") end)
    c:text("Agents", rx + 20, ay + 18, { size = 20, weight = 800 })
    c:text(self:staleText() or ("Rex · " .. #sessions .. (#sessions == 1 and " session ›" or " sessions ›")),
        rx + w - 20, ay + 24, { size = 13, weight = 600, align = "right" })
    local cy = ay + 56
    local first = sessions[1]
    local from = 1
    if first and first.state == "needs_you" then
        c:box(rx + 20, cy, w - 40, 59, { r = 12, bw = 0, fill = BLACK })
        c:text(first.label .. " needs you", rx + 34, cy + 9, { size = 18, weight = 800, color = WHITE, max_w = w - 68 })
        c:text(dotted(first.host, first.detail), rx + 34, cy + 33,
            { size = 14, color = WHITE, max_w = w - 68 })
        cy, from = cy + 71, 2
    end
    if #sessions == 0 then
        c:text(self.feed.rex and "No sessions open" or "No data yet", rx + 20, cy, { size = 14, color = GRAY })
    end
    for i = from, #sessions do
        if cy + 36 > ay + ah - 12 then break end
        self:sessionRow(c, sessions[i], rx + 20, cy, w - 40, 17)
        cy = cy + 36
    end

    if not self.feed.usage then
        c:button("Reading stack", rx, uy+16, w, 60, function() self:show("stack") end)
        return
    end
    c:box(rx, uy, w, 101)
    c:text("Usage", rx + 20, uy + 16, { size = 18, weight = 800 })
    c:text(self:staleText() or "CodexBar", rx + w - 20, uy + 21, { size = 13, color = GRAY, align = "right" })
    local meters = self.feed.usage or {}
    local cols = math.max(1, math.min(3, #meters))
    local mw = (w - 40 - (cols - 1) * 12) / cols
    for i, m in ipairs(meters) do
        if i > 3 then break end
        local mx = rx + 20 + (i - 1) * (mw + 12)
        local label = m.label:gsub(" · ", " ")
        if cols == 3 then label = label:gsub(" week$", " wk") end  -- three columns are narrow
        local pw = m.pct and c:text(m.pct .. "%", mx + mw, uy + 48, { size = 13, weight = 600, align = "right" }) or 0
        c:text(label, mx, uy + 48, { size = 13, weight = 600, max_w = mw - pw - 6 })
        if m.pct then
            c:bar(mx, uy + 70, mw, 12, m.pct)
        else
            c:text("no data", mx, uy + 68, { size = 13, color = GRAY })
        end
    end
    if #meters == 0 then c:text("No data yet", rx + 20, uy + 52, { size = 13, color = GRAY }) end
    c:zone(rx, uy, w, 101, function() self:fetchFeed() end)
end

--- Header shared by the task views: a way home, a title, and two short lines on the right.
function Home:taskHeader(c, title, line1, line2)
    c:button("‹ Home", 26, 24, 96, 46, function() self:show("home") end)
    c:text(title, 136, 29, { size = 30, weight = 800 })
    c:text(line1 or "", c.W - 26, 28, { size = 13, color = GRAY, align = "right" })
    c:text(line2 or "", c.W - 26, 45, { size = 13, color = GRAY, align = "right" })
end

function Home:paintStack(c)
    local items = self.stack
    local total = 0
    for _, it in ipairs(items) do total = total + (it.mins or 0) end
    self:taskHeader(c, "Reading stack", #items .. " unread", total > 0 and minutes_text(total) or nil)
    local x, w = 26, c.W - 52
    c:rect(x, 82, w, 2)
    if #items == 0 then
        c:text("All caught up.", c.W / 2, c.H / 2 - 30, { size = 26, font = SERIF, align = "center" })
        c:text("Copy an EPUB into your Stack folder.", c.W / 2, c.H / 2 + 10, { size = 14, color = GRAY, align = "center" })
        return
    end
    local row_h = 74
    local per_page = math.max(1, math.floor((c.H - 84 - 12 - 48 - 24) / row_h))
    self.stack_pages = math.ceil(#items / per_page)
    self.stack_page = math.max(1, math.min(self.stack_page, self.stack_pages))
    local y = 84
    for i = (self.stack_page - 1) * per_page + 1, math.min(#items, self.stack_page * per_page) do
        local it = items[i]
        local in_progress = it.pct > 0 and it.pct < 1
        c:text(it.title, x + 2, y + 13, { size = 19, font = SERIF, max_w = w - 4 - 118 })
        c:text(dotted(it.source, it.added), x + 2, y + 41, { size = 13, color = GRAY, max_w = w - 4 - 118 })
        if in_progress then
            local label = it == self.continue and "Continue" or string.format("%d%%", it.pct * 100)
            local lw = c:measure(label, { size = 12.5, weight = 700 })
            c:box(x + w - lw - 18, y + 16, lw + 18, 21, { r = 10.5, bw = 0, fill = BLACK })
            c:text(label, x + w - 9, y + 19, { size = 12.5, weight = 700, color = WHITE, align = "right" })
            c:bar(x + w - 92, y + 46, 92, 8, it.pct * 100)
        elseif it.mins then
            c:text(it.mins .. " min", x + w - 2, y + 27, { size = 15, weight = 700, align = "right" })
        end
        c:rect(x, y + row_h - 1.5, w, 1.5)
        c:zone(x, y, w, row_h, function() self:openItem(it) end, function() self:confirmFinish(it) end)
        y = y + row_h
    end
    local by = c.H - 24 - 48
    if self.stack_pages > 1 then
        if self.stack_page > 1 then c:button("‹ Previous", x, by, 150, 48, function() self:turnStack(-1) end) end
        c:text(string.format("Page %d of %d", self.stack_page, self.stack_pages), c.W / 2, by + 16,
            { size = 13, weight = 600, align = "center" })
        if self.stack_page < self.stack_pages then
            c:button("Next ›", x + w - 150, by, 150, 48, function() self:turnStack(1) end)
        end
    else
        c:text("Hold a title to mark it finished.", c.W / 2, by + 16, { size = 13, color = GRAY, align = "center" })
    end
end

function Home:chooseRexSession()
    local Menu = require("ui/widget/menu")
    local items = {}
    for i, s in ipairs(self:sessions()) do
        items[i] = {
            text = dotted(s.label, STATE_WORD[s.state]),
            mandatory = s.host,
            bold = i == self.rex_index,
            session = s,
            index = i,
        }
    end
    UIManager:show(Menu:new{
        title = "Rex sessions",
        item_table = items,
        is_popout = false,
        covers_fullscreen = true,
        onMenuSelect = function(menu, item)
            UIManager:close(menu)
            local sessions, index = self:sessions(), item.index
            if sessions[index] ~= item.session then
                index = nil
                for i, s in ipairs(sessions) do
                    if s.label == item.session.label and s.host == item.session.host then
                        index = i
                        break
                    end
                end
            end
            if not index then return end
            self.rex_index, self.rex_page = index, 0
            self:refresh()
        end,
    })
end

function Home:paintRex(c)
    local sessions = self:sessions()
    local captured = self.feed.rex and self.feed.rex.captured
    self:taskHeader(c, "Rex", captured and ("captured " .. clock_text(captured)) or self:syncedText(),
        "read-only")
    local x, w = 26, c.W - 52
    local by = c.H - 24 - 48
    c:button("Refresh", c.W / 2 - 75, by, 150, 48, function() self:fetchFeed() end)
    if #sessions == 0 then
        c:text(self.feed.rex and "No sessions open." or "No Rex data yet.", c.W / 2, c.H / 2 - 30,
            { size = 26, font = SERIF, align = "center" })
        c:text(self.cfg.feed_url and "The companion feed has not answered." or "Set feed_url in config.lua.",
            c.W / 2, c.H / 2 + 10, { size = 14, color = GRAY, align = "center" })
        return
    end
    self.rex_index = math.max(1, math.min(self.rex_index, #sessions))

    local s = sessions[self.rex_index]
    c:button(dotted(s.host, s.label) .. " ▾", x, 82, w, 44,
        function() self:chooseRexSession() end, { size = 14 })

    -- the pane, newest lines at the bottom
    local top, bottom = 138, by - 12 - 20 - 10
    c:box(x, top, w, bottom - top)
    local line_h = 19.4
    local visible = math.max(1, math.floor((bottom - top - 28) / line_h))
    local lines = s.lines or {}
    self.rex_pages = math.max(1, math.ceil(#lines / visible))
    self.rex_page = math.max(0, math.min(self.rex_page, self.rex_pages - 1))
    local last = math.max(math.min(#lines, visible), #lines - self.rex_page * visible) -- older pages stay full
    local first = math.max(1, last - visible + 1)
    local ly = bottom - 14 - (last - first + 1) * line_h
    for i = first, last do
        c:text(lines[i], x + 18, ly, { size = 12.5, font = "mono", max_w = w - 36, lh = 1.55 })
        ly = ly + line_h
    end
    if #lines == 0 then
        c:text(s.text == false and "Terminal text is hidden for this session."
            or "Nothing on this pane.", x + 18, top + 16, { size = 13, color = GRAY })
    end

    local agent = s.agent and s.agent ~= "" and s.agent or "shell"
    c:text(agent .. " · " .. (s.detail ~= "" and s.detail or STATE_WORD[s.state] or ""), x + 2, bottom + 10,
        { size = 13, weight = 600, max_w = w - 4 })
    if self.rex_page < self.rex_pages - 1 then c:button("‹ Older", x, by, 150, 48, function() self:turnRex(1) end) end
    if self.rex_page > 0 then c:button("Newer ›", x + w - 150, by, 150, 48, function() self:turnRex(-1) end) end
end

return Home
