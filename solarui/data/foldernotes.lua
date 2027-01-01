-- What a folder's tile shows of it, kept between starts: how many books are
-- inside and which comes first. Reading that means asking about every file in
-- every folder on the page, so the answer is remembered until the folder
-- changes on disk. Written while nothing is going on, or when KOReader closes.

local KeptFile = require("solarui/data/keptfile")
local lfs = require("libs/libkoreader-lfs")

local FolderNotes = {}

FolderNotes.file = nil   -- where they are kept; a test sets another file before first use
FolderNotes.MAX = 400    -- folders remembered

local kept = KeptFile:new("solarui-folders.lua", 2)

-- The notes: dir -> { mtime, count, first }.
local function notes()
    return kept:read("folders", FolderNotes.file)
end

-- Write what was noted since the last time.
function FolderNotes.flush()
    kept:flush()
end

-- What is known of `dir` as it is now: { count, first }. When it changed, or
-- was never read, `read(dir)` is asked for the list of books in it.
function FolderNotes.get(dir, read)
    local all = notes()
    local mtime = lfs.attributes(dir, "modification")
    local note = all[dir]
    if note and note.mtime == mtime then return note end
    local books = read(dir)
    note = { mtime = mtime, count = #books, first = books[1] }
    local n = 0
    for _dir in pairs(all) do n = n + 1 end
    if n >= FolderNotes.MAX then
        all = {}   -- (folders gone for long stay in it: now and then it starts over)
        kept.store:saveSetting("folders", all)
    end
    all[dir] = note
    kept:touch()
    return note
end

-- Forget what was read from the file (tests).
function FolderNotes.reset()
    kept:reset()
end

return FolderNotes
