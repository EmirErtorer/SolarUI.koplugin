-- Ink Away, offered on the home screen to everyone: opened when it is
-- installed, otherwise described and installable from its GitHub releases.

local _ = require("solarui/gettext")

local InkAway = {
    id = "inkaway",
    name = "Ink Away",
    folder = "ink-away.koplugin",
    repo = "EmirErtorer/ink-away.koplugin",
    -- the zip each release carries
    zip = function(tag) return "ink-away.koplugin-" .. tag .. ".zip" end,
    -- the event Ink Away opens on
    open_event = "InkAwayOpen",
    icon = "quill",
    tagline = _("Draw, notes and ink"),
    description = _("Draw, take notes and write on your books with a finger or a stylus: drawings with layers, notebooks with lined, grid and planner pages, and ink on any book that follows the text. Export a transparent PNG or a PDF."),
}

-- Open Ink Away's annotation mode on a book: the one being read, the one put
-- away under home or the one read last, brought back first (the mode belongs to an open book).
function InkAway.annotate()
    local Addons = require("solarui/apps/addons")
    local ui = require("apps/reader/readerui").instance
    if ui and ui.document and not require("solarui/park").isParked() then   -- a book is open: annotate it
        if not Addons.loadedIn(ui, InkAway) then return Addons.launch(InkAway) end
        return ui:handleEvent(require("ui/event"):new("InkAwayAnnotate"))
    end
    if Addons.status(InkAway) ~= "ready" then return Addons.launch(InkAway) end
    local path = require("solarui/park").file()
    path = path or require("solarui/data/history").lastFile()
    if not path then return require("solarui/app").toast(_("Open a book first")) end
    require("solarui/app").openBook(path, function(reader)
        require("ui/uimanager"):nextTick(function() reader:handleEvent(require("ui/event"):new("InkAwayAnnotate")) end)
    end)
end

-- SolarUI icons for the options of Ink Away's quick menu, one of its own for each.
local TILE_ICONS = { pen = "pen", booknotes = "notes", split = "split", board = "board", search = "annots",
    clipboard = "capture", notebook = "sketchbook", library = "library", cards = "cards" }

-- The icon of an option: SolarUI's, or for one it has no icon for, the one Ink
-- Away draws itself (never another option's).
local function tileIcon(name)
    if TILE_ICONS[name] then return TILE_ICONS[name] end
    local path = require("solarui/apps/addons").pluginsDir() .. "/" .. InkAway.folder .. "/ink/icons/" .. tostring(name) .. ".svg"
    if require("libs/libkoreader-lfs").attributes(path, "mode") == "file" then return path end
    return "grid"
end

-- Ink Away's quick menu (its pen tab in the top menu) drawn as a SolarUI sheet,
-- over home or, in a book, in a popup of its own, with the same actions and
-- gesture hints as Ink Away's own sheet. `ui` is the file browser or the reader
-- the tab belongs to. False when Ink Away is not running there, so the caller
-- can use Ink Away's own.
function InkAway.quickMenu(ui, in_book)
    local plugin = ui and ui[(InkAway.folder:gsub("%.koplugin$", ""))]
    local ok, Launcher = pcall(require, "ink/launcher")
    local ok_l, L = pcall(require, "ink/l10n")
    if not (plugin and ok and ok_l) then return false end
    local tiles = Launcher.tiles(plugin, L, function(text, ...)
        local args = { ... }
        return (text:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
    end)
    local actions = {}
    for _i, t in ipairs(tiles) do
        actions[#actions + 1] = { icon = tileIcon(t.icon), label = t.title, sub = t.note,
            on_tap = function() require("ui/uimanager"):nextTick(t.run) end }
    end
    local o = {
        title = "Ink Away",   -- i18n: keep
        sub = _("Draw, notes and ink"), cols = 1, dock = "top", actions = actions,
    }
    if not in_book then
        require("solarui/app").sheet(o)
        return true
    end
    local Dialog = require("solarui/ui/dialog")
    local Popup = require("solarui/popup")
    local popup
    local function close() if popup then popup:close(); popup = nil end end
    popup = Popup:new({ element = Dialog.sheet(o, close, require("device").screen:getWidth()),
        on_outside = close, on_back = function() close(); return true end })
    popup:open()
    return true
end

return InkAway
