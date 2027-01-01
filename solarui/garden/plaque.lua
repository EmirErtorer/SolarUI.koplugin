-- The passages shown in the book on the garden's table, in two parts the
-- reader switches between: their own highlights, drawn at random from every
-- book they have highlighted in, and lines the garden writes about the
-- season. Each comes in a different order on each visit.

local Books = require("solarui/data/books")
local Nature = require("solarui/garden/nature")
local Passages = require("solarui/data/passages")
local Season = require("solarui/garden/season")

local Plaque = {}

-- The longest the reader waits for books not looked at yet, in milliseconds.
local BUDGET_MS = 250

-- The highlights short enough for a page from every book in the reading
-- history, each as the place to read it from (see `passage`).
function Plaque.candidates(budget_ms)
    return Passages.all(budget_ms or BUDGET_MS)
end

-- A dealt passage in full: { text, title, author, path, chapter, pageno,
-- date, note, page, pos0 } (page and pos0 are the place in the book, to open
-- it there), or nil when it is no longer there.
function Plaque.passage(q)
    if not q or q.text then return q end
    local a = Passages.read(q)
    if not a then return nil end
    local info = Books.info(a.path)
    a.title, a.author = info.title, info.author
    return a
end

-- One of the reader's highlights, chosen by the number `seed`, from the books
-- already looked at; nil when there is none.
function Plaque.one(seed)
    local list = Plaque.candidates(0)
    if #list == 0 then return nil end
    return Plaque.passage(list[seed % #list + 1])
end

-- A list shuffled by `s` (the same seed, the same order); returns the list.
local function shuffled(list, s)
    s = math.floor(s or 1) % 2147483646 + 1
    for i = #list, 2, -1 do
        s = s * 48271 % 2147483647
        local j = 1 + math.floor(s / 2147483647 * i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

-- The two parts of the book.
Plaque.HIGHLIGHTS = "highlights"
Plaque.GARDEN = "garden"

-- The passages of one part (`which`, Plaque.HIGHLIGHTS by default) in an
-- order shuffled by `seed` (the same seed, the same order), so each visit to
-- the garden starts at a different one: the reader's highlights, or the lines
-- about the season written for the garden (see garden/nature.lua).
function Plaque.deal(seed, which)
    if which == Plaque.GARDEN then
        return shuffled(Nature.passages(Season.now(), Season.NAMES[Season.now()]), (seed or 1) + 7)
    end
    return shuffled(Plaque.candidates(), seed)
end

return Plaque
