-- The active look: colours by role, text faces, sizes and decorations, worked
-- out once from the chosen style, colour scheme and light or dark mode. Screens
-- and widgets ask for roles here and never hold a colour or size of their own.

local Device = require("device")
local Font = require("ui/font")
local Color = require("solarui/theme/color")
local Paths = require("solarui/paths")
local Registry = require("solarui/theme/registry")
local Settings = require("solarui/settings")

local Screen = Device.screen

local Theme = {}

Theme.MODES = { "light", "dark", "system" }

local current
local listeners = {}

-- "light", "dark" or "system".
function Theme.mode()
    local m = Settings.get("mode", "system")
    if m == "light" or m == "dark" then return m end
    return "system"
end

-- Is KOReader's night mode inverting the whole screen?
function Theme.nightMode()
    if Screen.night_mode ~= nil then return Screen.night_mode == true end
    return G_reader_settings and G_reader_settings:isTrue("night_mode") or false
end

-- Does the reader see a dark screen?
function Theme.isDark()
    local m = Theme.mode()
    if m == "system" then return Theme.nightMode() end
    return m == "dark"
end

-- Is the page being painted dark as the buffer sees it? Night mode inverts
-- the whole screen afterwards, so then the colours go in inverted and a
-- dark look is painted light.
function Theme.paintsDark()
    return Theme.isDark() ~= Theme.nightMode()
end

-- Scale a size in base pixels to the screen.
function Theme.px(n)
    return Screen:scaleBySize(n)
end

-- The colour roles of living things, which keep their real colours.
Theme.NATURAL_ROLES = { "ink", "muted", "line", "leaf", "stem", "gold", "pale", "bloom", "bloom2", "sky", "sage", "glass", "cream", "violet", "lilac" }

-- Is everything drawn in black and white (for greyscale screens, less ghosting)?
function Theme.mono()
    return Settings.get("mono", false)
end

-- With black and white on, does the garden keep its colours?
function Theme.gardenColour()
    return Settings.get("mono_garden_colour", true)
end

-- The roles drawn in the ink in black and white; every other role takes the page's colour,
-- so the page is plain and drawings become ink outlines on the page.
local INK_ROLES = { ink = true, muted = true, line = true, accent = true, accent2 = true }

-- `seen` (role -> rgb) turned to black and white for a light or dark page.
local function monochrome(seen, dark)
    local ink, page = dark and { 255, 255, 255 } or { 0, 0, 0 }, dark and { 0, 0, 0 } or { 255, 255, 255 }
    local out = {}
    for role in pairs(seen) do out[role] = INK_ROLES[role] and ink or page end
    return out
end

