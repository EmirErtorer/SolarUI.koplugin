-- The reading goal: books finished in a year against a target the reader
-- sets, and the list of what was finished (with the date KOReader saved when
-- a book was marked done). It is read from the record of finished books
-- (finished.lua), so a deleted book still counts and no screen waits for the
-- library to be searched. Respects the statistics scope.

local Finished = require("solarui/data/finished")
local Scope = require("solarui/data/statsscope")
local Settings = require("solarui/settings")
local Statsdb = require("solarui/data/statsdb")

local Goal = {}

-- Books to finish in a year.
function Goal.target()
    return Settings.get("year_goal", 12)
end

-- Set the yearly target.
function Goal.setTarget(n)
    Settings.save("year_goal", math.max(1, math.min(n, 999)))
end

-- Every finished book in the scope: { path, date (may be nil), title, author,
-- gone (its file was deleted) }, the most recently finished first.
function Goal.finished()
    return Statsdb.cached("finished" .. Finished.revision, function()
        local out = {}
        for _i, b in ipairs(Finished.list()) do
            if Scope.contains(b.path) then out[#out + 1] = b end
        end
        table.sort(out, function(a, b)
            if (a.date or "") ~= (b.date or "") then return (a.date or "") > (b.date or "") end
            return a.path < b.path
        end)
        return out
    end) or {}
end

-- The books finished in `year`, the earliest first.
function Goal.finishedIn(year)
    local out = {}
    local prefix = tostring(year) .. "-"
    for _i, b in ipairs(Goal.finished()) do
        if b.date and b.date:sub(1, #prefix) == prefix then table.insert(out, 1, b) end
    end
    return out
end

return Goal
