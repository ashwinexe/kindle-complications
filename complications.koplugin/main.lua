local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")
local Complications = WidgetContainer:extend{ name = "complications", is_doc_only = false }
local dir = debug.getinfo(1, "S").source:match("^@(.*/)[^/]*$") or "./"

local function load_config()
    local cfg = {}
    if lfs.attributes(dir .. "config.lua") then
        local ok, value = pcall(dofile, dir .. "config.lua")
        if not ok or type(value) ~= "table" then return nil, "Check Complications config.lua" end
        cfg = value
    end
    cfg.root = cfg.root or "/mnt/us/documents/Complications"
    if type(cfg.root) ~= "string" or cfg.root:sub(1, 1) ~= "/" then return nil, "Use an absolute root path" end
    if cfg.feed_url and (type(cfg.feed_url) ~= "string" or not cfg.feed_url:match("^https?://")
        or type(cfg.feed_token) ~= "string" or not cfg.feed_token:match("^[%w_%-]+$")) then
        return nil, "Check feed_url and feed_token in Complications config.lua"
    end
    return cfg
end

local function mkdir_p(path)
    local current = ""
    for part in path:gmatch("[^/]+") do
        current = current .. "/" .. part
        if not lfs.attributes(current) then lfs.mkdir(current) end
    end
end

function Complications:books()
    local folder = self.cfg.root .. "/Stack"
    local files = {}
    if lfs.attributes(folder, "mode") == "directory" then
        for name in lfs.dir(folder) do
            local path = folder .. "/" .. name
            if name:sub(1, 1) ~= "." and name:lower():match("%.epub$") and lfs.attributes(path, "mode") == "file" then
                table.insert(files, { name = name, path = path })
            end
        end
    end
    return files
end

function Complications:showHome(start)
    if Complications.home then return end
    local cfg, err = load_config()
    if not cfg then
        UIManager:show(InfoMessage:new{ text = err })
        return
    end
    self.cfg = cfg
    mkdir_p(cfg.root .. "/Stack")
    Complications.home = require("kc_home"):new{ plugin = self, start = start }
    UIManager:show(Complications.home)
end

function Complications:homeClosed(home)
    if Complications.home == home then Complications.home = nil end
end

-- The file browser is rebuilt for many reasons; only put the home screen over it when KOReader
-- starts and when a book was just closed.
function Complications:homeOnFileBrowser()
    local first = not Complications._started
    Complications._started = true
    if not (first or Complications._home_next) then return end
    Complications._home_next = false
    local cfg = load_config()
    if not cfg or cfg.home == false then return end
    UIManager:nextTick(function() self:showHome(os.getenv("KC_START")) end)
end

function Complications:onCloseDocument()
    Complications._home_next = true
end

--- In a book, a tap in the top-left corner goes back to the home screen.
function Complications:onReaderReady()
    local cfg = load_config()
    if not cfg or cfg.home == false or not cfg.home_tap then return end
    local zone = G_defaults:readSetting("DTAP_ZONE_TOP_LEFT")
    self.ui:registerTouchZones({ {
        id = "kc_home_tap",
        ges = "tap",
        screen_zone = { ratio_x = zone.x, ratio_y = zone.y, ratio_w = zone.w, ratio_h = zone.h },
        overrides = { "tap_top_left_corner", "readerfooter_tap", "readerconfigmenu_ext_tap", "readerconfigmenu_tap",
                      "readermenu_ext_tap", "readermenu_tap", "tap_forward", "tap_backward" },
        handler = function() return self.ui:onHome() end,
    } })
    local shown = G_reader_settings:readSetting("kc_home_hint") or 0
    if shown < 5 then  -- the corner is invisible, so say it the first few times
        G_reader_settings:saveSetting("kc_home_hint", shown + 1)
        UIManager:scheduleIn(1, function()  -- after the reader itself is on screen, or it covers this
            UIManager:show(require("ui/widget/notification"):new{
                text = _("Tap the top-left corner to go back to Home"), timeout = 4 })
        end)
    end
end

------------------------------------------------------------------ opening
function Complications:openFile(path)
    local ReaderUI = require("apps/reader/readerui")
    ReaderUI:showReader(path)
end

-- Let KOReader keep control of the user's sleep screen selection.
function Complications:updateCalendar()
    local cfg = load_config()
    if not cfg or not cfg.sleep_calendar then return end
    local folder = cfg.root .. "/.sleep"
    local path = folder .. "/calendar.png"
    local mtime = lfs.attributes(path, "modification")
    local now = os.time()
    if mtime and os.date("%Y-%m-%d", mtime) == os.date("%Y-%m-%d", now) then return end
    mkdir_p(folder)
    local ok, err = require("kc_calendar").writeSleepImage(path .. ".tmp", now)
    if ok then ok, err = os.rename(path .. ".tmp", path) end
    if not ok then logger.warn("Complications calendar", err) end
end

function Complications:init()
    self.ui.menu:registerToMainMenu(self)
    if not self.ui.document then
        self:updateCalendar()
        self:homeOnFileBrowser()
    end
end

function Complications:onResume()
    self:updateCalendar()
end

function Complications:addToMainMenu(items)
    items.complications = {
        text = _("Complications"),
        sorting_hint = "tools",
        callback = function() self:showHome() end,
    }
end

return Complications
