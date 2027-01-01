-- SolarUI plugin entry: adds "SolarUI" to KOReader's Start with choices,
-- opens SolarUI at boot when chosen, brings it back when a book closes, and
-- offers menu entries and a gesture action to open it.

-- SolarUI's modules load from compiled copies once made (see solarui/bccache.lua).
do
    local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/main%.lua$")
    local ok, BcCache = pcall(require, "solarui/bccache")
    if root and ok then pcall(BcCache.install, root, require("datastorage"):getDataDir() .. "/cache/solarui-bytecode") end
end

local Dispatcher = require("dispatcher")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("solarui/gettext")
local T = require("ffi/util").template

local START_WITH = "solarui"

-- The start is over: the modules it loaded are kept together for the next one.
local function packStart()
    local BcCache = _G.package.loaded["solarui/bccache"]
    if BcCache then pcall(BcCache.packStart) end
end

-- (KOReader closing within seconds of its start packs them then)
do
    local UIManager = require("ui/uimanager")
    if not UIManager._solarui_packs_on_quit then
        UIManager._solarui_packs_on_quit = true
        local quit = UIManager.quit
        UIManager.quit = function(...)
            packStart()
            return quit(...)
        end
    end
end

-- Switch LuaJIT's compiler back on (see below).
local function resumeJit()
    if jit then jit.on() end
end

-- A start straight to SolarUI home draws its first screen with LuaJIT's
-- compiler paused: it compiles each loop the first time it runs often, and at
-- start that costs more than running the few loops one screen needs as they
-- are. The compiler is back as soon as home is up or a drawing has to be made
-- (gfx/art.lua), and after a second at the latest whatever happens.
if jit and G_reader_settings and G_reader_settings:readSetting("start_with") == START_WITH then
    jit.off()
    require("ui/uimanager"):scheduleIn(1, resumeJit)
end

local SolarUI = WidgetContainer:extend({
    name = "SolarUI",
    is_doc_only = false,
})

local booted = false        -- the boot takeover runs once per session
local book_closed = false   -- a book closed since the file browser was last shown

-- SolarUI's own modules are required inside the handlers, not at the top, so
-- KOReader's start loads none of them unless SolarUI is actually used.

-- Add "SolarUI" to the Start with menu (once, on KOReader's own class).
local function registerStartWith()
    local ok, FMMenu = pcall(require, "apps/filemanager/filemanagermenu")
    if not ok or FMMenu._solarui_start_with or type(FMMenu.getStartWithMenuTable) ~= "function" then return end
    FMMenu._solarui_start_with = true
    local orig = FMMenu.getStartWithMenuTable
    FMMenu.getStartWithMenuTable = function(menu)
        local t = orig(menu)
        if type(t) ~= "table" or type(t.sub_item_table) ~= "table" then return t end
        table.insert(t.sub_item_table, {
            text = _("SolarUI"),
            radio = true,
            checked_func = function() return G_reader_settings:readSetting("start_with") == START_WITH end,
            callback = function()
                G_reader_settings:saveSetting("start_with", START_WITH)
                require("solarui/twin").claim()   -- (with its twin installed too, this one is in charge)
            end,
        })
        local orig_text = t.text_func
        t.text_func = function()
            if G_reader_settings:readSetting("start_with") == START_WITH then return T(_("Start with: %1"), _("SolarUI")) end
            return orig_text and orig_text() or ""
        end
        return t
    end
end

-- Is SolarUI the chosen home screen?
function SolarUI.isHome()
    return G_reader_settings:readSetting("start_with") == START_WITH
end

-- Will home cover the file browser being built now? At the first start when
-- SolarUI is the start screen, and when a book closes back to home (the same
-- choice onShow makes).
local function homeWillCover()
    if not require("solarui/twin").mine() then return false end
    if book_closed then
        local App = _G.package.loaded["solarui/app"]
        return (App and App.isOpen()) or require("solarui/settings").get("home_active", false) or SolarUI.isHome()
    end
    return not booted and SolarUI.isHome()
end

-- Hook into KOReader when the file browser or the reader starts.
function SolarUI:init()
    registerStartWith()
    if not self.ui.document then
        local ok, err = pcall(function()
            local LazyFM = require("solarui/lazyfm")
            LazyFM.install()
            LazyFM.arm(homeWillCover())
        end)
        if not ok then require("logger").warn("SolarUI file browser:", err) end
    end
    self.ui.menu:registerToMainMenu(self)
    self:onDispatcherRegisterActions()
    -- KOReader's own windows in SolarUI's style (each kind has a switch in Settings)
    local ok, err = pcall(function() require("solarui/skin/all").install(self.ui.document ~= nil) end)
    if not ok then require("logger").warn("SolarUI skins:", err) end
    -- a finished book that is deleted, here or in KOReader, stays in the reading goal
    ok, err = pcall(function() require("solarui/data/finished").install() end)
    if not ok then require("logger").warn("SolarUI finished books:", err) end
    if self.ui.document then self:styleReaderMenu() end
end

-- Inside a book, the drop-down menu is SolarUI's too (unless the reader chose
-- KOReader's own in Settings). Only this reader's own menu object is wrapped,
-- never KOReader's class, and any failure shows KOReader's menu as built, so
-- other plugins (ZenOS among them) are left as they are.
function SolarUI:styleReaderMenu()
    local km = self.ui.menu
    local show = km.onShowMenu
    km.onShowMenu = function(menu, tab_index, do_not_show)
        if do_not_show or not require("solarui/settings").get("styled_menu", true) or not require("solarui/twin").mine() then
            return show(menu, tab_index, do_not_show)
        end
        local Menu = require("solarui/menu")
        local ok, err = pcall(function() if not Menu.current() then Menu.open({ km = menu, reader = true }) end end)
        if not ok then
            require("logger").warn("SolarUI menu:", err)
            return show(menu, tab_index, do_not_show)
        end
        return true
    end
end

-- The gesture and hotkey action "SolarUI home".
function SolarUI:onDispatcherRegisterActions()
    Dispatcher:registerAction("solarui_home", {
        category = "none", event = "SolarUIHome", title = _("SolarUI home"), general = true,
    })
end

-- The file browser is being shown. After a book closes, SolarUI comes back
-- when it is the reader's home; at a fresh start it opens when it is the
-- chosen start screen.
function SolarUI:onShow()
    if self.ui.document then return end
    local App = require("solarui/app")
    local from_book = book_closed
    book_closed = false
    local first = not booted
    booted = true
    local LazyFM = require("solarui/lazyfm")
    LazyFM.arm(false)
    if first then
        require("ui/uimanager"):tickAfterNext(resumeJit)
        require("ui/uimanager"):scheduleIn(3, packStart)
    end
    self:comeBack(App, from_book, first)
    -- the browser left without its list is on the screen after all
    if not App.isOpen() then LazyFM.fill() end
end

-- Open or raise home over the file browser when it is where the reader wants to be.
function SolarUI:comeBack(App, from_book, first)
    -- (with its twin installed too, only the one in charge comes back or starts)
    if not require("solarui/twin").mine() then return end
    if from_book then
        if App.isOpen() or App.isHome() or SolarUI.isHome() then App.raise() end
    elseif first and SolarUI.isHome() then
        -- (a home that cannot be shown must not keep KOReader from starting)
        local ok, err = pcall(App.open)
        if not ok then
            require("logger").warn("SolarUI could not open:", err)
            pcall(App.close)
            require("ui/uimanager"):show(require("ui/widget/infomessage"):new({ text = _("Something went wrong; see crash.log") }))
        end
    end
end

-- The book is ready: hide SolarUI's window under it (without loading SolarUI
-- when it is unused).
function SolarUI:onReaderReady()
    require("ui/uimanager"):scheduleIn(3, packStart)   -- (a start straight into a book)
    local App = _G.package.loaded["solarui/app"]
    if App then App.bookOpened() end
