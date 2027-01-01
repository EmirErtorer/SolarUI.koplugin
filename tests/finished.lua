-- The record of finished books (data/finished.lua), the goal that counts from
-- it, and home opening without looking through the library.
-- Run: luajit tests/finished.lua <repo>
local REPO = arg[1]
local Kit = dofile(REPO .. "/tests/kit.lua").boot(REPO)
local ok = Kit.ok
local DocSettings = require("docsettings")
local lfs = require("libs/libkoreader-lfs")
local ffiUtil = require("ffi/util")
local UIManager = require("ui/uimanager")
local Finished = require("solarui/data/finished")
local Goal = require("solarui/data/goal")
local Library = require("solarui/data/library")
local Settings = require("solarui/settings")

local root = ffiUtil.realpath(os.getenv("TMPDIR") or "/tmp") .. "/solarui-finished-books"
os.execute("rm -rf '" .. root .. "' && mkdir -p '" .. root .. "/manga' '" .. root .. "/other'")
G_reader_settings:saveSetting("home_dir", root)
G_reader_settings:saveSetting("document_metadata_folder", "doc")
local year = os.date("%Y")

-- Make a book; `status` nil leaves it unopened.
local function book(name, status, md5, day)
    local p = root .. "/" .. name
    local f = io.open(p, "w"); f:write(name); f:close()
    if status then
        local ds = DocSettings:open(p)
        ds:saveSetting("summary", { status = status, modified = year .. "-03-" .. (day or "10") })
        ds:saveSetting("doc_props", { title = "Title of " .. name, authors = "First Author\nSecond" })
        if md5 then ds:saveSetting("partial_md5_checksum", md5) end
        ds:flush()
    end
    return p
end
-- Look through the whole library now.
local function scan()
    Library.reset()
    local step = Finished.scan(Library.all())
    repeat until step()
end
local function count() return #Goal.finishedIn(tonumber(year)) end
-- Delete a book the way KOReader's file browser does.
local function koreaderDelete(p)
    os.remove(p)
    require("ui/widget/booklist").resetBookInfoCache(p)
    DocSettings.updateLocation(p)
end

Finished.install()
Finished.install()
local one = book("manga/one.cbz", "complete", "aaa", "11")
local two = book("manga/two.cbz", "complete", "bbb", "12")
local three = book("manga/three.cbz", "reading", "ccc")
book("other/four.epub")

ok(not Finished.ready() and count() == 0, "before the library is looked through nothing is counted and the record says so")
scan()
ok(Finished.ready() and count() == 2, "both finished books are found")

-- #5: books deleted after reading
koreaderDelete(one)
ok(count() == 2, "a finished book deleted in KOReader still counts")
scan()
ok(count() == 2, "and after the library is looked through again")
koreaderDelete(three)
scan()
ok(count() == 2, "an unfinished book that is deleted does not count")
local gone
for _, b in ipairs(Goal.finished()) do if b.path == one then gone = b end end
ok(gone and gone.gone and gone.title == "Title of manga/one.cbz" and gone.author == "First Author", "its title and author are kept")

-- finished and deleted at once, never seen by a scan
local five = book("manga/five.cbz", "complete", "eee", "13")
koreaderDelete(five)
ok(count() == 3, "a book finished and deleted before the library was looked at counts too")

-- files that vanish without a word (over USB)
os.execute("rm -rf '" .. two .. "' '" .. two:gsub("%.cbz$", ".sdr") .. "'")
scan()
ok(count() == 3, "a finished book deleted over USB still counts")

-- the record outlives a restart
Finished.unload()
ok(Finished.ready() and count() == 3, "the record is read back from its file")

-- a new copy of a deleted book
book("manga/one.cbz")
scan()
ok(count() == 3, "a new copy of a deleted book does not take it off")
book("manga/one.cbz", "reading", "aaa")
scan()
ok(count() == 3, "nor does reading it again")
book("manga/one.cbz", "complete", "aaa", "20")
scan()
ok(count() == 3, "and finishing it again counts once")

