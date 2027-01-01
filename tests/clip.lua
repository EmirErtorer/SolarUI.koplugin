-- Painting a part of the window alone (ui/clip.lua) puts there exactly what
-- painting all of it does, on every screen, with a dialog and a notice up,
-- upright and turned; and elements still know where they are afterwards.
-- Run: cd <emulator>/koreader && ./luajit <repo>/tests/clip.lua <repo>

local REPO = arg[1] or "."
local Kit = dofile(REPO .. "/tests/kit.lua").boot(REPO)
G_reader_settings:saveSetting("home_dir", require("datastorage"):getDataDir() .. "/Books")

local Clip = require("solarui/ui/clip")
local Dialog = require("solarui/ui/dialog")
local Geom = require("ui/geometry")
local Host = require("solarui/host")
local Library = require("solarui/data/library")
local Blitbuffer = require("ffi/blitbuffer")
local Settings = require("solarui/settings")
local Theme = require("solarui/theme")
local UIManager = require("ui/uimanager")
local ffi = require("ffi")

local Screen = Kit.Screen
local REGIONS = 8
local SCREENS = { "home", "library", "dossier", "collections", "history", "search", "settings", "fonts", "topbar", "launcher", "iconpick",
    "metaedit", "colourpick", "annotations", "updates", "garden", "gardenjournal", "gardennotes", "gardenpage", "dialogs", "gardenpet" }
local book = Library.all()[1]
local PARAMS = { dossier = { path = book }, metaedit = { path = book }, annotations = { path = book, kind = "highlights" },
    iconpick = { current = "pen", on_pick = function() end }, colourpick = { title = "Accent", current = "#2F5D46", on_pick = function() end } }

math.randomseed(7)
local real_time, time_now = os.time, os.time()   -- (pictures that follow the clock stay put)
os.time = function(t) return t and real_time(t) or time_now end

-- The screen's pixels, kept.
local function copy()
    local bb = Screen.bb
    local bytes = tonumber(bb.stride) * (bb:getRotation() % 2 == 0 and bb:getHeight() or bb:getWidth())
    return ffi.string(bb.data, bytes)
end

-- Every place in the tree, as text.
local function places(el, out)
    out = out or {}
    out[#out + 1] = tostring(el.x) .. "," .. tostring(el.y)
    for _i, c in ipairs(el.children or {}) do places(c, out) end
    return out
end

-- Paint random parts of `host` over scribbles: nothing may differ from the whole.
local function check(host, what)
    host:paintTo(Screen.bb, 0, 0)
    host:paintTo(Screen.bb, 0, 0)   -- (the second time nothing is being made for the first time)
    local whole, at = copy(), table.concat(places(host.root), " ")
    local W, H = Screen:getWidth(), Screen:getHeight()
    local bad
    for _i = 1, REGIONS do
        local w, h = math.random(3, math.floor(W * .7)), math.random(3, math.floor(H * .4))
        local r = Geom:new({ x = math.random(0, W - w), y = math.random(0, H - h), w = w, h = h })
        Screen.bb:paintRect(r.x, r.y, r.w, r.h, Blitbuffer.COLOR_GRAY_5)
        Clip.part(r, function(bb, x, y) host:paintTo(bb, x, y) end)
        if copy() ~= whole then
            bad = string.format("%d,%d %dx%d", r.x, r.y, r.w, r.h)
            host:paintTo(Screen.bb, 0, 0)
        end
    end
    Kit.ok(not bad, what .. ": a part painted alone is the same picture (" .. tostring(bad) .. ")")
    Kit.ok(table.concat(places(host.root), " ") == at, what .. ": every element is still where it was")
end

for _i, turned in ipairs({ false, true }) do
    if turned then Screen:setRotationMode(Screen.DEVICE_ROTATED_CLOCKWISE or 1) end
    for _j, id in ipairs(SCREENS) do
        Settings.set("mode", turned and "dark" or "light")
        Theme.refresh()
        local host = Host:new({})
        local name = id .. (turned and " turned" or "")
        local ok, err = pcall(function()
            local s = require("solarui/screens/" .. id):new(PARAMS[id])
            host:setRoot(s:build({ w = Screen:getWidth(), h = Screen:getHeight() }))
            check(host, name)
            host.overlay = Dialog.confirm({ title = "A question", text = "Is it the same?", on_ok = function() end }, function() end, Screen:getWidth())
            host.notice = Dialog.toast("A notice")
            host:layoutOverlays()
            check(host, name .. " with a dialog")
        end)
        Kit.ok(ok, name .. ": " .. tostring(err))
    end
end

-- what is refreshed, and when the whole window is painted after all
do
    local host = Host:new({})
    host:setRoot(require("solarui/screens/settings"):new():build({ w = Screen:getWidth(), h = Screen:getHeight() }))
    local painted, dirty = 0, {}
    local paint, set, top = Host.paintTo, UIManager.setDirty, UIManager.getTopmostVisibleWidget
    Host.paintTo = function(...) painted = painted + 1; return paint(...) end
    UIManager.setDirty = function(_um, widget, _mode, region) dirty = { widget, region } end
    local above
    UIManager.getTopmostVisibleWidget = function() return above or host end
    local r = Geom:new({ x = 10, y = 10, w = 50, h = 40 })
    Clip.refresh(host, "ui", r)
    Kit.ok(painted == 0 and dirty[1] == host, "a window never painted is painted whole")
    host:paintTo(Screen.bb, 0, 0)
    Clip.refresh(host, "ui", r)
    Kit.ok(painted == 2 and dirty[1] == nil and dirty[2].w == 50, "a painted one only where it changed")
    above = {}
    Clip.refresh(host, "ui", r)
    Kit.ok(painted == 2 and dirty[1] == host, "not under another window")
    above = nil
    UIManager._dirty[host] = true
    Clip.refresh(host, "ui", r)
    Kit.ok(painted == 2 and dirty[1] == host, "not when all of it is painted next anyway")
    UIManager._dirty[host] = nil
    Clip.refresh(host, "ui", Geom:new({ x = -20, y = Screen:getHeight() - 10, w = 60, h = 40 }))
    Kit.ok(dirty[2].x == 0 and dirty[2].w == 40 and dirty[2].h == 10, "a part over the edge of the screen ends there")
    Host.paintTo, UIManager.setDirty, UIManager.getTopmostVisibleWidget = paint, set, top
end

Kit.finish("clip")
