-- Screens got ready while home sits idle, so the first time one is opened is
-- like every other time: its modules are loaded and its covers, drawings and
-- texts made and kept. The screen is built for nobody and painted into a
-- buffer of one pixel, an element at a time with room for a touch in between.

local Blitbuffer = require("ffi/blitbuffer")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")

local Warm = {}

local SLICE_MS = 60    -- as many jobs as fit in this, then back to the touch screen
local PAUSE_S = 0.1    -- between two slices

local speck            -- the one pixel painted on
local coming = {}      -- path -> true: the books on the screen got ready

-- Run `jobs` (functions) in short slices while still() says so, then done().
-- When it does not any more the rest is left, and left() is called.
function Warm.run(jobs, still, done, left)
    local at = 1
    local function step()
        if not still() then return left and left() end
        local t0 = time.now()
        while at <= #jobs and time.to_ms(time.since(t0)) < SLICE_MS do
            local ok, err = pcall(jobs[at])
            -- (what fails here is tried again when the screen is opened)
            if not ok then logger.warn("SolarUI getting a screen ready:", err) end
            at = at + 1
        end
        if at <= #jobs then return UIManager:scheduleIn(PAUSE_S, step) end
        if done then done() end
    end
    UIManager:scheduleIn(PAUSE_S, step)
end

-- Add a job to `jobs` for every element under `el` that holds no others.
local function paintJobs(el, jobs)
    if el.path then coming[el.path] = true end
    local kids = el.children or (el.child and { el.child })
    if kids then
        for _i, kid in ipairs(kids) do paintJobs(kid, jobs) end
    else
        jobs[#jobs + 1] = function() el:paint(speck, 0, 0) end
    end
end

-- The jobs that get a screen ready: `modules` loaded one at a time, then
-- build() (giving the screen's laid out elements) and what it shows.
function Warm.screen(modules, build)
    local jobs = {}
    for _i, name in ipairs(modules) do jobs[#jobs + 1] = function() require(name) end end
    jobs[#jobs + 1] = function()
        speck = speck or Blitbuffer.new(1, 1, Blitbuffer.TYPE_BBRGB32)
        coming = {}
        local root = build()
        paintJobs(root, jobs)
        jobs[#jobs + 1] = function() root:paint(speck, 0, 0) end   -- (what the elements holding others draw)
    end
    return jobs
end

-- Are all these books ones of the screen got ready?
function Warm.only(paths)
    for _i, p in ipairs(paths) do
        if not coming[p] then return false end
    end
    return true
end

return Warm
