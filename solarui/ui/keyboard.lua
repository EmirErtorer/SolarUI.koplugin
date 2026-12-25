-- The on-screen keyboard in the style: letters, numbers and accented letters
-- as three layers, one more for each other alphabet the reader uses
-- (data/scripts.lua), a shift key (one letter, or locked on a second tap) that
-- works on every letter, backspace, space and an
-- enter key. Keys report through the handlers given: on_char(c), on_back(),
-- on_enter().

local ArtView = require("solarui/ui/artview")
local Button = require("solarui/ui/button")
local Layout = require("solarui/ui/layout")
local Scripts = require("solarui/data/scripts")
local Theme = require("solarui/theme")
local Utf8Proc = require("ffi/utf8proc")
local _ = require("solarui/gettext")

local Keyboard = {}

-- The character rows of each layer.
local LAYERS = {
    abc = { "qwertyuiop", "asdfghjkl", "zxcvbnm" },
    num = { "1234567890", "-/:;()&@\"", ".,?!'#=+" },
    acc = { "áàâãäåæçéè", "êëíìîïñóòô", "õöøœúùûüýÿ", "ßğışąćęł", "ńśźż¿¡" },
}

-- The character rows of a layer (the plain letters' for one that is not known).
local function rowsOf(layer)
    return LAYERS[layer] or (Scripts.LAYERS[layer] or {}).rows or LAYERS.abc
end

-- The characters of a row as a list (they may be several bytes each).
local function chars(row)
    local out = {}
    for ch in row:gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = ch end
    return out
end

-- Rows of keys from descriptions, drawn as the style's keyboard. A key is
-- { label, icon, kind, variant, width, weight, on_tap, on_hold }: `width` is
-- fixed, otherwise it takes a share of the row by `weight` (1 by default).
-- o: { gap, key_h, pad }.
function Keyboard.grid(rows, o)
    local th = Theme.get()
    o = o or {}
    -- tall keys, easy to hit on a phone, but never more than the share of the screen four rows may take
    local key_h = o.key_h or math.min(Theme.px(62), math.floor(require("device").screen:getHeight() * .1))
    local gap = o.gap or Theme.px(6)
    local out = {}
    for _i, row in ipairs(rows) do
        local keys = {}
        for _j, k in ipairs(row) do
            keys[#keys + 1] = Button:new({
                corners = k.corners or "trbl",
                label = k.label, icon = k.icon, kind = k.kind, variant = k.variant or "soft", height = key_h,
                width = k.width, grow = not k.width and (k.weight or true) or nil,
                on_tap = k.on_tap, on_hold = k.on_hold, disabled = k.disabled,
            })
        end
        out[#out + 1] = Layout.Row:new({ gap = gap, children = keys })
    end
    return Layout.Column:new({ gap = gap, pad = o.pad or { th.space.s, th.space.s }, children = out })
end

-- Build the keyboard. o: { layer, shift (true or "once" for one letter,
-- "lock" until tapped again), enter_label, on_char, on_back, on_enter,
-- on_layer(layer), on_shift() }.
function Keyboard.build(o)
    local layer = (LAYERS[o.layer] or Scripts.LAYERS[o.layer]) and o.layer or "abc"
    local letters = rowsOf(layer)
    local edge_row = #letters        -- shift and backspace stand beside the last row
    local shifts = layer ~= "num"    -- (the numbers have no capitals)
    local edge = Theme.px(54)
    local rows = {}
    for i, row in ipairs(letters) do
        local keys = {}
        if i == edge_row and shifts then
            local locked = o.shift == "lock"
            keys[#keys + 1] = { label = locked and "\u{21E7}\u{21E7}" or "\u{21E7}", on_tap = o.on_shift, width = edge,
                variant = locked and "primary" or (o.shift and "chip_on" or "soft") }
        end
        for _i, ch in ipairs(chars(row)) do
            local shown = o.shift and Utf8Proc.uppercase_dumb(ch) or ch
            keys[#keys + 1] = { label = shown, kind = "body", variant = shown:match("^%d$") and "chip" or nil, on_tap = function() o.on_char(shown) end }
        end
        if i == edge_row then
            keys[#keys + 1] = { icon = "backspace", on_tap = o.on_back, width = edge, variant = "danger" }
        end
        rows[#rows + 1] = keys
    end
    local bottom = {}
    -- a key for every other layer, narrower when there are many
    local others = Scripts.wanted()
    local key_w = Theme.px(#others > 1 and 50 or 62)
    local function layerKey(id, label)
        bottom[#bottom + 1] = { label = label, on_tap = function() o.on_layer(id) end, width = key_w, variant = "seg", kind = #others > 1 and "micro" or nil }
    end
    if layer ~= "abc" then layerKey("abc", "abc") end
    for _i, id in ipairs(others) do
        if layer ~= id then layerKey(id, Scripts.LAYERS[id].label) end
    end
    if layer ~= "num" then layerKey("num", "?123") end
    if layer ~= "acc" then layerKey("acc", "\u{E1}\u{E3}\u{E7}") end
    bottom[#bottom + 1] = { label = _("space"), on_tap = function() o.on_char(" ") end, variant = "ghost", kind = "small" }
    bottom[#bottom + 1] = { label = o.enter_label or _("OK"), on_tap = o.on_enter, variant = "primary", width = Theme.px(#others > 1 and 90 or 110) }
    rows[#rows + 1] = bottom
    local keys = Keyboard.grid(rows)
    return Layout.Column:new({ children = { ArtView:new({ name = "page_rule", param = "search", height = Theme.px(18) }), keys } })
end

return Keyboard
