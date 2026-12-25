-- A book finished in the reader and deleted with KOReader's own delete stays
-- in the reading goal, on home and on the Goal tab; then a search typed on
-- the Russian keyboard.
local H = ...
local Goal, before, path
local function Finished() return require("solarui/data/finished") end
H.step(2, function() H.app().open("home") end)
for _i = 1, 12 do H.step(1, function() end) end
H.step(1, function()
    H.check(Finished().ready(), "the library was looked through while home was idle")
    Goal = require("solarui/data/goal")
    before = #Goal.finished()
    for _i, item in ipairs(require("solarui/data/history").recent(20)) do
        if item.path:match("%.epub$") and require("solarui/data/books").state(item.path).status ~= "complete" then path = item.path break end
    end
    H.check(path ~= nil, "there is a book to finish")
    H.app().openBook(path)
end)
H.step(6, function()
    local ui = require("apps/reader/readerui").instance
    H.check(ui ~= nil, "the book is open")
    ui.doc_settings:saveSetting("summary", { status = "complete", modified = os.date("%Y-%m-%d") })
    ui:handleEvent(require("ui/event"):new("Home"))
end)
H.step(5, function()
    H.check(H.onTop() and H.screen() == "home", "home is back")
    H.check(#Goal.finished() == before + 1, string.format("the finished book counts: %d, then %d", before, #Goal.finished()))
    local fm = require("apps/filemanager/filemanager")
    H.check(fm:deleteFile(path, true) == true and require("libs/libkoreader-lfs").attributes(path) == nil, "KOReader deleted it")
    H.check(#Goal.finished() == before + 1, "it still counts")
    require("solarui/data/library").reset()
    H.app().close()
    H.app().open("home")
end)
for _i = 1, 6 do H.step(1, function() end) end
H.step(1, function()
    H.check(#Goal.finished() == before + 1, "and after the library was looked through again")
    H.app().push("history", {})
    H.app().current().tab = "goal"
    H.app().render()
end)
H.step(2, function()
    H.shot("goal")
    for _i, b in ipairs(Goal.finished()) do
        if b.path == path then H.check(b.gone and b.title ~= nil, "its shelf entry is kept: " .. tostring(b.title)) end
    end
    G_reader_settings:saveSetting("language", "ru")
    H.app().go("home")
    H.app().push("search", { query = "" })
    H.app().current():ask()
end)
H.step(2, function() H.shot("russian") end)
