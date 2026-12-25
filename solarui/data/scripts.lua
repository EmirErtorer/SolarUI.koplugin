-- The alphabets SolarUI's own keyboard can type besides the Latin one, and
-- which of them the reader wants: the language of KOReader and the keyboard
-- layouts switched on in KOReader's settings.

local Scripts = {}

-- Rows of keys, the way each language lays them out on a full keyboard (the
-- last row has Shift and Backspace beside it), and the text on the key that
-- switches to it.
Scripts.LAYERS = {
    ru = { label = "РУС", rows = { "йцукенгшщзхъ", "фывапролджэ", "ячсмитьбюё" } },
    uk = { label = "УКР", rows = { "йцукенгшщзхї", "фівапролджє", "ґячсмитьбюʼ" } },
    bg = { label = "БЪЛ", rows = { "явертъуиопю", "асдфгхйклшщ", "зьцжбнмчѝ" } },
    sr = { label = "СРП", rows = { "љњертзуиопш", "асдфгхјклчћ", "џцвбнмђж" } },
    el = { label = "ΕΛΛ", rows = { "άέήίόύώϊϋ", "ςερτυθιοπ", "ασδφγηξκλ", "ζχψωβνμ" } },
}

-- The alphabet of a KOReader language or layout name ("bg_BG"), or nil.
local function of(name)
    local id = type(name) == "string" and name:match("^%a+") or nil
    return id and Scripts.LAYERS[id] and id or nil
end

-- The alphabets to offer, the reader's own first.
function Scripts.wanted()
    local out, has = {}, {}
    local function add(name)
        local id = of(name)
        if id and not has[id] then has[id] = true; out[#out + 1] = id end
    end
    add(G_reader_settings:readSetting("keyboard_layout"))
    add(G_reader_settings:readSetting("language"))
    local on = G_reader_settings:readSetting("keyboard_layouts")
    for _i, name in ipairs(type(on) == "table" and on or {}) do add(name) end
    return out
end

-- The letters a keyboard opens with: those of KOReader's keyboard, which
-- follow its language until a layout is chosen.
function Scripts.first()
    return of(G_reader_settings:readSetting("keyboard_layout") or G_reader_settings:readSetting("language")) or "abc"
end

return Scripts
