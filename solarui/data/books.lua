-- Facts about book files: title, authors, series and description from
-- CoverBrowser's cache, reading state from KOReader's book list cache. Books
-- the cache has not seen are read in the background (data/extraction.lua).

local BookList = require("ui/widget/booklist")
local CustomProps = require("solarui/data/customprops")
local DocumentRegistry = require("document/documentregistry")
local Extraction = require("solarui/data/extraction")
local util = require("util")
local _ = require("solarui/gettext")

local Books = {}

-- Counts the times a book's facts were dropped, so a cache of results built
-- from them can tell it is out of date.
Books.revision = 0

local info_cache = {}     -- path -> facts
local NONE = {}           -- the genres of a book without any

local BULK = 30   -- books not known yet from which all are read at once

-- A cache that cannot be read (damaged, or held by another program) is left
-- alone for a while after this many failures: each try opens the file again.
local MAX_FAILS, REST_S = 3, 60
local fails, rest_until = 0, 0

-- CoverBrowser's book info cache, or nil when that plugin is off.
local function bim()
    local ok, m = pcall(require, "bookinfomanager")
    return ok and m or nil
end

-- What CoverBrowser's cache holds about a book (with its cover when `cover`),
-- or nil. A damaged cache gives nothing instead of ending the screen being drawn.
-- The second value tells whether asking for the book to be read makes sense.
function Books.cached(path, cover)
    local m = bim()
    if not m or (fails >= MAX_FAILS and os.time() < rest_until) then return nil, false end
    local ok, bi = pcall(m.getBookInfo, m, path, cover)
    if not ok then
        fails, rest_until = fails + 1, os.time() + REST_S
        require("logger").warn("SolarUI: CoverBrowser's cache:", bi)
        return nil, false
    end
    fails = 0
    return bi, true
end

-- Is this file something KOReader can open?
function Books.isBook(path)
    return DocumentRegistry:hasProvider(path) and true or false
end

-- A title made from the file name, for books not read yet.
local function fileTitle(path)
    local _dir, name = util.splitFilePathName(path)
    return (name:gsub("%.[^.]+$", ""):gsub("[_]+", " "))
end

-- First author from CoverBrowser's newline separated list.
local function firstAuthor(authors)
    if not authors or authors == "" then return nil end
    return authors:match("^[^\n]+")
end

-- The genres in a keywords text: one per line (or separated by semicolons).
function Books.genres(keywords)
    local out, seen = {}, {}
    for part in (keywords or ""):gmatch("[^\n;]+") do
        local g = util.trim(part)
        if g ~= "" and not seen[g:lower()] then
            seen[g:lower()] = true
            out[#out + 1] = g
        end
    end
    return out
end

-- The details the book itself holds, from CoverBrowser's cache (read when
-- asked for, not kept: only the editor needs them).
function Books.original(path)
    local bi = Books.cached(path, false)
    if not (bi and bi.has_meta) then return {} end
    return {
        title = bi.title, authors = bi.authors, series = bi.series, series_index = bi.series_index,
        keywords = bi.keywords, language = bi.language, description = bi.description, pages = bi.pages,
    }
end

-- The book's description, or nil (the longest of its details by far, so it is
-- not kept with the others: only the page of one book shows it).
function Books.description(path)
    return Books.info(path).custom.description or Books.original(path).description
end

-- Lay the reader's own changes over a book's details.
local function withCustom(info, path)
    local custom = CustomProps.read(path)
    for key, value in pairs(custom) do
        if key == "title" and value ~= "" then info.title = value
        elseif key == "authors" then info.authors, info.author = value, firstAuthor(value)
        elseif key == "series_index" then info.series_index = tonumber(value) or value
        else info[key] = value end
    end
    info.genres = info.keywords and Books.genres(info.keywords) or NONE
    info.custom = custom
    return info
end

