-- Looks through the library while the screen is idle: first the index of every
-- book, then the record of finished ones and the books with passages. Reading a big library takes an
-- e-reader many seconds, so it is done in short slices with time for touches
-- between them, never before a screen is painted.

local Finished = require("solarui/data/finished")
local Library = require("solarui/data/library")
local Passages = require("solarui/data/passages")
local UIManager = require("ui/uimanager")

local Indexer = {}

Indexer.SLICE_MS = 40    -- the longest a slice works (one folder or book more at most)
Indexer.PAUSE = .06      -- seconds between slices
Indexer.WAIT = 3         -- seconds before looking again while a window is over home

local waiting = false   -- is a slice waiting to run?
local work              -- what is left to do, kept when the reader leaves half way

-- The whole job as a function that does a little each call and gives true at the end.
local function job(on_indexed, on_done)
    local walk, scan, passages
    local before = Finished.revision
    return function()
        if not scan then
            if not walk and Library.stale() then walk = Library.walk() end
            if walk then
                if walk() then walk = nil; on_indexed() end
                return false
            end
            scan = Finished.scan(Library.all())
        end
        if not passages then
            if scan() then passages = Passages.scan() end
            return false
        end
        if not passages() then return false end
        on_done(Finished.revision ~= before)
        return true
    end
end

-- Is there something left to do?
function Indexer.pending()
    return work ~= nil
end

-- Work for one slice. True when everything is done (or it failed, which is logged).
local function slice()
    local time = require("ui/time")
    local t0 = time.now()
    repeat
        local ok, done = pcall(work)
        if not ok then require("logger").warn("SolarUI library:", done) end
        if not ok or done then return true end
    until time.to_ms(time.since(t0)) >= Indexer.SLICE_MS
    return false
end

-- Start, or go on with what was left. o: { state() -> "idle", "busy" (a window
-- is over home) or nil (home is not showing), on_indexed(), on_done(changed) }.
function Indexer.start(o)
    work = work or job(o.on_indexed, o.on_done)
    if waiting then return end
    waiting = true
    local function step()
        local state = o.state()
        -- (not showing: the next time home is up it goes on from here)
        if not state then waiting = false; return end
        if state == "idle" and slice() then work, waiting = nil, false; return end
        UIManager:scheduleIn(state == "idle" and Indexer.PAUSE or Indexer.WAIT, step)
    end
    UIManager:nextTick(step)
end

return Indexer