-- moved and renamed books count once
local six = book("manga/six.cbz", "complete", "fff", "14")
scan()
ok(count() == 4, "another finished book")
local Files = require("solarui/data/files")
local moved = Files.moveInto(six, root .. "/other")
ok(moved and count() == 4, "a move in SolarUI keeps the count")
scan()
ok(count() == 4, "also after the next look")
os.rename(moved, root .. "/manga/six again.cbz")
os.rename((moved:gsub("%.cbz$", ".sdr")), root .. "/manga/six again.sdr")
os.rename(root .. "/manga/six again.sdr/metadata.cbz.lua", root .. "/manga/six again.sdr/metadata.cbz.lua")
scan()
ok(count() == 4, "a book renamed outside SolarUI counts once (" .. count() .. ")")
Files.rename(root .. "/manga", "comics")
ok(count() == 4, "a renamed folder keeps the count")
scan()
ok(count() == 4, "also after the next look")

-- marked done in one of KOReader's own windows
local seven = book("other/seven.epub", "reading")
require("apps/filemanager/filemanagerutil").saveSummary(seven, { status = "complete" })
ok(count() == 5, "a book marked done in KOReader's windows counts at once")
require("apps/filemanager/filemanagerutil").saveSummary(seven, { status = "reading" })
ok(count() == 4, "and stops when that is undone")

-- the reader changes their mind
local again = root .. "/comics/six again.cbz"
require("solarui/actions").writeStatus(again, "reading")
ok(count() == 3, "a book marked as reading again leaves the count at once")
require("solarui/actions").writeStatus(again, "complete")
local dated = Goal.finished()[1]
ok(count() == 4 or dated.path == again, "and comes back when it is done")
local total = #Goal.finished()

