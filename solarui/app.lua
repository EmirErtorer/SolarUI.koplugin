-- SolarUI's controller: opens, raises and closes the window, keeps the stack
-- of screens, rebuilds the current one when its data changes, shows dialogs
-- and toasts, ticks the clock, and hands books to the reader and back.

local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Ahead = require("solarui/ui/ahead")
local Books = require("solarui/data/books")
local Covers = require("solarui/data/covers")
local Extraction = require("solarui/data/extraction")
local Cutout = require("solarui/gfx/cutout")
local Finished = require("solarui/data/finished")
local Host = require("solarui/host")
local Indexer = require("solarui/data/indexer")
local Library = require("solarui/data/library")
local Memory = require("solarui/gfx/memory")
local Perf = require("solarui/perf")
local Settings = require("solarui/settings")
local Stats = require("solarui/data/stats")
local Theme = require("solarui/theme")
local Warm = require("solarui/ui/warm")
local Dialog = require("solarui/ui/dialog")
local TextInput = require("solarui/ui/textinput")
local Clip = require("solarui/ui/clip")
local StatusBar = require("solarui/ui/statusbar")
local _ = require("solarui/gettext")

local Screen = Device.screen

local App = {}

-- The sections in the tab bar, in order.
App.TABS = {
    { id = "home", label = _("Home"), icon = "home" },
    { id = "library", label = _("Library"), icon = "library" },
    { id = "collections", label = _("Collections"), icon = "collections" },
    { id = "history", label = _("History"), icon = "history" },
    { id = "settings", label = _("Settings"), icon = "settings" },
}

local host        -- the window, kept while SolarUI is home (also under the reader)
local stack = {}  -- screen instances, the current one last
local views = 0   -- screens shown since the last full refresh
local prepainted = false   -- home shown before the book it left closed
local prewarmed = false    -- the reader's code is loaded
local closed_book          -- a book just closed whose sidecar is looked at once it is written
local rescan = false       -- look through the library again (SolarUI was opened anew)
local listening = false   -- is App watching for books read in the background?
local update_started = false  -- the daily update check was set off this session
local clock_timer
local built_day            -- the day the screen was built on
local toast_timer

-- Is the window on the screen stack?
function App.isOpen()
    return host ~= nil and UIManager:isWidgetShown(host)
end

-- Is SolarUI's window the top one (nothing over it)?
local function onTop()
    local top = UIManager:getTopmostVisibleWidget()
    return host ~= nil and top == host
end

-- Get the next page of covers ready while the screen is just being looked at.
local function getAhead()
    Ahead.start(host.root, function() return onTop() and host.overlay == nil end)
end
App.onTop = onTop

-- Make a screen instance from its module.
local function make(id, params)
    local Screen_ = require("solarui/screens/" .. id)
    local s = Screen_:new(params or {})
    s.id = id
    return s
end

