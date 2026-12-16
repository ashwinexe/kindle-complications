-- Optional. Copy to config.lua next to main.lua. Restart KOReader after editing.
return {
    root = "/mnt/us/documents/Complications",
    home = true,             -- open on startup and after closing a book
    home_tap = false,        -- take over KOReader's top-left page flipping shortcut
    dock_on_charge = false,  -- start in landscape on charge and stay awake
    sleep_calendar = false,  -- write .sleep/calendar.png for KOReader's image folder
    note = "Read a little every day.",
    -- Two tiles under the reading stack on Modular. Swap them or add a local module.
    -- tiles = { "note", "battery" },  -- also "usage", "rex" or a module name
    -- feed_url = "http://companion.local:8377",
    -- feed_token = "",       -- copy locally from .feed_token, never commit it
}