-- A book's facts from a row of CoverBrowser's cache.
local function facts(path, bi)
    return {
        path = path,
        title = (bi.title and bi.title ~= "") and bi.title or fileTitle(path),
        author = firstAuthor(bi.authors),
        authors = bi.authors,
        series = bi.series,
        series_index = bi.series_index,
        keywords = bi.keywords,
        pages = bi.pages,
        language = bi.language,
        known = true,
    }
end

-- Title, author, series, genres and pages of a book. `custom` holds what the
-- reader changed (see also Books.original and Books.description).
function Books.info(path)
    local info = info_cache[path]
    if info then return info end
    local bi, readable = Books.cached(path, false)
    if bi and bi.has_meta then
        info = facts(path, bi)
    else
        info = { path = path, title = fileTitle(path), known = bi ~= nil }
        if not bi and readable then Extraction.queue(path) end
    end
    info_cache[path] = withCustom(info, path)
    return info_cache[path]
end

-- The facts of many books at once: what CoverBrowser's cache holds of them is
-- read in one go, as a search or a grouping asks for every book there is.
function Books.load(paths)
    local missing = {}
    for _i, p in ipairs(paths) do
        if not info_cache[p] then missing[#missing + 1] = p end
    end
    local m = #missing > BULK and bim()
    if not m or not m.db_location then return end
    local ok, err = pcall(function()
        local conn = require("lua-ljsqlite3/init").open(m.db_location, "ro")
        local wanted = {}
        for _i, p in ipairs(missing) do wanted[p] = true end
        local read, res, n = pcall(conn.exec, conn, "SELECT directory, filename, title, authors, series, series_index, keywords, pages, language "
            .. "FROM bookinfo WHERE in_progress = 0 AND has_meta IS NOT NULL")
        conn:close()
        if not read then error(res, 0) end
        for i = 1, n or 0 do
            local path = res[1][i] .. res[2][i]
            if wanted[path] then
                info_cache[path] = withCustom(facts(path, { title = res[3][i], authors = res[4][i], series = res[5][i], series_index = tonumber(res[6][i]),
                    keywords = res[7][i], pages = tonumber(res[8][i]), language = res[9][i] }), path)
            end
        end
    end)
    if not ok then require("logger").warn("SolarUI: CoverBrowser's cache:", err) end
end

-- Only the status of `Books.state` (no table made: filters ask it of every book).
function Books.status(path)
    local bi = BookList.getBookInfo(path)
    if not bi.been_opened or bi.status == "new" then return "new" end
    return bi.status or "reading"
end

-- Reading state: { status, percent, pages, opened, annotated }. Status is
-- "new", "reading", "complete" or "abandoned". "new" is a book never opened or
-- one the reader marked unread (KOReader sets reading again when it is opened).
function Books.state(path)
    local bi = BookList.getBookInfo(path)
    if not bi.been_opened or bi.status == "new" then return { status = "new", percent = 0, opened = bi.been_opened or false } end
    local status = bi.status or "reading"
    local percent = bi.percent_finished or 0
    if status == "complete" then percent = 1 end
    return { status = status, percent = percent, pages = bi.pages, opened = true, annotated = bi.has_annotations }
end

-- The small badge for a book's tile: text and whether it stands out.
function Books.badge(path)
    local st = Books.state(path)
    if st.status == "new" then return _("New"), true end
    if st.status == "complete" then return _("Done"), false end
    if st.status == "abandoned" then return _("Paused"), false end
    return string.format("%d%%", math.floor(st.percent * 100 + 0.5)), false
end

-- Forget what is known about a book (it was just read, moved or changed).
-- `live`, the settings of a book still open, gives its reading state anew.
function Books.forget(path, live)
    Books.revision = Books.revision + 1
    info_cache[path] = nil
    Extraction.retry(path)
    BookList.resetBookInfoCache(path)
    if live and BookList.setBookInfoCache then BookList.setBookInfoCache(path, live) end
end

Extraction.setup({
    manager = bim,
    cached = function(path) return (Books.cached(path, false)) end,
    forget = function(paths)
        Books.revision = Books.revision + 1
        for _i, path in ipairs(paths) do info_cache[path] = nil end
    end,
})

return Books
