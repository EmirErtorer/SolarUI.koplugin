-- A plugin's full-screen list made with KOReader's Menu, in SolarUI's style:
-- the page turn keys turn its pages and a swipe down closes it.
local H = ...
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local Key = require("device/key")
local list

local function press(name)
    UIManager:sendEvent(Event:new("KeyPress", Key:new(name, {})))
    UIManager:forceRePaint()
end

H.step(1, function()
    local items = {}
    for i = 1, 60 do items[i] = { text = "Chapter " .. i, callback = function() end } end
    list = require("ui/widget/menu"):new({ title = "Chapters", item_table = items, is_popout = false,
        covers_fullscreen = true, is_borderless = true })
    UIManager:show(list)
end)
H.step(1, function()
    H.check(H.find("Chapter 1") ~= nil, "the list opens on its first page")
    press("RPgFwd")
end)
H.step(1, function()
    H.check(H.find("Chapter 1") == nil, "the next page key turns the page")
    press("LPgBack")
end)
H.step(1, function()
    H.check(H.find("Chapter 1") ~= nil, "the previous page key turns back")
    local s = require("device").screen
    H.swipe("south", s:getWidth() / 2, s:getHeight() / 3)
end)
H.step(1, function() H.check(not UIManager:isWidgetShown(list), "a swipe down closes the list") end)