end

-- A book was closed in the reader: its details changed, and the next file
-- browser shown is a return from it.
function SolarUI:onCloseDocument()
    book_closed = true
    local doc = self.ui and self.ui.document
    require("solarui/app").bookClosed(doc and doc.file)
end

-- KOReader changed a book's details or cover: what is kept of them is not used again.
function SolarUI:onInvalidateMetadataCache(file)
    if not file then return end
    require("solarui/data/books").forget(file)
    require("solarui/app").coverChanged(file)
end

-- Close SolarUI on Exit too, or a window is left and KOReader never quits.
function SolarUI:onExit()
    require("solarui/app").close(true)
    require("solarui/settings").flush()
end

-- Settings are written a moment after they change; KOReader says when the
-- moment must not wait (going to sleep, restarting).
function SolarUI:onFlushSettings()
    require("solarui/settings").flush()
end

function SolarUI:onSuspend()
    require("solarui/settings").flush()
end

-- Open SolarUI; from the reader, home shows at once and the book closes
-- just after.
function SolarUI:onSolarUIHome()
    require("logger").info("SolarUI: home action", self.ui.document and "from a book" or "from the file browser")
    local App = require("solarui/app")
    if self.ui.document then
        App.homeFromBook(self.ui)
    else
        App.open()
    end
    return true
end

-- KOReader's own Home action in the reader takes the same fast way when
-- SolarUI is the reader's home (plugins hear it before the reader does).
function SolarUI:onHome()
    if not self.ui.document then return false end
    if not require("solarui/twin").mine() then return false end
    local App = require("solarui/app")
    if not (App.isHome() or SolarUI.isHome()) then return false end
    App.homeFromBook(self.ui)
    return true
end

-- Menu entries in the file browser and the reader.
function SolarUI:addToMainMenu(menu_items)
    menu_items.solarui = {
        text = self.ui.document and _("SolarUI home") or _("SolarUI"),
        sorting_hint = "tools",
        callback = function() self:onSolarUIHome() end,
    }
    -- in a book, Ink Away's annotation mode is one tap away (when it is running)
    if self.ui.document and require("solarui/apps/addons").loadedIn(self.ui, require("solarui/apps/inkaway")) then
        menu_items.solarui_annotate = {
            text = _("Annotate this book"),
            sorting_hint = "tools",
            callback = function() self.ui:handleEvent(require("ui/event"):new("InkAwayAnnotate")) end,
        }
    end
end

return SolarUI