-- SolarUI's trash
local Trash = require("solarui/data/trash")
ok(Trash.put(again) and #Goal.finished() == total, "a finished book in the trash still counts")
scan()
local id
for _, it in ipairs(Trash.list()) do if it.origin == again then id = it.id end end
local back = id and Trash.restore(id)
scan()
ok(back == again and #Goal.finished() == total, "once, when it is put back")
Trash.put(again)
for _, it in ipairs(Trash.list()) do if it.origin == again then Trash.purge(it.id) end end
scan()
ok(#Goal.finished() == total, "and when the trash is emptied")

-- only chosen folders are counted
Settings.set("stats_scope", { root .. "/other" })
ok(#Goal.finished() == 0, "the chosen folders still limit the count")
Settings.set("stats_scope", {})

-- taken off by hand
Finished.remove(again)
ok(#Goal.finished() == total - 1, "a deleted book can be taken off the count")
scan()
ok(#Goal.finished() == total - 1, "and stays off")

-- marked done without a date: the day its reading data was written
do
    local before = count()
    local eight = book("other/eight.epub", "complete", "h8")
    local ds = DocSettings:open(eight)
    ds:saveSetting("summary", { status = "complete" })
    ds:flush()
    scan()
    ok(count() == before + 1, "a finished book without a date counts in the year it was finished")
end

-- deleted before there was a record: KOReader's archive of reading data still has it
do
    local arc = root .. "/archive"
    lfs.mkdir(arc)
    G_reader_settings:saveSetting("document_metadata_arc_folder", arc)
    local function archived(md5, status, path)
        local f = require("luasettings"):open(arc .. "/" .. md5 .. ".lua")
        f:saveSetting("doc_path", path)
        f:saveSetting("partial_md5_checksum", md5)
        f:saveSetting("doc_props", { title = "Archived " .. md5 })
        f:saveSetting("summary", { status = status, modified = year .. "-02-01" })
        f:flush()
    end
    local before = count()
    archived("old1", "complete", root .. "/comics/long gone.cbz")
    archived("old2", "reading", root .. "/comics/not finished.cbz")
    archived("h8", "complete", root .. "/comics/eight under another name.epub")
    scan()
    ok(count() == before + 1, "a finished book deleted long ago is found in KOReader's archive (" .. count() - before .. ")")
    Finished.remove(root .. "/comics/long gone.cbz")
    scan()
    ok(count() == before, "and stays off once the reader takes it off")
    G_reader_settings:delSetting("document_metadata_arc_folder")
end

-- the goal tab with deleted books on its shelf
do
    local History = require("solarui/screens/history")
    local W, H = Kit.Screen:getWidth(), Kit.Screen:getHeight()
    local done, err = pcall(function()
        local s = History:new({})
        s.tab = "goal"
        local r = s:build({ w = W, h = H })
        r:layout(W, H)
        local bb = Kit.canvas()
        r:paint(bb, 0, 0)
        if arg[2] then Kit.png(bb, arg[2]) end
        bb:free()
    end)
    ok(done, "the goal tab draws deleted books: " .. tostring(err))
end

-- a garden begun before the library was looked through counts books from then on
do
    local State = require("solarui/garden/state")
    local source = State.source
    local reading = { total = 0, pages = {}, streak = 0, books = 7, days = {}, year_books = 0, books_pending = true }
    State.source = function() return reading end
    Settings.set("garden", nil)
    State.unload()
    ok(State.seeds() == State.GIFT_SEEDS and State.owed() == 0, "no seeds while the books are not all counted")
    reading.books, reading.books_pending = 40, false
    ok(State.seeds() == State.GIFT_SEEDS and State.owed() == 0, "the books finished before the garden give none")
    reading.books = 41
    ok(State.seeds() == State.GIFT_SEEDS + 1 and State.owed() == 1, "the next one does")
    State.source = source
    Settings.set("garden", nil)
    State.unload()
end

-- #4: home is on the screen before the library is read, whatever its size
do
    for i = 1, 300 do book(string.format("other/b%03d.epub", i), i <= 200 and "complete" or "reading", "m" .. i) end
    Library.reset()
    Finished.unload()
    os.remove(Finished.file)
    local App = require("solarui/app")
    local opened, listed = 0, 0
    local open, dir = DocSettings.open, lfs.dir
    DocSettings.open = function(...) opened = opened + 1; return open(...) end
    lfs.dir = function(...) if tostring((...)):sub(1, #root) == root then listed = listed + 1 end; return dir(...) end
    App.open()
    UIManager:forceRePaint()
    ok(opened < 20 and listed == 0, string.format("home is painted before the library is read (%d sidecars, %d folders)", opened, listed))
    local time = require("ui/time")
    local longest, t = 0, time.now()
    local Indexer = require("solarui/data/indexer")
    while Indexer.pending() and time.to_ms(time.since(t)) < 20000 do
        local s = time.now()
        UIManager:_checkTasks()
        longest = math.max(longest, time.to_ms(time.since(s)))
        ffiUtil.usleep(2000)
    end
    ok(not Indexer.pending() and Finished.ready(), "then the library is looked through while home is idle")
    ok(count() >= 200, "and the finished books are counted (" .. count() .. ")")
    print(string.format("longest wait between touches while indexing: %.0f ms", longest))
    -- the next start reads the record alone
    Finished.unload(); Library.reset()
    App.close()
    opened, listed = 0, 0
    App.open()
    UIManager:forceRePaint()
    ok(opened < 20 and listed == 0 and count() >= 200, "the next start shows the count at once, from the record (" .. opened .. " sidecars)")
    -- a book finished in the reader counts when home comes back
    local before = count()
    local last = book("other/last.epub", "complete", "last", "30")
    App.bookOpened()
    App.bookClosed(last)
    App.raise()
    ok(count() == before + 1, "a book just finished counts as home comes back")
    App.close()
    DocSettings.open, lfs.dir = open, dir
end

-- a damaged CoverBrowser cache, or a book that never gets read
do
    package.loaded["solarui/data/books"], package.loaded["solarui/data/extraction"] = nil, nil   -- (a new session)
    local Books = require("solarui/data/books")
    local bim = require("bookinfomanager")
    local get, extract, busy = bim.getBookInfo, bim.extractInBackground, bim.isExtractingInBackground
    bim.getBookInfo = function() error("database disk image is malformed") end
    local p = root .. "/other/b001.epub"
    Books.forget(p)
    local fine, info = pcall(Books.info, p)
    ok(fine and info.title == "b001", "a damaged cache gives the file's name instead of an error")
    ok(pcall(require("solarui/data/covers").get, p, 50, 70), "and no cover")
    local asked = 0
    bim.getBookInfo = function() return nil end
    bim.extractInBackground = function() asked = asked + 1; return false end
    bim.isExtractingInBackground = function() return false end
    Books.forget(p)
    local schedule = UIManager.scheduleIn
    local later = {}
    UIManager.scheduleIn = function(_, _s, fn) later[#later + 1] = fn end
    for _ = 1, 20 do
        Books.info(p)
        while #later > 0 do table.remove(later, 1)() end
    end
    UIManager.scheduleIn = schedule
    ok(asked == 3, "a book that cannot be read is asked for three times, not for ever (" .. asked .. ")")
    bim.getBookInfo, bim.extractInBackground, bim.isExtractingInBackground = get, extract, busy
end

os.execute("rm -rf '" .. root .. "'")
Kit.finish("finished")