-- Work out every role, size and face for the current settings.
local function resolve()
    local style = Registry.style(Settings.get("style", Registry.STYLES[1]))
    local scheme = Registry.scheme(Settings.get("scheme", Registry.SCHEMES[1]))
    local mode = Theme.isDark() and "dark" or "light"
    local night = Theme.nightMode()
    local colour = Screen:isColorEnabled() and true or false

    -- the colours as the reader sees them (a role the scheme leaves out is the
    -- first scheme's), so contrast is judged on what is seen
    local seen = {}
    for role, hex in pairs(Registry.scheme(Registry.SCHEMES[1])[mode]) do seen[role] = Color.parse(hex) end
    for role, hex in pairs(scheme[mode]) do seen[role] = Color.parse(hex) end
    for role, rgb in pairs(seen) do
        if not colour then
            local g = Color.grey(rgb)
            seen[role] = { g, g, g }
        end
    end
    -- black and white: the colours kept for the garden, then every role made ink or page
    local mono = Theme.mono()
    local colour_seen
    if mono then
        colour_seen = seen
        seen = monochrome(seen, mode == "dark")
    end
    seen.on_accent = Color.readableOn(seen.accent, seen.bg, seen.ink, { 0, 0, 0 }, { 255, 255, 255 })
    seen.on_accent2 = Color.readableOn(seen.accent2, seen.bg, seen.ink, { 0, 0, 0 }, { 255, 255, 255 })
    seen.on_ink = seen.bg

    -- what goes into the buffer: night mode inverts the screen afterwards, so
    -- the colours are painted inverted and come out as chosen
    local c, painted = {}, {}
    for role, rgb in pairs(seen) do
        local p = night and { 255 - rgb[1], 255 - rgb[2], 255 - rgb[3] } or rgb
        painted[role] = p
        c[role] = Color.toScreen(p, colour)
    end

    -- the plants' and animals' own colours: the same whatever the scheme, painted the way the screen needs
    local function inverted(rgb) return night and { 255 - rgb[1], 255 - rgb[2], 255 - rgb[3] } or rgb end
    local natural = {}
    local garden_light = Registry.scheme(Registry.SCHEMES[1]).light
    for _i, role in ipairs(Theme.NATURAL_ROLES) do
        local rgb = Color.parse(garden_light[role])
        if not colour then local g = Color.grey(rgb); rgb = { g, g, g } end
        natural[role] = inverted(rgb)
    end
    -- in black and white, the colours the garden keeps (when it does), and the living things in ink too
    local colour_painted, colour_natural
    if mono then
        colour_painted, colour_natural = {}, natural
        for role, rgb in pairs(colour_seen) do colour_painted[role] = inverted(rgb) end
        natural = {}
        for role, rgb in pairs(monochrome(colour_natural, mode == "dark")) do natural[role] = inverted(rgb) end
    end

    local size = {}
    for k, v in pairs(style.size) do size[k] = Screen:scaleBySize(v) end
    local space = {}
    for k, v in pairs(style.space) do space[k] = Screen:scaleBySize(v) end

    current = {
        night = night,
        style = style,
        scheme = scheme,
        colour = colour,
        c = c,
        rgb = seen,
        painted = painted,
        natural = natural,
        mono = mono,
        colour_painted = colour_painted,
        colour_natural = colour_natural,
        size = size,
        space = space,
        decor = style.decor,
        faces = {},
        version = (current and current.version or 0) + 1,
    }
end

-- The resolved theme: { c, rgb, painted, size, space, decor, style, scheme, version }.
function Theme.get()
    if not current then resolve() end
    return current
end

-- The look as one text (colours, sizes, letters): the same text means
-- pictures painted in it look the same.
function Theme.signature()
    local t = Theme.get()
    if not t.signature then
        local roles = {}
        for role in pairs(t.painted) do roles[#roles + 1] = role end
        table.sort(roles)
        local parts = { t.style.id or "", tostring(t.colour), tostring(t.night), tostring(t.mono), t.size.stroke,
            Settings.get("fontset", Registry.fontSets()[1].id), tostring(Settings.get("text_scale", 1)), Screen:scaleBySize(1000), Screen:getWidth(), Screen:getHeight() }
        for _i, role in ipairs(roles) do parts[#parts + 1] = table.concat(t.painted[role], ",") end
        t.signature = table.concat(parts, "|")
    end
    return t.signature
end

-- The screen colour for a role ("ink", "accent"...); a colour passes through.
function Theme.color(role)
    if type(role) ~= "string" then return role end
    local t = Theme.get()
    return t.c[role] or t.c.ink
end

-- A role's colour as "#rrggbb", as it must be painted (for drawing artwork);
-- with `natural`, a living thing's real colour in place of the scheme's.
function Theme.hex(role, natural, colour)
    local t = Theme.get()
    -- (`colour`: in black and white, the colour the garden keeps)
    if colour and t.mono then
        return Color.hex((natural and t.colour_natural[role]) or t.colour_painted[role] or t.colour_painted.ink)
    end
    return Color.hex((natural and t.natural[role]) or t.painted[role] or t.painted.ink)
end

-- A font set's file as Font:getFace wants it: KOReader's own faces by name,
-- device and plugin fonts by a path from KOReader's fonts folder.
local function fontPath(file)
    local builtin = file:match("^koreader:(.+)$")
    if builtin then return builtin end
    if file:find("/", 1, true) then return Paths.fontRelative(file) end
    return Paths.fromFonts("fonts/" .. file)
end

-- The face for a kind of text in a font set (the chosen one by default):
-- { face, tracking, caps, height, ascent }. Cached per set and kind.
function Theme.text(kind, set_id)
    local t = Theme.get()
    set_id = set_id or Settings.get("fontset", Registry.fontSets()[1].id)
    local key = set_id .. "|" .. kind
    local f = t.faces[key]
    if f then return f end
    local set = Registry.fontSet(set_id)
    local spec = t.style.text[kind] or t.style.text.body
    local role = spec[1]
    local own = set[role .. "_scale"] or set.scale or 1
    -- (a narrow screen with many pixels to the inch, a phone, would show text too large for the room the
    -- layout gives it: text then shrinks with the screen's width in base pixels)
    local short = math.min(Screen:getWidth(), Screen:getHeight())
    local fit = math.max(0.6, math.min(1, short / Screen:scaleBySize(560)))
    local scale = own * Settings.get("text_scale", 1) * fit
    local size = math.floor(spec[2] * scale + 0.5)
    -- KOReader's own face if the file cannot be read, rather than no text
    local ok, face = pcall(function()
        return Font:getFace(fontPath(set[role] or (role == "clock" and set.display) or set.body), size)
    end)
    local height, ascent
    if ok and face then ok, height, ascent = pcall(function() return face.ftsize:getHeightAndAscender() end) end
    if not (ok and face and height) then
        -- a face that cannot be loaded or measured must never take KOReader down
        face = Font:getFace("cfont", size)
        height, ascent = face.ftsize:getHeightAndAscender()
    end
    f = {
        face = face,
        tracking = Screen:scaleBySize(t.style.tracking[kind] or 0),
        caps = t.style.caps[kind] or false,
        bold = spec.bold or false,   -- (drawn emboldened: the faces have no bold weight of their own)
        height = math.ceil(height),
        ascent = math.ceil(ascent),
    }
    t.faces[key] = f
    return f
end

-- Pick up a night mode switch made in KOReader since the look was worked out.
-- Elements read colours when they draw, so nothing needs rebuilding.
function Theme.sync()
    if current and current.night ~= Theme.nightMode() then resolve() end
end

-- Call fn() whenever the look changes.
function Theme.onChange(fn)
    listeners[#listeners + 1] = fn
end

-- Settings changed (or night mode, rotation, screen size): rebuild everything.
function Theme.refresh()
    resolve()
    for _i, fn in ipairs(listeners) do fn() end
end

-- Save a theme setting and apply it at once.
function Theme.set(key, value)
    Settings.save(key, value)
    Theme.refresh()
end

return Theme
