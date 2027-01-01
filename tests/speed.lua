-- What makes SolarUI quick on a big library: compiled copies of its modules,
-- the recent order, folder notes, many books' details read at once, the search
-- and the groupings; each must give what the slow way gives.
-- Run: cd <emulator>/koreader && ./luajit <repo>/tests/speed.lua <repo>

local REPO = arg[1] or "."
local Kit = dofile(REPO .. "/tests/kit.lua").boot(REPO)

-- the recent order, made without sorting everything again, is the one a full sort gives
do
    local Library = require("solarui/data/library")
    local History = require("solarui/data/history")
    local lfs = require("libs/libkoreader-lfs")
    local tmp = os.tmpname()
    os.remove(tmp)
    lfs.mkdir(tmp)
    for i = 1, 12 do
        local f = io.open(tmp .. "/book" .. i .. ".epub", "w")
        f:close()
        lfs.touch(tmp .. "/book" .. i .. ".epub", 1000000 + (i % 5) * 100, 1000000 + (i % 5) * 100)
    end
    local books = Library.list(tmp).books
    local map = { [books[3]] = 50, [books[7]] = 90, [books[9]] = 50, [books[12]] = 70 }
    local real = History.openedMap
    History.openedMap = function() return map end
    local want = {}
    for i, p in ipairs(books) do want[i] = p end
    table.sort(want, function(x, y)
        local ox, oy = map[x] or 0, map[y] or 0
        if ox ~= oy then return ox > oy end
        local mx, my = lfs.attributes(x, "modification"), lfs.attributes(y, "modification")
        if mx ~= my then return mx > my end
        return x < y
    end)
    Kit.ok(table.concat(Library.sortNow(books, "recent"), "|") == table.concat(want, "|"), "opened books come first, the rest by age")
    History.openedMap = real
    for i = 1, 12 do os.remove(tmp .. "/book" .. i .. ".epub") end
    lfs.rmdir(tmp)
end

-- what is remembered of the folders
do
    local lfs = require("libs/libkoreader-lfs")
    local tmp = os.tmpname()
    os.remove(tmp)
    lfs.mkdir(tmp)
    local Notes = require("solarui/data/foldernotes")
    local file = Notes.file
    Notes.reset()
    Notes.file = tmp .. "/notes.lua"
    local dir, reads = tmp .. "/f", 0
    lfs.mkdir(dir)
    lfs.touch(dir, 1000000, 1000000)
    local function read() reads = reads + 1; return { "x", "y" } end
    local note = Notes.get(dir, read)
    Kit.ok(note.count == 2 and note.first == "x" and reads == 1, "a folder is read once")
    Notes.flush()
    Notes.reset()
    Kit.ok(Notes.get(dir, read).count == 2 and reads == 1, "and remembered at the next start")
    lfs.touch(dir, 2000000, 2000000)
    Notes.get(dir, read)
    Kit.ok(reads == 2, "until it changes")
    Notes.reset()
    Notes.file = file
end

-- a book still open: its progress is known before it is on disk
do
    local Books = require("solarui/data/books")
    local live = require("luasettings"):wrap({ percent_finished = 0.42, summary = { status = "reading" }, doc_pages = 100,
        annotations = { { text = "A line kept", datetime = "2026-01-01", page = 3 } } })
    local revision = Books.revision
    Books.forget("/no/such/book.epub", live)
    local st = Books.state("/no/such/book.epub")
    Kit.ok(st.status == "reading" and st.percent == 0.42 and st.annotated == true, "a book still open gives its state from memory")
    Kit.ok(Books.revision == revision + 1, "and what was worked out from it is out of date")
    Books.forget("/no/such/book.epub")
end

