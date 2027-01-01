-- A book in a grid: its cover with a status badge, the title under it and a
-- thin progress line. Tap and hold actions come from the caller.

local Books = require("solarui/data/books")
local Cover = require("solarui/ui/cover")
local Label = require("solarui/ui/label")
local Layout = require("solarui/ui/layout")
local Progress = require("solarui/ui/progress")
local Theme = require("solarui/theme")
local _ = require("solarui/gettext")

local BookTile = {}

-- Build a tile w x h for `path`; o: { on_tap, on_hold, badge, badge_on (a
-- badge given replaces the status one, to mark a selection), ready (one a
-- screen opens with: its picture is kept on disk) }.
function BookTile.build(path, _w, h, o)
    local th = Theme.get()
    local badge, badge_on = Books.badge(path)
    if o.badge then badge, badge_on = o.badge, o.badge_on end
    local title_h = th.space.xs + Theme.text("small").height
    local bar_h = Theme.px(4)
    local cover_h = h - title_h - bar_h - th.space.xs
    return Layout.Column:new({ gap = th.space.xs, on_tap = o.on_tap, on_hold = o.on_hold, children = {
        Cover:new({ path = path, height = cover_h, badge = badge, badge_on = badge_on, ready = o.ready }),
        Label:new({ text = Books.info(path).title, kind = "small" }),
        Progress:new({ value = Books.state(path).percent, segments = 1, height = bar_h }),
    } })
end

-- The tile of a finished book `b` ({ title, author }) whose file was deleted:
-- a typeset cover, as there is no picture left.
function BookTile.gone(b, h, on_tap)
    local th = Theme.get()
    local title_h = th.space.xs + Theme.text("small").height
    local bar_h = Theme.px(4)
    return Layout.Column:new({ gap = th.space.xs, on_tap = on_tap, children = {
        Cover:new({ title = b.title or "", author = b.author, height = h - title_h - bar_h - th.space.xs, badge = _("Done") }),
        Label:new({ text = b.title or "", kind = "small" }),
        Progress:new({ value = 1, segments = 1, height = bar_h }),
    } })
end

-- Build a folder tile w x h: the cover of `first` (its first book, or nil
-- when it has none) stacked as a folder, `count` books inside. `ready`: see build.
function BookTile.folder(folder, _w, h, count, on_tap, first, ready)
    local th = Theme.get()
    local title_h = th.space.xs + Theme.text("small").height
    return Layout.Column:new({ gap = th.space.xs, on_tap = on_tap, children = {
        Cover:new({ path = first, title = not first and folder.name or nil, height = h - title_h - Theme.px(4) - th.space.xs,
            folder = true, stack = first ~= nil, count = count, ready = ready }),
        Label:new({ text = folder.name, kind = "small" }),
        Layout.Spacer:new({ height = Theme.px(4) }),
    } })
end

return BookTile
