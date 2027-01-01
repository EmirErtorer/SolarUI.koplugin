-- Reading details and covers out of books CoverBrowser does not know yet. Its
-- background process does the reading, a few books at a time with the ones
-- asked for last first (the page being looked at), and what it finds is
-- reported while it goes on: KOReader itself notices only every ten seconds
-- or so that the process has ended.

local UIManager = require("ui/uimanager")

local Extraction = {}

Extraction.BATCH = 4       -- books read in one go
Extraction.EVERY_S = 1     -- seconds between two looks at what was read
Extraction.GATHER = 2      -- looks for which finished books are gathered before they are reported

-- A book that never gets read (no memory for the background process, a damaged
-- cache) is asked for this often a session: each time redraws the screen.
local MAX_TRIES = 3

-- Given by data/books.lua (see Extraction.setup).
local manager, cached, forget

local tries = {}       -- path -> times it was queued and still came back unread
local wanted = {}      -- groups of paths not handed over yet, each asked for in one go
local reading = {}     -- path -> true while the background process has it
local known = {}       -- path -> true while it is in one of the two above
local gathering        -- the group books are added to until the next tick
local running = false  -- is a look scheduled?
local looks = 0        -- since the last report
local found = {}       -- read, and not reported yet
local when_done = {}   -- callbacks for when everything has been read
local listeners = {}   -- callbacks for every report

-- Where books are read: manager() gives CoverBrowser's own (or nil), cached(path)
-- what its cache holds of a book, and forget(paths) drops what was known of
-- books that were read, before anyone hears of them.
function Extraction.setup(o)
    manager, cached, forget = o.manager, o.cached, o.forget
end

-- Hand the next books over to the background process.
local function send()
    local m = manager()
    local files = {}
    while m and #wanted > 0 and #files < Extraction.BATCH do
        local group = wanted[#wanted]
        local path = table.remove(group, 1)
        if #group == 0 then table.remove(wanted) end
        if path then
            reading[path] = true
            files[#files + 1] = { filepath = path, cover_specs = { max_cover_w = 600, max_cover_h = 900 } }
        end
    end
    if #files == 0 then return end
    local ok, err = pcall(m.extractInBackground, m, files)
    if not ok then require("logger").warn("SolarUI: reading books in the background:", err) end
end

-- Report the books found since the last time.
local function report()
    looks = 0
    if #found == 0 then return end
    local paths = found
    found = {}
    forget(paths)
    for _i, fn in ipairs(listeners) do fn(paths) end
end

-- Look at what was read, report it, and go on with the next books.
local function look()
    local m = manager()
    local ended = not (m and m:isExtractingInBackground())
    for path in pairs(reading) do
        local bi = not ended and cached(path)
        if ended or (bi and tonumber(bi.in_progress) == 0) then
            reading[path], known[path] = nil, nil
            found[#found + 1] = path
        end
    end
    looks = looks + 1
    local idle = next(reading) == nil
    if idle or looks >= Extraction.GATHER then report() end
    if idle then
        gathering = nil
        send()
    end
    if next(reading) then
        UIManager:scheduleIn(Extraction.EVERY_S, look)
        return
    end
    running, wanted, known = false, {}, {}
    local callbacks = when_done
    when_done = {}
    for _i, fn in ipairs(callbacks) do fn() end
end

-- Ask for a book to be read in the background.
function Extraction.queue(path)
    if known[path] or (tries[path] or 0) >= MAX_TRIES then return end
    tries[path] = (tries[path] or 0) + 1
    known[path] = true
    if not gathering then
        gathering = {}
        wanted[#wanted + 1] = gathering
        local group = gathering
        UIManager:nextTick(function() if gathering == group then gathering = nil end end)
    end
    gathering[#gathering + 1] = path
    if running then return end
    running = true
    UIManager:nextTick(function()
        send()
        UIManager:scheduleIn(Extraction.EVERY_S, look)
    end)
end

-- A book changed: it may be asked for anew.
function Extraction.retry(path)
    tries[path] = nil
end

-- Are books being read, or waiting for it?
function Extraction.busy()
    return running
end

-- Call fn(paths) every time books were read, whoever asked for them (covers
-- that appear later must show up too).
function Extraction.listen(fn)
    listeners[#listeners + 1] = fn
end

-- Call fn() once the books asked for now have been read.
function Extraction.whenDone(fn)
    if running then when_done[#when_done + 1] = fn end
end

return Extraction