-- details of many books read at once are those read one by one
do
    local SQ3 = require("lua-ljsqlite3/init")
    local Books = require("solarui/data/books")
    local Library = require("solarui/data/library")
    local Groups = require("solarui/data/libgroups")
    local file = os.tmpname()
    os.remove(file)
    local conn = SQ3.open(file)
    conn:exec("CREATE TABLE bookinfo (directory TEXT, filename TEXT, in_progress INTEGER, has_meta TEXT, title TEXT, authors TEXT, "
        .. "series TEXT, series_index REAL, keywords TEXT, pages INTEGER, language TEXT)")
    local rows, paths = {}, {}
    local put = conn:prepare("INSERT INTO bookinfo VALUES (?,?,?,?,?,?,?,?,?,?,?)")
    for i = 1, 60 do
        local name = "book" .. i .. ".epub"
        local row = { in_progress = 0, has_meta = i ~= 7 and "Y" or nil, title = i ~= 8 and "Öğle " .. i or nil, authors = "Ann " .. i % 4 .. "\nBo",
            series = i % 3 == 0 and "Set " .. i % 2 or nil, series_index = i % 3 == 0 and 60.5 - i or nil, keywords = i % 5 == 0 and "Art\nSea" or nil,
            pages = i * 10, language = "tr" }
        paths[i] = "/no/such/" .. name
        rows[paths[i]] = row
        put:reset():bind("/no/such/", name, row.in_progress, row.has_meta, row.title, row.authors, row.series, row.series_index, row.keywords, row.pages,
            row.language):step()
    end
    put:close()
    conn:close()
    local asked = 0
    package.loaded.bookinfomanager = { db_location = file, getBookInfo = function(_self, path) asked = asked + 1; return rows[path] end,
        isExtractingInBackground = function() return false end, extractInBackground = function() end }
    local all = Library.all
    Library.all = function() return paths end
    local FIELDS = { "title", "author", "authors", "series", "series_index", "keywords", "pages", "language" }
    local function text(path)
        local info, out = Books.info(path), {}
        for _i, f in ipairs(FIELDS) do out[#out + 1] = f .. "=" .. tostring(info[f]) end
        return table.concat(out, ";") .. table.concat(info.genres, ",")
    end
    local one = {}
    for i, p in ipairs(paths) do Books.forget(p); one[i] = text(p) end
    for _i, p in ipairs(paths) do Books.forget(p) end
    asked = 0
    Books.load(paths)
    Kit.ok(asked == 0, "many books are not asked for one at a time")
    local differ = 0
    for i, p in ipairs(paths) do if text(p) ~= one[i] then differ = differ + 1 end end
    Kit.ok(differ == 0, "their details are the same (" .. differ .. " differ)")

    Kit.ok(#Library.search("öĞLE") == 58, "a search finds capitals of every alphabet")
    Kit.ok(#Library.search("ann bo 60") == 1, "and every word must be there")
    Kit.ok(#Library.search("nothing such") == 0, "or nothing is found")
    local total, in_order = 0, true
    for _i, g in ipairs(Groups.list("series")) do
        local books = Groups.books("series", g.key)
        total = total + #books
        Kit.ok(#books == g.count, "a group holds as many books as it says")
        for j = 2, #books do in_order = in_order and (Books.info(books[j - 1]).series_index or 0) <= (Books.info(books[j]).series_index or 0) end
    end
    Kit.ok(total == 60 and in_order, "every book is in a series group, in order")
    rows[paths[1]].authors = "Zed"
    Books.forget(paths[1])
    Kit.ok(#Groups.books("author", "Zed") == 1, "a changed book moves to its group")
    Library.all = all
    package.loaded.bookinfomanager = nil
    os.remove(file)
end

-- compiled copies of modules: made at the first load, used while the source
-- stays as it was, made again when it changes (last here: the loader stays in)
do
    local BcCache = require("solarui/bccache")
    local lfs = require("libs/libkoreader-lfs")
    local tmp = (os.getenv("TMPDIR") or "/tmp") .. "/solarui-test-bc"
    os.execute("rm -rf '" .. tmp .. "'; mkdir -p '" .. tmp .. "/root/solarui'")
    local src = tmp .. "/root/solarui/bctest.lua"
    local function write(v, t)
        local f = io.open(src, "w")
        f:write("return { v = " .. v .. " }\n")
        f:close()
        lfs.touch(src, t, t)
    end
    write(1, 1000000)
    BcCache.install(tmp .. "/root", tmp .. "/cache")
    local m = require("solarui/bctest")
    Kit.ok(m.v == 1, "a module loads through the cache")
    Kit.ok(lfs.attributes(tmp .. "/cache/solarui~bctest.bc", "mode") == nil, "nothing is written while it loads")
    BcCache.saveCopies()
    local copy = tmp .. "/cache/solarui~bctest.bc"
    Kit.ok(lfs.attributes(copy, "mode") == "file", "its compiled copy is kept")
    local f = io.open(copy, "rb")
    local stamp = f:read("*l")
    f:close()
    local z = require("ffi").loadlib("z", 1)
    local other = string.dump(loadstring("return { v = 2, where = debug.getinfo(1, 'S').source }", "@" .. src))
    local function put(bytes)
        local out = io.open(copy, "wb")
        out:write(stamp, "\n", tostring(tonumber(z.crc32(0, other, #other))), "\n", bytes)
        out:close()
    end
    put(other:sub(1, -9) .. ("\0"):rep(8))
    package.loaded["solarui/bctest"] = nil
    Kit.ok(require("solarui/bctest").v == 1, "a copy damaged by a power cut is not run")
    put(other)
    package.loaded["solarui/bctest"] = nil
    m = require("solarui/bctest")
    Kit.ok(m.v == 2, "the copy is what loads while the source is unchanged")
    Kit.ok(m.where == "@" .. src, "a module from its copy still knows its source file (paths.lua relies on it)")
    write(33, 2000000)
    package.loaded["solarui/bctest"] = nil
    Kit.ok(require("solarui/bctest").v == 33, "a changed source is read again")
    f = io.open(copy, "wb")
    f:write("not bytecode")
    f:close()
    package.loaded["solarui/bctest"] = nil
    Kit.ok(require("solarui/bctest").v == 33, "a broken copy falls back to the source")
    package.loaded["solarui/bctest"] = nil

    -- the start's modules are packed together, and the next start loads them from the pack
    BcCache.packStart()
    local pf = io.open(tmp .. "/cache/start.pack", "rb")
    local packed = pf and pf:read("*a") or ""
    if pf then pf:close() end
    Kit.ok(packed:find("solarui/bctest", 1, true) ~= nil, "the modules a start loaded are packed")
    local t = lfs.attributes(src, "modification")
    f = io.open(src, "w")
    f:write("return { v = 44 }\n")   -- (same size and age: the stamp still matches)
    f:close()
    lfs.touch(src, t, t)
    f = io.open(copy, "wb")
    f:write("broken")
    f:close()
    local Next = dofile(REPO .. "/solarui/bccache.lua")   -- the next start
    Next.install(tmp .. "/root", tmp .. "/cache")
    Kit.ok(require("solarui/bctest").v == 33, "the next start loads the module from the pack")
    package.loaded["solarui/bctest"] = nil
    write(55, 3000000)
    Kit.ok(require("solarui/bctest").v == 55, "a module changed since it was packed is read from its source")
    package.loaded["solarui/bctest"] = nil
    table.remove(package.loaders, 2)
end

-- damaged files of kept answers count as empty, and are written again
do
    local KeptFile = require("solarui/data/keptfile")
    local path = os.tmpname()
    for _i, text in ipairs({ "return 5", "return { broken", "", "return { books = 7 }" }) do
        local f = io.open(path, "w")
        f:write(text)
        f:close()
        local kept = KeptFile:new("test.lua", 1)
        local books = kept:read("books", path)
        Kit.ok(type(books) == "table" and next(books) == nil, "a damaged file counts as empty: " .. text)
        books.a = 1
        kept:touch()
        kept:flush()
        local again = KeptFile:new("test.lua", 1)
        Kit.ok(again:read("books", path).a == 1, "and is whole again once written: " .. text)
    end
    os.remove(path)
    os.remove(path .. ".old")
end

-- a cover cache that cannot be read is left alone for a while
do
    local Books = require("solarui/data/books")
    local real, asked = package.loaded["bookinfomanager"], 0
    package.loaded["bookinfomanager"] = { getBookInfo = function() asked = asked + 1; error("file is not a database") end }
    for i = 1, 20 do Books.cached("/nowhere/" .. i .. ".epub") end
    Kit.ok(asked == 3, "a damaged cover cache is asked three times, not " .. asked)
    package.loaded["bookinfomanager"] = real
end

-- the full width of a grey screen in software night mode can be turned round
do
    local Blitbuffer = require("ffi/blitbuffer")
    local Paint = require("solarui/gfx/paint")
    for _i, kind in ipairs({ "TYPE_BB8", "TYPE_BBRGB32" }) do
        local bb = Blitbuffer.new(60, 20, Blitbuffer[kind])
        bb:fill(Blitbuffer.COLOR_WHITE)
        bb:invert()
        Kit.ok(pcall(Paint.invert, bb, 0, 5, 60, 10), "a full row is turned round at night, " .. kind)
        bb:invert()
        local right = true
        for x = 0, 59 do
            if bb:getPixel(x, 5):getColor8().a ~= 0 or bb:getPixel(x, 4):getColor8().a ~= 0xFF then right = false end
        end
        Kit.ok(right, "every pixel of it and no other, " .. kind)
        bb:free()
    end
end

-- new books are read a few at a time, the page asked for last first, and shown as they come
do
    package.loaded["solarui/data/extraction"] = nil
    local Extraction = require("solarui/data/extraction")
    local UIManager = require("ui/uimanager")
    local schedule, tick, later = UIManager.scheduleIn, UIManager.nextTick, {}
    UIManager.scheduleIn = function(_, _s, fn) later[#later + 1] = fn end
    UIManager.nextTick = function(_, fn) later[#later + 1] = fn end
    -- what was scheduled so far runs, and not what that schedules
    local function turn()
        local now = later
        later = {}
        for _i, fn in ipairs(now) do fn() end
    end
    local batches, read, alive, forgotten, told, done = {}, {}, true, 0, {}, 0
    local manager = { isExtractingInBackground = function() return alive end,
        extractInBackground = function(_, files)
            local b = {}
            for i, f in ipairs(files) do b[i] = f.filepath end
            batches[#batches + 1] = table.concat(b, " ")
        end }
    Extraction.setup({
        manager = function() return manager end,
        cached = function(p) return read[p] and { in_progress = 0 } or nil end,
        forget = function(paths) forgotten = forgotten + #paths end,
    })
    Extraction.listen(function(paths) for _i, p in ipairs(paths) do told[#told + 1] = p end end)
    for i = 1, 6 do Extraction.queue("a" .. i) end
    Extraction.whenDone(function() done = done + 1 end)
    turn()
    Kit.ok(batches[1] == "a1 a2 a3 a4" and Extraction.busy(), "the first four go off together: " .. tostring(batches[1]))
    Extraction.queue("b1")
    Extraction.queue("b2")
    Extraction.queue("a1")
    read.a1 = true
    turn()
    turn()
    Kit.ok(#told == 1 and told[1] == "a1", "a book is shown as soon as it was read, while the others still are")
    read.a2, read.a3, read.a4 = true, true, true
    turn()
    Kit.ok(#told == 4 and batches[2] == "b1 b2 a5 a6", "the page asked for last comes before what is left: " .. tostring(batches[2]))
    alive = false
    turn()
    Kit.ok(#told == 8 and forgotten == 8 and done == 1 and not Extraction.busy(), "it ends when the process does, read or not")
    turn()
    Kit.ok(#later == 0, "and nothing is left running")
    UIManager.scheduleIn, UIManager.nextTick = schedule, tick
    package.loaded["solarui/data/extraction"] = nil
end

-- a screen got ready at home: everything on it is painted once, in slices, and one failing element stops nothing
do
    local Warm = require("solarui/ui/warm")
    local UIManager = require("ui/uimanager")
    local schedule, later = UIManager.scheduleIn, {}
    UIManager.scheduleIn = function(_, _s, fn) later[#later + 1] = fn end
    local painted, done, left, home = {}, 0, 0, true
    local function leaf(name, path) return { path = path, paint = function() painted[#painted + 1] = name end } end
    local function build()
        return { paint = function() painted[#painted + 1] = "all" end, children = { leaf("a", "/a.epub"), { paint = function() end, child = leaf("b") },
            { paint = function() error("no") end }, leaf("c", "/c.epub") } }
    end
    local function finish() while #later > 0 do table.remove(later, 1)() end end
    Warm.run(Warm.screen({ "solarui/ui/grid" }, build), function() return home end, function() done = done + 1 end, function() left = left + 1 end)
    finish()
    Kit.ok(table.concat(painted, " ") == "a b c all" and done == 1, "a screen is painted element by element, then as a whole: " .. table.concat(painted, " "))
    Kit.ok(Warm.only({ "/a.epub", "/c.epub" }) and not Warm.only({ "/a.epub", "/x.epub" }), "its books are known")
    home, painted = false, {}
    Warm.run(Warm.screen({}, build), function() return home end, nil, function() left = left + 1 end)
    finish()
    Kit.ok(#painted == 0 and left == 1, "it stops when the reader goes somewhere else")
    UIManager.scheduleIn = schedule
end

-- a folder's cover is kept on disk like a book's
do
    local tile = require("solarui/ui/booktile").folder({ name = "Shelf" }, 100, 160, 3, function() end, "/a/b.epub", true)
    Kit.ok(tile.children[1].ready == true, "a folder's cover is kept for the next start")
end

Kit.finish("speed")
