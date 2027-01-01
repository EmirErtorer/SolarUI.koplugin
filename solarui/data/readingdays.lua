-- Reading per day and per hour of the week, from KOReader's statistics. Years
-- of reading are hundreds of thousands of rows, which an e-reader needs
-- seconds to add up, so the days that are over are remembered between starts
-- and only what was read since is asked for. Nothing is asked while the
-- database has not changed, and everything is added up again when rows of the
-- remembered days changed (a sync from another device, a reset).

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local Statsdb = require("solarui/data/statsdb")
local lfs = require("libs/libkoreader-lfs")

local Days = {}

Days.file = nil     -- where they are kept; a test sets another file before first use
Days.WAIT_S = 3     -- seconds after adding up that the result is written

local VERSION = 1

local store              -- the file, opened on first use
local changed = false    -- is there anything to write?

-- The open file.
local function open()
    if not store then
        store = LuaSettings:open(Days.file or (DataStorage:getDataDir() .. "/cache/solarui-reading.lua"))
    end
    return store
end

-- Write what was added up since the last time.
function Days.flush()
    if not changed then return end
    changed = false
    store:flush()
end

-- Noon of a "YYYY-MM-DD" date, as a time.
local function noon(date)
    local y, m, d = date:match("^(%d+)-(%d+)-(%d+)$")
    return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
end

-- A sum with nothing in it: the days as a list of { date, time = noon,
-- seconds, pages }, and the week's hours as two lists of 168 (Monday's first
-- hour first).
local function empty()
    local sum = { days = {}, seconds = {}, pages = {} }
    for i = 1, 168 do sum.seconds[i], sum.pages[i] = 0, 0 end
    return sum
end

-- Add the rows from `from` up to `to` (times, `to` may be nil) to `sum`. A page
-- seen twice in a day, or in an hour for the week's hours, counts once.
local function add(conn, sum, from, to, scope)
    local where = string.format("WHERE start_time >= %d%s%s", from, to and string.format(" AND start_time < %d", to) or "", scope)
    local pages_of = {}
    for _i, r in ipairs(Statsdb.rows(conn, "SELECT date(start_time,'unixepoch','localtime'), count(DISTINCT id_book * 1000000 + page) "
            .. "FROM page_stat_data " .. where .. " GROUP BY 1")) do
        pages_of[r[1]] = tonumber(r[2]) or 0
    end
    local day, weekday
    for _i, r in ipairs(Statsdb.rows(conn, "SELECT strftime('%Y-%m-%d %H', start_time,'unixepoch','localtime'), sum(duration), "
            .. "count(DISTINCT id_book * 1000000 + page) FROM page_stat_data " .. where .. " GROUP BY 1 ORDER BY 1")) do
        local date, hour = r[1]:sub(1, 10), tonumber(r[1]:sub(12, 13))
        if not day or day.date ~= date then
            day = { date = date, time = noon(date), seconds = 0, pages = pages_of[date] or 0 }
            weekday = (tonumber(os.date("%w", day.time)) + 6) % 7   -- (sunday becomes the last)
            sum.days[#sum.days + 1] = day
        end
        local seconds = tonumber(r[2]) or 0
        day.seconds = day.seconds + seconds
        local i = weekday * 24 + hour + 1
        sum.seconds[i] = sum.seconds[i] + seconds
        sum.pages[i] = sum.pages[i] + (tonumber(r[3]) or 0)
    end
end

-- A sum as it is kept in the file, and back. The days are one text, a line a day.
local function pack(sum)
    local lines = {}
    for i, d in ipairs(sum.days) do lines[i] = string.format("%s %d %d %d", d.date, d.time, d.seconds, d.pages) end
    return { days = table.concat(lines, "\n"), seconds = table.concat(sum.seconds, " "), pages = table.concat(sum.pages, " ") }
end
local function unpacked(kept)
    local sum = { days = {}, seconds = {}, pages = {} }
    for date, time, seconds, pages in kept.days:gmatch("(%S+) (%d+) (%d+) (%d+)") do
        sum.days[#sum.days + 1] = { date = date, time = tonumber(time), seconds = tonumber(seconds), pages = tonumber(pages) }
    end
    for _i, list in ipairs({ "seconds", "pages" }) do
        for n in kept[list]:gmatch("%S+") do sum[list][#sum[list] + 1] = tonumber(n) end
    end
    return sum
end

-- How many rows lie before `cut`, and the last one's number: when they are as
-- remembered, so are the days.
local function marks(conn, cut)
    local r = Statsdb.rows(conn, string.format("SELECT count(*), max(rowid) FROM page_stat_data WHERE start_time < %d", cut))[1]
    return string.format("%d:%d", tonumber(r and r[1]) or 0, tonumber(r and r[2]) or 0)
end

-- What the database file looks like from outside (its write-ahead log too), or nil without one.
-- The second value tells whether another change would show in it: not while it was changed just
-- now, as files only keep whole seconds.
local function stamp()
    local out, settled = {}, true
    for _i, suffix in ipairs({ "", "-wal" }) do
        local a = lfs.attributes(Statsdb.path() .. suffix)
        if not a and suffix == "" then return nil end
        if a and a.modification >= os.time() - 1 then settled = false end
        out[#out + 1] = a and (a.modification .. ":" .. a.size) or "-"
    end
    return table.concat(out, " "), settled
end

-- Everything read in the statistics scope: { days, seconds, pages } (see
-- `empty`), or nil without a database.
function Days.get()
    local now, settled = stamp()
    if not now then return nil end
    return Statsdb.query(function(conn)
        local s = open()
        local kept = s:readSetting("reading")
        local scope = Statsdb.scoped(conn)
        local cut = Statsdb.midnight(0)
        if type(kept) ~= "table" or kept.version ~= VERSION or kept.scope ~= scope then kept = nil end
        -- (the remembered days end at the start of a day gone by; the clock may have been set back)
        if kept and kept.cut > cut then kept = nil end
        if kept and kept.stamp == now and kept.cut == cut then
            return unpacked(kept.all)
        end
        local past
        if kept and marks(conn, kept.cut) == kept.marks then
            past = unpacked(kept.past)
            add(conn, past, kept.cut, cut, scope)
        else
            past = empty()
            add(conn, past, 0, cut, scope)
        end
        local packed = pack(past)
        add(conn, past, cut, nil, scope)
        s:saveSetting("reading", { version = VERSION, scope = scope, cut = cut, marks = marks(conn, cut), stamp = settled and now or nil, past = packed, all = pack(past) })
        if not changed then
            changed = true
            require("ui/uimanager"):scheduleIn(Days.WAIT_S, Days.flush)
        end
        return past
    end)
end

-- Forget what was read from the file (tests).
function Days.reset()
    store, changed = nil, false
end

return Days
