-- Pictures cut to a shape and kept: a widget paints itself once into a
-- buffer of its own, the buffer is made see-through outside the shapes it
-- names, and from then on it is only blended in. Used for book covers, so
-- no cover is painted or cut again while it stays on screen. The ones a
-- screen opens with are kept on disk too (gfx/picstore.lua).

local Alpha = require("solarui/gfx/alpha")
local Art = require("solarui/gfx/art")
local Blitbuffer = require("ffi/blitbuffer")
local PicStore = require("solarui/gfx/picstore")
local Screen = require("device").screen
local Theme = require("solarui/theme")

local Cutout = {}

local SCREENS = 2   -- the pictures kept cover this many screens at most

local store = PicStore.new("solarui-covers", 80)
local kept = {}     -- key -> { bb, used, group, bytes }
local bytes = 0     -- what they take
local tick = 0
local version       -- the theme version the kept pictures were made for

-- Let go of one kept picture.
local function drop(key)
    local e = kept[key]
    store:drop(key)
    e.bb:free()
    bytes = bytes - e.bytes
    kept[key] = nil
end

-- Let go of every kept picture, or of those of one group (a book's path).
function Cutout.free(group)
    for key, e in pairs(kept) do
        if not group or e.group == group then drop(key) end
    end
end

-- The same, and what is on disk of them.
function Cutout.forget(group)
    Cutout.free(group)
    store:forget(group)
end

-- Let go of the pictures used longest ago until the rest take `most` bytes.
local function trim(most)
    while bytes > most do
        local oldest, oldest_key
        for key, e in pairs(kept) do
            if not oldest or e.used < oldest then oldest, oldest_key = e.used, key end
        end
        if not oldest_key or oldest == tick then return end
        drop(oldest_key)
    end
end

-- Let go of most of them: the few used last stay (home's, for coming back to it).
function Cutout.rest()
    trim(Screen:getWidth() * Screen:getHeight())
end

-- Pixels per unit of a drawing's canvas outside a scene.
function Cutout.unit()
    return Theme.px(100) / 178
end

-- A new w x h picture: `paint(buf)` paints it and returns the boxes
-- { { x, y, w, h }, ... } where drawing `shape` lets it show. The caller frees it.
function Cutout.make(w, h, shape, paint)
    if jit then jit.on() end   -- (paused during a start, see main.lua)
    local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
    local boxes = paint(bb)
    Alpha.clear(bb)
    local k = Cutout.unit()
    for _i, b in ipairs(boxes) do
        local s, dx, dy = Art.sprite(shape, b[3], b[4], b[3] / k, b[4] / k)
        if s then Alpha.show(bb, s, b[1] + dx, b[2] + dy) end
    end
    return bb
end

-- The kept w x h picture named `key`, made on first use (see
-- Cutout.make for `shape` and `paint`). `group` is whose it is (a book's
-- path); with `tag` (what it is made from, as it is now) it is kept on disk
-- too, unless `paint` gives true as a second value (it is only for now).
function Cutout.get(key, w, h, shape, paint, group, tag)
    local v = Theme.get().version
    if v ~= version then
        Cutout.free()
        version = v
    end
    tick = tick + 1
    local e = kept[key]
    if e then
        e.used = tick
        return e.bb
    end
    local look = tag and table.concat({ tag, Theme.signature(), Art.codeStamp() }, "|")
    local bb = tag and store:load(group, key, look)
    if not bb then
        local passing
        bb = Cutout.make(w, h, shape, function(buf)
            local boxes, no = paint(buf)
            passing = no
            return boxes
        end)
        if tag and not passing then store:keep(group, key, look, bb) end
    end
    kept[key] = { bb = bb, used = tick, group = group or "", bytes = w * h * 4 }
    bytes = bytes + w * h * 4
    trim(SCREENS * Screen:getWidth() * Screen:getHeight() * 4)
    return bb
end

return Cutout
