-- The next page of a grid of covers, got ready while the reader looks at this
-- one: its cells are built and painted into a buffer of one pixel, one at a
-- time with room for a touch in between, so their covers are read, scaled and
-- kept (gfx/cutout.lua) and turning the page only copies them.

local Blitbuffer = require("ffi/blitbuffer")
local UIManager = require("ui/uimanager")

local Ahead = {}

local WAIT_S = 0.4     -- seconds after a screen came up that it starts
local PAUSE_S = 0.03   -- between two cells

local task   -- the step scheduled next
local speck  -- the one pixel painted on

-- Find the grid on the screen that wants its next page made ready.
local function gridIn(el)
    if type(el) ~= "table" then return nil end
    if el.ahead and el.cell_w then return el end
    for _i, c in ipairs(el.children or {}) do
        local g = gridIn(c)
        if g then return g end
    end
    return nil
end

-- Leave it (the screen is about to change).
function Ahead.stop()
    if task then UIManager:unschedule(task); task = nil end
end

-- Get the page after the one shown in `root` ready in a moment, as long as
-- still() says the screen is just being looked at.
function Ahead.start(root, still)
    Ahead.stop()
    local grid = gridIn(root)
    if not grid then return end
    local capacity = grid.capacity
    local at, last = grid.page * capacity + 1, math.min(#grid.items, (grid.page + 1) * capacity)
    if at > last then return end
    task = function()
        task = nil
        if not still() then return end
        speck = speck or Blitbuffer.new(1, 1, Blitbuffer.TYPE_BBRGB32)
        local ok, err = pcall(function()
            local el = grid.make(grid.items[at], grid.cell_w, grid.cell_h)
            el:layout(grid.cell_w, grid.cell_h)
            el:paint(speck, 0, 0)
        end)
        if not ok then return require("logger").warn("SolarUI next page:", err) end
        at = at + 1
        if at <= last then
            task = Ahead.step
            UIManager:scheduleIn(PAUSE_S, task)
        end
    end
    Ahead.step = task
    UIManager:scheduleIn(WAIT_S, task)
end

return Ahead
