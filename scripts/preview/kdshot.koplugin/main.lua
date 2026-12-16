--[[
Preview helper for scripts/preview.sh. Not installed on the Kindle.

KD_SHOT     where to save the screenshot
KD_ACTIONS  semicolon-separated steps run against the home screen before the shot:
            tap:x,y  hold:x,y  swipe:west|east  wait:seconds  closebook:seconds   (x,y in screen pixels)
KD_SEED     "file=percent,..." reading progress to write before the home screen loads
]]
local DocSettings = require("docsettings")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Screen = require("device").screen

local Shot = WidgetContainer:extend{ name = "kdshot" }

-- Gestures go through UIManager like real touches, so dialogs on top of the home screen get them too.
local function gesture(kind, x, y, direction)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = kind, direction = direction, distance = 400,
        pos = Geom:new{ x = x, y = y, w = 0, h = 0 },
    }))
end

function Shot:init()
    local out = os.getenv("KD_SHOT")
    if not out or Shot.armed then return end
    Shot.armed = true
    -- The SDL power backend has no battery. Use a sample charge for the gallery.
    require("device"):getPowerDevice().getCapacity = function() return 82 end
    for file, pct in (os.getenv("KD_SEED") or ""):gmatch("([^=,]+)=([%d.]+)") do
        local ds = DocSettings:open(file)
        ds:saveSetting("percent_finished", tonumber(pct))
        ds:flush()
    end
    local steps = {}
    for step in (os.getenv("KD_ACTIONS") or ""):gmatch("[^;]+") do table.insert(steps, step) end
    local function run(i)
        local step = steps[i]
        if not step then
            UIManager:scheduleIn(1.5, function()
                Screen:shot(out)
                UIManager:quit()
            end)
            return
        end
        local kind, arg = step:match("^(%a+):(.*)$")
        local delay = 0.8
        if kind == "wait" then
            delay = tonumber(arg) or 1
        elseif kind == "closebook" then
            require("apps/reader/readerui").instance:onHome()
            delay = tonumber(arg) or 3
        elseif kind == "swipe" then
            gesture("swipe", Screen:getWidth() / 2, Screen:getHeight() / 2, arg)
        else
            local x, y = arg:match("(%d+),(%d+)")
            gesture(kind, tonumber(x), tonumber(y))
        end
        UIManager:scheduleIn(delay, function() run(i + 1) end)
    end
    UIManager:scheduleIn(tonumber(os.getenv("KD_SETTLE") or "5"), function() run(1) end)
end

return Shot
