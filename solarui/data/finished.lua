-- The record of finished books, kept in settings/solarui_finished.lua. A book
-- goes on it when it is marked done and stays there after its file is deleted,
-- so the reading goal does not go down when books are cleared off the device.
-- Home reads the record alone; it is brought up to date from the library a few
-- books at a time while the screen is idle (see indexer.lua).

local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")

local Finished = {}

-- Goes up with every change to the record, for whoever keeps results made from it.
Finished.revision = 0

-- Where the record is kept (tests put it elsewhere).
Finished.file = DataStorage:getSettingsDir() .. "/solarui_finished.lua"

local store     -- the open file
local books     -- path -> { date, title, author, md5, gone }
local seen      -- path -> the stamp of the sidecar as last read, so an unchanged one is not read again
local changed = false   -- does the record hold something the file does not?

-- Open the record on first use.
local function open()
    if store then return end
    store = LuaSettings:open(Finished.file)
    books = store:readSetting("books") or {}
    seen = store:readSetting("seen") or {}
end

-- Has the whole library been looked through at least once?
function Finished.ready()
    open()
    return store:readSetting("ready") == true
end

-- Write the record when it has changed.
function Finished.save()
    if not (store and changed) then return end
    changed = false
    store:saveSetting("books", books)
    store:saveSetting("seen", seen)
    store:flush()
end

-- Forget what is loaded (the next look reads the file again).
function Finished.unload()
    store, books, seen, changed = nil, nil, nil, false
    Finished.revision = Finished.revision + 1
end

-- Something a reader can see has changed.
local function touch()
    changed = true
    Finished.revision = Finished.revision + 1
end

