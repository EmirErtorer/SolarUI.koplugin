-- Which books hold highlights short enough to be shown as a passage, and how
-- many each has. Finding out means reading a book's reading data, slow on an
-- e-reader, so the numbers are kept between starts and a book is only looked
-- at again after it was opened. The passages themselves are read from the book
-- when one is shown.

local Annotations = require("solarui/data/annotations")
local DataStorage = require("datastorage")
local History = require("solarui/data/history")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")

local Passages = {}

Passages.file = nil     -- where the numbers are kept; a test sets another file before first use
Passages.WAIT_S = 4     -- seconds after a look that they are written

local MIN, MAX = 30, 220   -- letters a passage may have to fit a page of the book

local store              -- the file, opened on first use
local changed = false    -- is there anything to write?

-- The numbers: path -> { time it was last opened, passages }.
local function notes()
    if not store then store = LuaSettings:open(Passages.file or (DataStorage:getDataDir() .. "/cache/solarui-passages.lua")) end
    return store:readSetting("books", {})
end

-- Write what was noted since the last time.
function Passages.flush()
    if not changed then return end
    changed = false
    store:flush()
end

-- Is this a passage rather than a heading? It has lower-case letters, and
-- they are most of its letters.
function Passages.readable(text)
    local lower = select(2, text:gsub("%l", ""))
    local upper = select(2, text:gsub("%u", ""))
    return lower >= 15 and lower > upper * 2
end

-- The passages of one book, as Annotations gives them.
local function of(path)
    local out = {}
    for _i, a in ipairs(Annotations.kinds(path).highlights) do
        local n = select(2, a.text:gsub("[^\128-\191]", ""))   -- letters, not bytes
        if n >= MIN and n <= MAX and Passages.readable(a.text) then out[#out + 1] = a end
    end
    return out
end

-- Look at a book and note how many passages it has.
local function look(item)
    local n = #of(item.path)
    notes()[item.path] = { item.time, n }
    if not changed then
        changed = true
        require("ui/uimanager"):scheduleIn(Passages.WAIT_S, Passages.flush)
    end
    return n
end

-- Is the book as it was when it was last looked at?
local function known(item)
    local note = notes()[item.path]
    return note and note[1] == item.time and note[2] or nil
end

-- Every passage of the reading history, as { path, i } (the book and which of
-- its passages; see `read`). Books not looked at yet are looked at for up to
-- `budget_ms`, the latest first; the rest wait for `scan`.
function Passages.all(budget_ms)
    local time = require("ui/time")
    local t0, out = time.now(), {}
    for _i, item in ipairs(History.all()) do
        local n = known(item)
        if not n and time.to_ms(time.since(t0)) < budget_ms then n = look(item) end
        for i = 1, n or 0 do out[#out + 1] = { path = item.path, i = i } end
    end
    return out
end

-- The passage `at` ({ path, i }) in full: the highlight with the book's `path`,
-- or nil when the book or the highlight is gone.
function Passages.read(at)
    if lfs.attributes(at.path, "mode") ~= "file" then return nil end
    local a = of(at.path)[at.i]
    if a then a.path = at.path end
    return a
end

-- Look at the books not looked at yet: a function that takes the next one each
-- time it is called and gives true at the end.
function Passages.scan()
    local list, i = History.all(), 0
    return function()
        i = i + 1
        while list[i] and known(list[i]) do i = i + 1 end
        if list[i] then look(list[i]); return false end
        -- books no longer in the history are forgotten
        local all, here = notes(), {}
        for _i, item in ipairs(list) do here[item.path] = true end
        for path in pairs(all) do
            if not here[path] then all[path], changed = nil, true end
        end
        Passages.flush()
        return true
    end
end

-- Forget what was read from the file (tests).
function Passages.reset()
    store, changed = nil, false
end

return Passages
