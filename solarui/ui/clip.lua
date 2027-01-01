-- Painting only a part of a window again. The part is painted through a view
-- of the screen that ends at its edges, so what comes out is exactly what
-- painting the whole window would have put there; elements that lie outside
-- are passed over. A button's flash, a notice, a dialog, a slider or the clock
-- then costs its own box and not the whole screen.

local Paint = require("solarui/gfx/paint")
local Screen = require("device").screen
local Theme = require("solarui/theme")
local UIManager = require("ui/uimanager")

local Clip = {}

local LEAN = 40          -- how far drawings reach out of their element's box (at 160 dpi)
local w, h, lean         -- the size of the part being painted, nil while a whole window is
local ox, oy = 0, 0      -- where the part is on the screen

-- Where an element painted at (x, y) of the current target is on the screen.
function Clip.place(x, y)
    return x + ox, y + oy
end

-- Paint child `c` at (x, y), unless a part is being painted and it lies outside.
-- (One never painted before is painted all the same: it learns its place.)
function Clip.paint(c, bb, x, y)
    if w and c.x and (x - lean >= w or y - lean >= h or x + c.w + lean <= 0 or y + c.h + lean <= 0) then return end
    c:paint(bb, x, y)
end

-- Paint the `region` (a Geom) of the screen with paint(bb, x, y), x and y being
-- where the screen's own corner falls in bb.
function Clip.part(region, paint)
    local view = Screen.bb:viewport(region.x, region.y, region.w, region.h)
    w, h, lean, ox, oy = region.w, region.h, Theme.px(LEAN), region.x, region.y
    Paint.view(w, h)
    local ok, err = pcall(paint, view, -region.x, -region.y)
    w, h, ox, oy = nil, nil, 0, 0
    Paint.view()
    if not ok then error(err, 0) end
end

-- Show that `region` of `window` changed: it is painted right now when nothing
-- lies over the window and the whole of it is not about to be painted anyway,
-- and only that region of the panel is refreshed. With `over` something was
-- added on top of what the screen shows there, which needs no painting itself.
function Clip.refresh(window, mode, region, over)
    if region.x < 0 or region.y < 0 or region.x + region.w > Screen:getWidth() or region.y + region.h > Screen:getHeight() then
        region = region:intersect(require("ui/geometry"):new({ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }))
    end
    if region.w <= 1 or region.h <= 1 then return UIManager:setDirty(window, mode, region) end
    if UIManager:getTopmostVisibleWidget() == window and not (UIManager._dirty and UIManager._dirty[window]) and window:canPaintPart() then
        window.only_floating = over
        local ok, err = pcall(Clip.part, region, function(bb, x, y) window:paintTo(bb, x, y) end)
        window.only_floating = nil
        if not ok then error(err, 0) end
        return UIManager:setDirty(nil, mode, region)
    end
    UIManager:setDirty(window, mode, region)
end

return Clip