-- Every book on the record: a list of { path, date, title, author, gone }, in no order.
function Finished.list()
    open()
    local out = {}
    for path, b in pairs(books) do
        out[#out + 1] = { path = path, date = b.date, title = b.title, author = b.author, gone = b.gone }
    end
    return out
end

-- Take a book off the record.
function Finished.remove(path)
    open()
    if not books[path] then return end
    books[path] = nil
    touch()
end

-- Is `path` in SolarUI's trash?
local function inTrash(path)
    return path:find("/solarui-trash/", 1, true) ~= nil
end

-- The stamp of a book's sidecar (its time and size), or nil when it has none.
local function stamp(path)
    local file = DocSettings:findSidecarFile(path)
    if not file then return nil end
    local a = lfs.attributes(file)
    return a and (a.modification .. ":" .. a.size) or "?"
end

-- The finished date and the names of a book from its reading data `ds` (and what the reader
-- changed in them, `custom`), or nil when it is not marked done. `file` holds the data: its
-- time is the date of a book that was marked done without one.
local function describe(path, ds, custom, file)
    local summary = ds:readSetting("summary")
    if type(summary) ~= "table" or summary.status ~= "complete" then return nil end
    local props = ds:readSetting("doc_props") or {}
    local function pick(key)
        local v = custom[key] or props[key]
        return type(v) == "string" and v ~= "" and v or nil
    end
    local authors = pick("authors")
    local written = not summary.modified and file and lfs.attributes(file, "modification")
    return {
        date = summary.modified or (written and os.date("%Y-%m-%d", written)) or nil,
        title = pick("title") or (path:match("([^/]+)$"):gsub("%.[^.]+$", ""):gsub("_+", " ")),
        author = authors and authors:match("^[^\n]+") or nil,
        md5 = ds:readSetting("partial_md5_checksum"),
    }
end

-- The same for the book at `path`, from its sidecar.
local function read(path)
    local ok, ds = pcall(DocSettings.open, DocSettings, path)
    if not (ok and ds) then return nil end
    local okc, custom = pcall(function() return require("solarui/data/customprops").read(path) end)
    return describe(path, ds, okc and custom or {}, DocSettings:findSidecarFile(path))
end

-- The same book under another path whose file is no longer there (it was moved
-- outside SolarUI, or deleted and copied back) leaves the record, so it counts once.
local function dropTwins(path, b)
    for p, o in pairs(books) do
        if p ~= path then
            local same
            if b.md5 and o.md5 then same = b.md5 == o.md5
            else same = b.title == o.title and b.date == o.date end
            if same and lfs.attributes(p, "mode") ~= "file" then books[p] = nil end
        end
    end
end

-- Put `b` on the record for `path`.
local function put(path, b)
    local o = books[path]
    if o and o.date == b.date and o.title == b.title and o.author == b.author and o.md5 == b.md5 and o.gone == b.gone then return end
    if not o then dropTwins(path, b) end
    books[path] = b
    touch()
end

-- Look at one book now: on the record when it is marked done, off it when the
-- reader has changed that. A finished book that was deleted stays on it even
-- when a new copy is there and not finished yet.
function Finished.note(path)
    open()
    if inTrash(path) then return end
    local mark = stamp(path)
    local b = mark and read(path)
    if b then put(path, b)
    elseif books[path] and not books[path].gone then Finished.remove(path) end
    if seen[path] ~= mark then seen[path], changed = mark, true end
end

-- The same, but a sidecar that has not changed since the last look is not read.
local function check(path)
    local mark = stamp(path)
    if mark and mark == seen[path] and not (books[path] and books[path].gone) then return end
    if not mark and not seen[path] and not books[path] then return end
    Finished.note(path)
end

-- The file at `path` is being deleted: what its sidecar says is kept.
function Finished.deleted(path)
    open()
    if inTrash(path) then return end
    if stamp(path) then Finished.note(path) end
    if books[path] and not books[path].gone then
        books[path].gone = true
        touch()
    end
    if seen[path] then seen[path], changed = nil, true end
end

-- A book went from one path to another.
function Finished.moved(from, to)
    open()
    if inTrash(to) then return end
    if books[from] and not books[from].gone then
        books[to], books[from] = books[from], nil
        touch()
    end
    if seen[from] then seen[from], changed = nil, true end
    Finished.note(to)
end

-- A folder went from one path to another, with the books in it.
function Finished.movedFolder(from, to)
    open()
    local trashed = inTrash(to)
    local list = {}
    for p, b in pairs(books) do
        if p:sub(1, #from + 1) == from .. "/" and not b.gone then list[#list + 1] = p end
    end
    for _i, p in ipairs(list) do
        if trashed then books[p].gone = true
        else books[to .. p:sub(#from + 1)], books[p] = books[p], nil end
    end
    if #list > 0 then touch() end
    Finished.save()
end

-- The files of KOReader's own archive of deleted books' reading data (it keeps one when the
-- reader asks for it in its settings; before KOReader 2026.07 there is none).
local function archive()
    local out = {}
    local dir = G_reader_settings:readSetting("document_metadata_arc_folder")
    if type(dir) ~= "string" or lfs.attributes(dir, "mode") ~= "directory" then return out end
    for name in lfs.dir(dir) do
        if name:match("%.lua$") then out[#out + 1] = dir .. "/" .. name end
    end
    return out
end

-- A finished book deleted before there was a record, from its file in the archive. Each
-- file is read once, so one the reader took off the count stays off.
local function unearth(file)
    local a = lfs.attributes(file)
    local mark = a and (a.modification .. ":" .. a.size)
    if not mark or seen[file] == mark then return end
    seen[file], changed = mark, true
    local ok, ds = pcall(DocSettings.openSettingsFile, file)
    local path = ok and ds and ds:readSetting("doc_path")
    if type(path) ~= "string" or inTrash(path) or books[path] or lfs.attributes(path, "mode") == "file" then return end
    local b = describe(path, ds, (ds:readSetting("metadata_arc") or {}).custom_props or {}, file)
    if not b then return end
    for _p, o in pairs(books) do
        if b.md5 and o.md5 == b.md5 then return end   -- (here under another name)
    end
    b.gone = true
    put(path, b)
end

-- Bring the record up to date with the library's `paths`: returns a function
-- that looks at the next book each time it is called and gives true at the end.
function Finished.scan(paths)
    open()
    local i, present, rest, old = 0, {}, nil, nil
    return function()
        i = i + 1
        if not rest then
            local p = paths[i]
            if p then
                present[p] = true
                check(p)
                return false
            end
            -- then the books on the record that are not in the library: deleted, or kept elsewhere
            rest, i = {}, 0
            for path in pairs(books) do
                if not present[path] then rest[#rest + 1] = path end
            end
            old = archive()
            return false
        end
        local p = rest[i]
        if not p and old[i - #rest] then
            present[old[i - #rest]] = true
            unearth(old[i - #rest])
            return false
        end
        if p then
            local b = books[p]
            if b and lfs.attributes(p, "mode") == "file" then check(p)
            elseif b and not b.gone then b.gone = true; touch() end
            return false
        end
        for path in pairs(seen) do
            if not present[path] and not books[path] then seen[path], changed = nil, true end
        end
        if not store:readSetting("ready") then
            store:saveSetting("ready", true)
            touch()
        end
        Finished.save()
        return true
    end
end

-- Hear of every book KOReader or SolarUI deletes, moves or marks done: a delete
-- or a move tells the book's sidecar, while what it says can still be read. Done once.
function Finished.install()
    if DocSettings._solarui_finished or type(DocSettings.updateLocation) ~= "function" then return end
    DocSettings._solarui_finished = true
    local orig = DocSettings.updateLocation
    local function safely(fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then ok, err = pcall(Finished.save) end
        if not ok then require("logger").warn("SolarUI finished books:", err) end
    end
    DocSettings.updateLocation = function(from, to, copy, ...)
        local leaves = from and not copy and from ~= to
        if leaves and (not to or inTrash(to)) then safely(Finished.deleted, from) end
        local r = orig(from, to, copy, ...)
        if leaves and to then safely(Finished.moved, from, to) end
        return r
    end
    -- a status set in KOReader's own windows
    local util = require("apps/filemanager/filemanagerutil")
    if type(util.saveSummary) == "function" then
        local save = util.saveSummary
        util.saveSummary = function(book, ...)
            local ds = save(book, ...)
            local path = type(book) == "string" and book or type(book) == "table" and book.data and book.data.doc_path
            if path then safely(Finished.note, path) end
            return ds
        end
    end
end

return Finished