-- The screen being shown.
function App.current()
    return stack[#stack]
end

-- Build the current screen's elements into the window.
local function build()
    local s = App.current()
    if not (host and s) then return end
    built_day = os.date("%j")
    Ahead.stop()
    Perf.measure("build", function()
        local ctx = { w = Screen:getWidth(), h = Screen:getHeight() }
        -- a screen that can say what its picture depends on is not built again while that is the same
        local key = s.cacheKey and s:cacheKey(ctx)
        if key and s.built_key == key and s.built then
            host:setRoot(s.built)
        else
            local root = s:build(ctx)
            s.built, s.built_key = (key and root or nil), key
            host:setRoot(root)
        end
    end)
    getAhead()
end

-- Refresh kind for a new screen: a full flash every few screens clears
-- ghosting; more often on a dark screen, where e-ink ghosts the most.
local function viewRefresh()
    views = views + 1
    local every = Theme.isDark() and Settings.get("dark_full_refresh_every", 2) or Settings.get("full_refresh_every", 6)
    if every > 0 and views >= every then
        views = 0
        return "full"
    end
    return "ui"
end

-- Show the current screen: build it and repaint everything. Touches still
-- waiting from the screen before it are dropped.
function App.render(refresh)
    if not host then return end
    build()
    host.fresh = true
    host:markRepainted()
    UIManager:setDirty(host, refresh or viewRefresh())
end

-- The scene on the screen (the part of the window that is composed as a poster), or nil.
local function sceneOf(node)
    if type(node) ~= "table" then return nil end
    if node.items and node.children and node.slot then return node end
    for _i, c in ipairs(node.children or {}) do
        local s = sceneOf(c)
        if s then return s end
    end
    return sceneOf(node.child)
end

-- Rebuild the current screen and refresh only what changed in its scene (and
-- the dialog's box, if one is up), instead of the whole panel. The whole
-- screen when what changed cannot be told.
function App.updateChanged()
    if not host then return end
    local old = sceneOf(host.root)
    local before = old and old:snapshot()
    build()
    host:markRepainted()
    local scene = sceneOf(host.root)
    local region
    if before and scene then
        local margin = Theme.px(40)   -- (a plant leans out of its box)
        region = require("solarui/ui/scene").changed(before, scene:snapshot(), margin)
        if region == false then region = Geom:new({ x = 0, y = 0, w = 1, h = 1 })
        elseif region then
            region = Geom:new(region)
            local o = host.overlay
            if o then region = region:combine(host:overlayBox()) end
        end
    end
    UIManager:setDirty(host, "ui", region or host.dimen)
end

-- Rebuild the current screen but refresh only `region` (a Geom). Without
-- one, the whole screen, or only what is above a docked keyboard.
function App.update(region)
    if not host then return end
    build()
    host:markRepainted()
    local o = host.overlay
    if not region and o and o.dock == "bottom" and o.h then
        region = Geom:new({ x = 0, y = 0, w = host.dimen.w, h = host.dimen.h - o.h })
    end
    UIManager:setDirty(host, "ui", region or host.dimen)
end

-- Repaint one element in place after changing it (no rebuild).
function App.repaint(el, mode)
    if not (host and el.x) then return end
    -- ("ui", never "fast": the fast refresh shows only black and white, so the
    -- page's cream and greys came out as a white box round what changed)
    Clip.refresh(host, mode or "ui", Host.box(el))
end

-- Move an element `dx`, `dy` pixels (it must have been painted) and repaint the
-- place it left and the place it went to, and nothing else.
function App.repaintMoved(el, dx, dy, mode)
    if not (host and el.x) then return end
    local old = Host.box(el)
    el.sx, el.sy = el.sx + dx, el.sy + dy
    local new = Geom:new({ x = old.x + dx, y = old.y + dy, w = old.w, h = old.h })
    Clip.refresh(host, mode or "ui", old:combine(new))
end

-- Show the clock change once a minute while SolarUI is on top, and the whole
-- screen again on a new day (what is read today and the garden's day changed).
local function scheduleClock()
    if clock_timer then UIManager:unschedule(clock_timer) end
    clock_timer = function()
        clock_timer = nil
        if not host then return end
        local s = App.current()
        if onTop() and s and built_day ~= os.date("%j") then
            App.update()
        elseif onTop() and s and s.clock and StatusBar.tick(s.clock) then
            App.repaint(s.clock)
        end
        scheduleClock()
    end
    UIManager:scheduleIn(60 - os.date("*t").sec + 0.2, clock_timer)
end

-- Wire the window's callbacks to the app.
local function newHost()
    local h = Host:new({})
    h.on_swipe = function(dir, pos) App.swipe(dir, pos) end
    h.on_back = function() App.back() end
    h.on_page = function(delta) App.page(delta) end
    h.on_outside = function() App.closeDialog() end
    h.on_resize = function() build() end
    h.on_error = function() App.toast(_("Something went wrong; see crash.log")) end
    return h
end

-- Is SolarUI the reader's home right now? Opening it makes it so, leaving for
-- KOReader's file browser stops it; saved, so a closed book (even after a
-- restart) goes back to where the reader chose to be.
function App.isHome()
    return Settings.get("home_active", false)
end

-- Make SolarUI the place closed books return to, or stop that.
function App.setHome(on)
    if App.isHome() ~= on then Settings.save("home_active", on) end
end

-- The book closed last goes on the record of finished books if it is done.
-- (Not at the moment it closes: KOReader writes its sidecar just after.)
local function noteClosed()
    if not closed_book then return end
    local path, before = closed_book, Finished.revision
    closed_book = nil
    local ok, err = pcall(function() Finished.note(path); Finished.save() end)
    if not ok then require("logger").warn("SolarUI finished books:", err) end
    return Finished.revision ~= before
end

-- The same a moment later, when its sidecar is written; the numbers on the screen follow.
local function noteLater(path)
    noteClosed()   -- (another one still waiting)
    closed_book = path
    UIManager:nextTick(function()
        if noteClosed() and onTop() then App.update() end
    end)
end

-- Open SolarUI at a screen (home by default), on top of everything.
function App.open(id, params)
    App.setHome(true)
    if not host then
        noteClosed()
        rescan = true
        host = newHost()
        stack = { make(id or "home", params) }
        build()
        UIManager:show(host, "ui")
        host:markRepainted()
        scheduleClock()
        App.afterShow()
    else
        stack = { make(id or "home", params) }
        App.raise()
    end
end

-- A book is open over the window: hide it, so a book reload cannot flash
-- home, and let go of the artwork while it is read.
function App.bookOpened()
    if not host then return end
    host:setHidden(true)
    Memory.restLater(function() return host == nil or host.invisible end)
end

-- Show the hidden window again if no book or file browser follows a closed book.
local function revealIfLeft()
    UIManager:scheduleIn(1, function()
        if not (host and host.invisible and UIManager:isWidgetShown(host)) then return end
        if require("apps/reader/readerui").instance then return end
        if require("apps/filemanager/filemanager").instance then return end
        local ws = UIManager._window_stack
        if ws[#ws].widget ~= host then return revealIfLeft() end
        App.raise()
    end)
end

-- Bring the window back to the top with fresh data (after a book closes).
function App.raise()
    if not host then return App.open() end
    noteClosed()
    host:setHidden(false)
    if prepainted then
        -- home was painted before the book closed: put it back on top of the
        -- file browser KOReader just built, without painting it again
        prepainted = false
        local ws = UIManager._window_stack
        for i, entry in ipairs(ws) do
            if entry.widget == host then
                if i ~= #ws then table.insert(ws, table.remove(ws, i)) end
                break
            end
        end
        local s = App.current()
        if s and s.onBookClosed then s:onBookClosed() end
        scheduleClock()
        App.afterShow()
        return
    end
    if not UIManager:isWidgetShown(host) then
        UIManager:show(host, "ui")
    else
        local ws = UIManager._window_stack
        for i, entry in ipairs(ws) do
            if entry.widget == host then
                if i ~= #ws then table.insert(ws, table.remove(ws, i)) end
                break
            end
        end
    end
    local s = App.current()
    if s and s.onRaise then s:onRaise() end
    App.render("ui")
    scheduleClock()
    App.afterShow()
end

-- Close the book for real and let KOReader rebuild its file browser under
-- home, which stays on top and is not painted again. Touches made while that
-- blocks are not meant for home, so they are dropped.
function App.realClose(ui, file)
    prepainted = true
    ui:onClose(false)
    ui:showFileManager(file)
    -- the file browser turned the screen back upright (a book read sideways):
    -- home was painted in the old shape, so lay it out and paint it again
    if host and (host.laid_w ~= Screen:getWidth() or host.laid_h ~= Screen:getHeight()) then
        prepainted = false
        App.raise()
    end
    local ok, now = pcall(function() return require("ui/time").now() end)
    if ok and host then host.ignore_before = now end
end

-- Leave the open book for home at once: home is painted first, with the
-- progress the book has now, and the files are written after. Then KOReader closes the book and rebuilds its file browser under
-- home (without a full-screen flash), so going home takes one paint; with
-- parking on, the book is only put away and stays open until it is needed.
function App.homeFromBook(ui)
    -- (newer KOReader only: 2026.07.1 does not have it)
    if UIManager.setSuspendRepaints then UIManager:setSuspendRepaints(false) end
    -- a window just shown over the book (an image viewer) is painted before home covers
    -- it: its waiting refresh asks for a place it only has once painted
    if #(UIManager._refresh_func_stack or {}) > 0 then UIManager:forceRePaint() end
    local file = ui.document and ui.document.file
    local Park = require("solarui/park")
    ui:handleEvent(Event:new("SaveSettings"))   -- (the book's settings take its progress, in memory)
    local parked = Park.park(ui)
    App.bookClosed(file, ui.doc_settings)
    App.setHome(true)
    App.raise()
    UIManager:forceRePaint()
    if parked then
        -- home is up: now the files are written, as KOReader does it (see ReaderUI:saveSettings, whose event was sent above)
        local DocSettings = require("docsettings")
        if DocSettings.saveSettingsArcFile then DocSettings.saveSettingsArcFile(ui.doc_settings, nil, true) end
        ui.doc_settings:flush()
        G_reader_settings:flush()
        if file then noteLater(file) end
        return
    end
    prepainted = true
    UIManager:nextTick(function() App.realClose(ui, file) end)
end

-- Load the reader's code once, while home sits idle, so even the first book
-- of a session only pays for opening the book itself.
local function prewarm()
    if prewarmed then return end
    prewarmed = true
    UIManager:scheduleIn(3, function()
        if not onTop() then return end
        pcall(function()
            require("apps/reader/readerui")
            local CreDocument = require("document/credocument")
            if CreDocument.engineInit then CreDocument:engineInit() end
        end)
    end)
end

-- Get the first page of the library ready while home sits idle, so opening it
-- copies covers instead of making them; then the garden.
local LIBRARY_MODULES = { "solarui/data/libgroups", "solarui/ui/booktile", "solarui/ui/grid", "solarui/ui/listrow", "solarui/ui/pager",
    "solarui/screens/frame", "solarui/screens/libmenu", "solarui/screens/library" }
function App.warmLibrary(done)
    local function atHome() return onTop() and App.current().id == "home" end
    Warm.run(Warm.screen(LIBRARY_MODULES, function()
        local w, h = Screen:getWidth(), Screen:getHeight()
        local root = make("library"):build({ w = w, h = h })
        root:layout(w, h)
        return root
    end), atHome, done, done)
end

-- Draw the garden's backdrop while home sits idle, a drawing at a time, so
-- opening the garden is a copy. It waits while anything else is on the screen.
local warming = false
function App.warmGarden()
    if warming then return end
    local Scene = require("solarui/ui/scene")
    local ok, scene, root = pcall(function()
        return require("solarui/screens/garden").warmScene({ w = Screen:getWidth(), h = Screen:getHeight() })
    end)
    if not ok or not scene then return end
    warming = true
    local Art = require("solarui/gfx/art")
    local jobs = {}
    if not scene:ready(Screen.bb:getType()) then
        for _i, it in ipairs(Art.pending(scene.items)) do jobs[#jobs + 1] = function() Art.draw_piece(it) end end
    end
    for _i, job in ipairs(Scene.spriteJobs(root)) do jobs[#jobs + 1] = job end
    jobs[#jobs + 1] = function()
        scene:prepare(Screen.bb:getType())
        Art.dropPieces()
    end
    Warm.run(jobs, onTop, function() warming = false end, function()
        -- a book or a dialog is over home: try again in a while
        warming = false
        UIManager:scheduleIn(20, function() App.warmGarden() end)
    end)
end

-- The companion has noticed the reading done since SolarUI was last open (a
-- finished book, a streak, a memory): say so on whatever screen is showing
-- (the home screen tells it itself).
function App.companionNews()
    local Pet = require("solarui/garden/pet")
    if not (App.isOpen() and Pet.get()) then return end
    local before = Pet.waiting()
    Pet.refresh(require("solarui/garden/voice").beats(Pet.get().id))
    if Pet.waiting() <= before then return end
    local s = App.current()
    if s and s.id ~= "home" then
        App.toast(string.format(_("%s has something to tell you."), require("solarui/garden/state").name(Pet.get().id)))
    end
    App.update()
end

-- Bring the library's index and the record of finished books up to date, a
-- little at a time while home sits idle.
function App.indexLibrary(again)
    rescan = rescan or again == true
    if not (rescan or Library.stale() or Indexer.pending()) then return end
    rescan = false
    Indexer.start({
        state = function()
            if not App.isOpen() or host.invisible then return nil end
            return onTop() and "idle" or "busy"
        end,
        on_indexed = function()
            local s = App.current()
            if s and s.onIndexed then s:onIndexed() end
        end,
        on_done = function(changed) if changed and App.isOpen() then App.update() end end,
    })
end

-- Work done once the screen is up, so it never delays the first paint.
local WARM_S = 0.4   -- seconds before the library is got ready
function App.afterShow()
    prewarm()
    App.indexLibrary()
    UIManager:scheduleIn(1, function() App.companionNews() end)
    UIManager:scheduleIn(WARM_S, function()
        App.warmLibrary(function()
            UIManager:scheduleIn(2, function() if onTop() then App.warmGarden() end end)
        end)
    end)
    if not update_started then
        -- once a session: tidy up after an update, and the daily check
        update_started = true
        UIManager:scheduleIn(2, function()
            local Updater = require("solarui/update/updater")
            Updater.cleanup()
            Updater.autoCheck(function() if App.isOpen() then App.update() end end)
        end)
    end
    UIManager:nextTick(function()
        if not listening then
            listening = true
            Extraction.listen(function(paths)
                for _i, p in ipairs(paths) do App.coverChanged(p) end
                if not App.isOpen() then return end
                -- (books of the next page only: what is on the screen stays as it is)
                if Ahead.only(paths) then getAhead()
                elseif App.current().id == "home" and Warm.only(paths) then App.warmLibrary()
                else App.update() end
            end)
        end
    end)
end

-- The cover of a book is another one: nothing drawn from it is used again.
function App.coverChanged(path)
    Covers.forget(path)
    Cutout.forget(path)
end

-- Close SolarUI and show what is under it (the file browser, which makes its
-- list now if home kept it waiting); `quitting` when KOReader is exiting.
function App.close(quitting)
    if not host then return end
    if clock_timer then UIManager:unschedule(clock_timer); clock_timer = nil end
    Ahead.stop()
    if not quitting then require("solarui/lazyfm").fill() end
    UIManager:close(host, "ui")
    host, stack = nil, {}
    Covers.forget()
    Memory.release()
end

-- Go to a section of the tab bar (its screen sits right above home).
function App.go(id, params)
    if id == "home" then stack = { stack[1].id == "home" and stack[1] or make("home") }
    else stack = { stack[1].id == "home" and stack[1] or make("home"), make(id, params) } end
    App.render()
end

-- Open a screen on top of the current one.
function App.push(id, params)
    stack[#stack + 1] = make(id, params)
    App.render()
end

-- Leave the current screen for the one under it (whatever it shows inside).
function App.pop()
    if #stack > 1 then
        stack[#stack] = nil
        local s = App.current()
        if s.onRaise then s:onRaise() end
        App.render()
    end
end

-- Back one screen; at home nothing happens.
function App.back()
    if host and host.overlay then
        if host.overlay.on_back and host.overlay.on_back() then return end
        return App.closeDialog()
    end
    local cur = App.current()
    if cur and cur:onBack() then return end
    App.pop()
end

-- The page turn keys: page the open dialog, else the screen. True when used.
function App.page(delta)
    if host and host.overlay then
        local o = host.overlay
        return o.on_page ~= nil and o.on_page(delta) == true
    end
    local s = App.current()
    return (s and s.onSwipe and s:onSwipe(delta > 0 and "west" or "east")) == true
end

-- Swipes: down from the top edge opens KOReader's menu, a paging screen
-- pages left and right. Returns true when the swipe was used.
function App.swipe(dir, pos)
    if dir == "south" and pos.y < Screen:getHeight() / 8 then
        App.koreaderMenu()
        return true
    end
    local s = App.current()
    return (s and s.onSwipe and s:onSwipe(dir)) == true
end

-- Show a dialog built by builder(close, screen_w) over the screen.
function App.dialog(builder)
    if not host then return end
    local before = host:floatingBox()
    host.fresh = host.fresh or host.overlay == nil   -- (not for one drawn again: the keys of a keyboard are typed fast)
    host.overlay = builder(App.closeDialog, Screen:getWidth())
    host:layoutOverlays()
    host:markRepainted()
    -- paint and refresh only what the old and new dialog cover
    Clip.refresh(host, "ui", host:floatingBox(before), before == nil)
end

-- The dialog showing, or nil.
function App.overlay()
    return host and host.overlay
end

-- Close the dialog and repaint what it covered (the dialog's `on_closed`, when
-- it has one, runs after).
function App.closeDialog()
    if not (host and host.overlay) then return end
    local box, closed = host:floatingBox(), host.overlay
    host.overlay = nil
    host.fresh = true
    host:markRepainted()
    Clip.refresh(host, "ui", host:floatingBox(box))
    if closed.on_closed then closed.on_closed() end
end

-- Ask before doing something (see Dialog.confirm for the fields).
function App.confirm(o)
    App.dialog(function(close, w) return Dialog.confirm(o, close, w) end)
end

-- Offer a set of actions as tiles (see Dialog.sheet).
function App.sheet(o)
    App.dialog(function(close, w) return Dialog.sheet(o, close, w) end)
end

-- Let the reader pick from options (see Dialog.choose).
function App.choose(o)
    o.show = function(page) o.page = page; App.choose(o) end
    App.dialog(function(close, w) return Dialog.choose(o, close, w, Screen:getHeight()) end)
end

-- A short notice near the bottom for two seconds.
function App.toast(text)
    if not host then return end
    local before = host:floatingBox()
    host.notice = Dialog.toast(text)
    host:layoutOverlays()
    Clip.refresh(host, "ui", host:floatingBox(before), before == nil)
    if toast_timer then UIManager:unschedule(toast_timer) end
    toast_timer = function()
        toast_timer = nil
        if host and host.notice then
            local box = host:floatingBox()
            host.notice = nil
            Clip.refresh(host, "ui", box)
        end
    end
    UIManager:scheduleIn(2, toast_timer)
end

-- Ask for a line of text with SolarUI's keyboard; on_done(text) on confirm.
-- opts: { placeholder, live = fn(text) called after every change, latin (open
-- with a to z whatever the reader's alphabet) }.
function App.input(title, value, on_done, ok_label, opts)
    opts = opts or {}
    local state = { text = value or "", layer = opts.latin and "abc" or require("solarui/data/scripts").first(), shift = false }
    local field
    local show
    -- The text changed: redraw the field alone, and tell a live caller once
    -- typing pauses (each update refreshes the screen above the keyboard).
    local live_task = function() if opts.live then opts.live(state.text) end end
    local function changed()
        App.repaint(field)
        if opts.live then
            UIManager:unschedule(live_task)
            UIManager:scheduleIn(0.4, live_task)
        end
    end
    show = function()
        App.dialog(function(close, screen_w)
            local panel
            panel, field = TextInput.build({
                title = title, placeholder = opts.placeholder, ok_label = ok_label, state = state, screen_w = screen_w,
                on_char = function(c)
                    state.text = state.text .. c
                    if state.shift == true or state.shift == "once" then state.shift = false; show() end
                    changed()
                end,
                on_back = function()
                    state.text = state.text:gsub("[%z\1-\127\194-\244][\128-\191]*$", "")
                    changed()
                end,
                on_enter = function() UIManager:unschedule(live_task); close(); on_done(state.text) end,
                on_cancel = function() UIManager:unschedule(live_task); close() end,
                on_collapse = function() state.collapsed = true; show() end,
                on_expand = function() state.collapsed = nil; show() end,
                on_layer = function(layer) state.layer, state.shift = layer, (state.shift == "lock" and "lock" or false); show() end,
                on_shift = function() state.shift = TextInput.nextShift(state.shift); show() end,
            })
            -- a tap beside the keyboard puts it away (the text stays); a tap beside the bare field leaves
            panel.on_outside = function()
                if state.collapsed then UIManager:unschedule(live_task); close() else state.collapsed = true; show() end
            end
            return panel
        end)
    end
    show()
end

-- KOReader opens a book a moment after it is asked to: until then the window
-- takes no touches, so a fast double tap opens the book once.
local function holdTouches()
    if not host then return end
    local h = host
    h.opening = true
    -- (KOReader's own step was scheduled before these two, and blocks until the book is up)
    UIManager:nextTick(function()
        UIManager:nextTick(function()
            h.opening = false
            h.fresh = true
        end)
    end)
end

-- Open a book in the reader; SolarUI stays underneath to come back to.
function App.openBook(path, after_open)
    if host and host.opening then return end
    if clock_timer then UIManager:unschedule(clock_timer); clock_timer = nil end
    local ReaderUI = require("apps/reader/readerui")
    local Park = require("solarui/park")
    -- the book put away under home: bring it back, nothing to load
    if Park.unpark(path, after_open) then
        App.bookOpened()   -- the book is over the window again, with no ReaderReady to say so
        return
    end
    Park.noteOpen()
    local Opening = require("solarui/opening")
    if host and Opening.wanted(path) then
        App.flash(Opening.card(path, Screen:getWidth()))
        Opening.silenced(path, function() ReaderUI:showReader(path, nil, nil, nil, after_open) end)
        -- the book did not open: the screen under the card is drawn again
        if not ReaderUI.instance then UIManager:setDirty(host, "ui") end
    else
        ReaderUI:showReader(path, nil, nil, nil, after_open)
    end
    holdTouches()
end

-- Paint a card over the current screen at once, then forget it without
-- painting: the card stays up until whatever opens next paints over it.
function App.flash(card)
    host.overlay = card
    host:layoutOverlays()
    host:markRepainted()
    Clip.refresh(host, "ui", host:overlayBox(), true)
    UIManager:forceRePaint()
    host.overlay = nil
end

-- A book was closed: what SolarUI knows about it is stale. `live`, the
-- settings of a book going under home, stand in for its sidecar, not written yet.
function App.bookClosed(path, live)
    if path then
        Books.forget(path, live)
        if Covers.missing(path) then App.coverChanged(path) end   -- (one may have been found since)
        if not live then noteLater(path) end
    end
    Stats.invalidate()
    if host and host.invisible then revealIfLeft() end
end

-- Open KOReader's drop-down menu (the file browser's) over home.
function App.koreaderMenu()
    require("solarui/park").finish()   -- the menu belongs to the file browser, which a parked book replaces
    local Menu = require("solarui/menu")
    -- in SolarUI's style unless the reader chose KOReader's own or its menu cannot be read
    if Settings.get("styled_menu", true) and Menu.available() then
        local ok, err = pcall(function() if not Menu.current() then Menu.open() end end)
        if ok then return end
        require("logger").warn("SolarUI menu:", err)
    end
    local fm_menu = Menu.fileManagerMenu()
    if fm_menu then fm_menu:onShowMenu() end
end

-- Leave SolarUI for the file browser (and stay there after reading).
function App.fileBrowser()
    require("solarui/park").finish()
    App.setHome(false)
    App.close()
end

-- The theme changed: everything is rebuilt in the new look.
Theme.onChange(function()
    if host then App.render("full") end
end)

return App
