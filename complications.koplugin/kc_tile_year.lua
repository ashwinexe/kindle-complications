-- Example extension. Put "year" in either Modular tile slot.
return function(home, c, x, y, w, h)
    local today = os.date("*t")
    local days = os.date("*t", os.time{year=today.year, month=12, day=31}).yday
    c:box(x, y, w, h)
    c:text(tostring(today.year), x+18, y+16, {size=15, weight=800})
    c:text("Day " .. today.yday, x+18, y+h/2-20, {size=32, weight=800})
    c:bar(x+18, y+h-30, w-36, 10, 100*today.yday/days)
end
