-- Lets go of the artwork and covers kept in memory when they are not needed:
-- most of it while a book is read, all of it when SolarUI closes. It comes
-- back from disk (gfx/picstore.lua), so showing it again stays quick.

local Art = require("solarui/gfx/art")
local Cutout = require("solarui/gfx/cutout")
local PicStore = require("solarui/gfx/picstore")
local UIManager = require("ui/uimanager")

local Memory = {}

Memory.WAIT_S = 4   -- seconds a book is open before the memory is its own

local waiting = false

-- A book is open: a little later, if `away()` still says home is not showing,
-- only what home needs to come back at once is kept.
function Memory.restLater(away)
    if waiting then return end
    waiting = true
    UIManager:scheduleIn(Memory.WAIT_S, function()
        waiting = false
        if not away() then return end
        -- (what was just drawn is written first)
        if PicStore.busy() then return Memory.restLater(away) end
        Art.rest("home")
        Cutout.rest()
    end)
end

-- SolarUI closed: nothing is kept.
function Memory.release()
    PicStore.flushAll()
    Art.free()
    Cutout.free()
end

return Memory
