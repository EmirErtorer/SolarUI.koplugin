-- The artwork: plants drawn as SVG in the theme's colours at exactly the size
-- asked for, rasterised once and kept. A drawing is a function in
-- solarui/art/sprites.lua. Small ones that change (a flower that fills) are
-- kept as sprites and blended in on every paint; a whole backdrop of them is
-- composed once into a layer the size of the screen and then just copied.
-- A drawing may reach past the box it is given: it is rasterised with room
-- around it and trimmed to what was drawn, so its box never cuts it.
-- What was drawn is also kept on disk (gfx/picstore.lua), so a start or a
-- return from a book reads it back, and memory can be let go of meanwhile.

local Alpha = require("solarui/gfx/alpha")
local Blitbuffer = require("ffi/blitbuffer")
local RenderImage = require("ui/renderimage")
local Natural = require("solarui/art/natural")
local Paths = require("solarui/paths")
local PicStore = require("solarui/gfx/picstore")
local Svg = require("solarui/art/svg")
local Theme = require("solarui/theme")

local Art = {}

-- The colour roles a drawing may use.
local ROLES = { "ink", "bg", "muted", "line", "soft", "accent", "accent2", "on_accent",
    "leaf", "stem", "gold", "pale", "bloom", "bloom2", "sky", "sage", "glass", "cream", "violet", "lilac" }

local MAX_SPRITES = 160   -- (the garden alone has about forty, and home, library and history more)

-- The kinds of buffer KOReader can blend a colour sprite straight into.
local DIRECT = { [Blitbuffer.TYPE_BB8] = true, [Blitbuffer.TYPE_BBRGB16] = true, [Blitbuffer.TYPE_BBRGB32] = true }

local PIECE_BYTES = 24 * 1024 * 1024   -- what the drawings kept for backdrops may take
local GROUNDS = 1         -- base layers kept (each is a whole screen)

local drawings = PicStore.new("solarui-art", 400)        -- the drawings on disk
local backdrops = PicStore.new("solarui-backdrops", 12)  -- and the composed backdrops

local pieces = {}    -- key -> { bb, dx, dy, bytes } (drawings composed into backdrops, kept so one change redraws one drawing)
local piece_order = {}   -- their keys, oldest first
local piece_bytes = 0
local sprites = {}   -- key -> buffer (false when the drawing failed)
local order = {}     -- keys, oldest first
local layers = {}    -- slot -> { sig, w, h, type, bb }
local base_order = {}   -- the keys of the base layers kept, oldest first
local version        -- the theme version everything kept was drawn for
local palettes = {}  -- the roles as "#rrggbb" for that version, by kind: the scheme's, living things' real colours, and the garden's in black and white
local svg_file
local stamp          -- tells this version of the drawings from another one's
Art.slot = nil       -- the backdrop's name of the scene being painted: what its sprites belong to

-- Forget everything when the look changed since it was drawn.
local function sync()
    local v = Theme.get().version
    if v ~= version then
        Art.free()
        version = v
    end
end

-- A text that changes when the code of the drawings does, so none made by an
-- older version is taken from disk.
function Art.codeStamp()
    if stamp then return stamp end
    local lfs = require("libs/libkoreader-lfs")
    local n, size, newest = 0, 0, 0
    for _i, rel in ipairs({ "solarui/art", "solarui/gfx" }) do
        local dir = Paths.file(rel)
        local ok, iter, state = pcall(lfs.dir, dir)
        for name in ok and iter or function() end, state do
            local a = name:match("%.lua$") and lfs.attributes(dir .. "/" .. name)
            if a then n, size, newest = n + 1, size + a.size, math.max(newest, a.modification) end
        end
    end
    stamp = table.concat({ n, size, newest }, ":")
    return stamp
end

-- The colours drawing `name` is drawn in: a living thing's own or the
-- scheme's, and in black and white the garden's colours for a drawing on the
-- garden (named "garden:<name>") while the garden keeps its colours.
local function palette(name)
    local natural = Natural.is(name)
    -- (Yüzsüz starts from her real colours even in black and white: see monochrome)
    local colour = (name:sub(1, 7) == "garden:" and Theme.gardenColour() or Natural.drawing(name) == "animal_yuzsuz") and Theme.mono()
    local key = (natural and "n" or "s") .. (colour and "c" or "")
    local p = palettes[key]
    if not p then
        p = {}
        local all = {}
        for i, role in ipairs(ROLES) do p[role] = Theme.hex(role, natural, colour); all[i] = p[role] end
        p.sig = table.concat(all)   -- (the colours as one text, to know a drawing on disk by)
        palettes[key] = p
    end
    return p
end

-- A drawing's SVG in black and white: every outline in ink, an ink-coloured
-- fill kept, every other fill (tints, fixed colours of sky and weather too)
-- the page; so a drawing is ink lines on the page, with no grey to ghost.
local function monochrome(svg, own)
    local ink, page = Theme.hex("ink"), Theme.hex("bg")
    if own then
        -- Yüzsüz is always herself: her dark fur black and her white fur white in either mode,
        -- by how light each of her colours is (as painted, so night mode turns it the right way)
        local night = Theme.get().night
        local black, white = night and "#FFFFFF" or "#000000", night and "#000000" or "#FFFFFF"
        svg = svg:gsub('stroke="#%x%x%x%x%x%x"', 'stroke="' .. ink .. '"')   -- (her outline shows on either page)
        return (svg:gsub('fill="#(%x%x)(%x%x)(%x%x)"', function(r, g, b)
            local lum = (0.299 * tonumber(r, 16) + 0.587 * tonumber(g, 16) + 0.114 * tonumber(b, 16)) / 255
            if night then lum = 1 - lum end
            return 'fill="' .. (lum < 0.5 and black or white) .. '"'
        end))
    end
    svg = svg:gsub('stroke="#%x%x%x%x%x%x"', 'stroke="' .. ink .. '"')
    return (svg:gsub('fill="(#%x%x%x%x%x%x)"', function(hex)
        return 'fill="' .. (hex:upper() == ink:upper() and ink or page) .. '"'
    end))
end

-- Is drawing `name` drawn in black and white now?
local function inMono(name)
    if not Theme.mono() then return false end
    return not (name:sub(1, 7) == "garden:" and Theme.gardenColour())
end

-- What a drawing on disk was made with: the colours, the page's light and the version.
local function lookOf(name)
    return table.concat({ palette(name).sig, inMono(name) and "m" or "", Theme.get().night and "n" or "", Art.codeStamp() }, "|")
end

-- The file a drawing is written to on its way to the renderer.
local function scratch()
    if not svg_file then svg_file = require("solarui/gfx/scratch").path() end
    return svg_file
end

-- How far a drawing may reach past its box on every side, in pixels at
-- `zoom` pixels a unit: plants lean out of the box they were composed in.
local function bleed(vw, vh, zoom)
    return math.ceil(math.max(12, math.min(80, math.min(vw, vh) * .4)) * zoom)
end

-- Rasterise drawing `name` for a w x h pixel box from a vw x vh canvas, with
-- room around the box for what reaches past it, trimmed to what was drawn.
-- Gives the picture, where its corner lies from the box's corner, and
-- whether it ran out of even that room; nil when there is no such drawing
-- or it fails.
-- `exact` (a backdrop that stays inside its box, the ground) is drawn at
-- exactly its size: no margin to rasterise and nothing to trim.
local function rasterise(name, w, h, vw, vh, param, exact)
    local draw = require("solarui/art/sprites")[Natural.drawing(name)]
    if not draw or w < 1 or h < 1 then return nil end
    local zoom = math.min(w / vw, h / vh)
    local pad = exact and 0 or bleed(vw, vh, zoom)
    local ox, oy = pad + (w - vw * zoom) / 2, pad + (h - vh * zoom) / 2
    local W, H = w + 2 * pad, h + 2 * pad
    local f = io.open(scratch(), "w")
    if not f then return nil end
    local body = draw(palette(name), vw, vh, param)
    if inMono(name) then body = monochrome(body, Natural.drawing(name) == "animal_yuzsuz") end
    f:write(Svg.document(W, H, string.format('<g transform="translate(%.2f %.2f) scale(%.4f)">%s</g>', ox, oy, zoom, body)))
    f:close()
    -- (a start pauses LuaJIT's compiler, see main.lua: working on a drawing's pixels needs it)
    if jit then jit.on() end
    local bb = RenderImage:renderSVGImageFile(scratch(), W, H, 1)
    if not bb then return nil end
    if exact then return bb, 0, 0, false end
    local full_w, full_h = bb:getWidth(), bb:getHeight()
    local x, y
    bb, x, y = Alpha.trim(bb)
    local cut = x == 0 or y == 0 or x + bb:getWidth() == full_w or y + bb:getHeight() == full_h
    return bb, x - pad, y - pad, cut
end

-- The same under its `key`, from disk when it was drawn before. What is new is
-- kept there; a picture about to be freed is given up with `release`.
local function render(key, name, w, h, vw, vh, param, exact)
    local look = lookOf(name)
    local bb, dx, dy, cut = drawings:load("", key, look)
    if bb then return bb, dx, dy, cut == 1 end
    bb, dx, dy, cut = rasterise(name, w, h, vw, vh, param, exact)
    if bb then drawings:keep("", key, look, bb, dx, dy, cut and 1 or 0) end
    return bb, dx, dy, cut
end
local function release(key, bb)
    drawings:drop(key)
    bb:free()
end

-- Blend a 32-bit picture with see-through parts into `bb` with its top-left
-- at (x, y).
function Art.blend(bb, s, x, y)
    local w, h = s:getWidth(), s:getHeight()
    if not DIRECT[bb:getType()] then
        -- blending straight into any other kind of buffer ends KOReader, so go through a copy
        local tmp = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
        tmp:blitFrom(bb, 0, 0, x, y, w, h)
        tmp:alphablitFrom(s, 0, 0, 0, 0, w, h)
        bb:blitFrom(tmp, x, y, 0, 0, w, h)
        tmp:free()
    else
        bb:alphablitFrom(s, x, y, 0, 0, w, h)
    end
end

-- The kept sprite of a drawing (see render), drawn on first use: the
-- picture, where its corner lies from the box's corner, and whether the
-- drawing ran off its canvas.
function Art.sprite(name, w, h, vw, vh, param)
    sync()
    local key = table.concat({ name, w, h, vw, vh, tostring(param) }, "|")
    local s = sprites[key]
    if s == nil then
        local pic, dx, dy, cut = render(key, name, w, h, vw, vh, param)
        s = pic and { bb = pic, dx = dx, dy = dy, cut = cut } or false
        sprites[key] = s
        order[#order + 1] = key
        if #order > MAX_SPRITES then
            local old = table.remove(order, 1)
            if sprites[old] then release(old, sprites[old].bb) end
            sprites[old] = nil
        end
    end
    if not s then return nil end
    s.slot = Art.slot or s.slot
    return s.bb, s.dx, s.dy, s.cut
end

-- Draw a kept sprite for the box with its top-left at (x, y).
function Art.draw(bb, name, x, y, w, h, vw, vh, param)
    local s, dx, dy = Art.sprite(name, w, h, vw, vh, param)
    if s then Art.blend(bb, s, x + dx, y + dy) end
end

-- The key of a backdrop item's drawing. (A base one is cut to its box, the others are not.)
local function pieceKey(it)
    return table.concat({ it.base and "base" or "piece", it[1], it[4], it[5], it[6], it[7], tostring(it[8]) }, "|")
end

-- Let go of the drawing under `key`.
local function dropPiece(key)
    local p = pieces[key]
    if p then release(key, p.bb); piece_bytes = piece_bytes - p.bytes end
    pieces[key] = nil
end

-- The drawing of a backdrop item, from the pieces kept or drawn now and kept:
-- the picture and where its corner lies from the box's corner. Where the item
-- sits on the screen is not part of what is kept, so moving it costs nothing.
local function piece(it)
    local key = pieceKey(it)
    local p = pieces[key]
    if p == nil then
        local bb, dx, dy = render(key, it[1], it[4], it[5], it[6], it[7], it[8], it.base)
        p = bb and { bb = bb, dx = dx, dy = dy, bytes = bb:getWidth() * bb:getHeight() * 4 } or false
        pieces[key] = p
        piece_order[#piece_order + 1] = key
        piece_bytes = piece_bytes + (p and p.bytes or 0)
        -- the oldest go first, but never the one just drawn
        while piece_bytes > PIECE_BYTES and #piece_order > 1 do
            dropPiece(table.remove(piece_order, 1))
        end
    end
    return p
end

-- Compose `items` over the page colour (or over a copy of `under`, a canvas
-- already composed) into a new RGB32 canvas w x h.
local function compose(w, h, items, under)
    local th = Theme.get()
    local function rgb(role)
        local p = th.painted[role]
        return Blitbuffer.ColorRGB32(p[1], p[2], p[3], 0xFF)
    end
    local canvas = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
    if under then canvas:blitFrom(under, 0, 0, 0, 0, w, h) else canvas:paintRectRGB32(0, 0, w, h, rgb("bg")) end
    for _i, it in ipairs(items) do
        if it.frame then
            local i, t, c = it.frame, it.t, rgb("ink")
            canvas:paintRectRGB32(i, i, w - 2 * i, t, c)
            canvas:paintRectRGB32(i, h - i - t, w - 2 * i, t, c)
            canvas:paintRectRGB32(i, i, t, h - 2 * i, c)
            canvas:paintRectRGB32(w - i - t, i, t, h - 2 * i, c)
        else
            local p = piece(it)
            if p then canvas:alphablitFrom(p.bb, it[2] + p.dx, it[3] + p.dy, 0, 0, p.bb:getWidth(), p.bb:getHeight()) end
        end
    end
    return canvas
end

-- The base layer made of `items` (the garden's ground), composed once. The
-- drawings in it are let go of then: the layer holds all there is to see of them.
local function ground(w, h, items)
    local keys = {}
    for i, it in ipairs(items) do keys[i] = it.key end
    local key = "base|" .. table.concat(keys, ";") .. "@" .. w .. "x" .. h
    local l = layers[key]
    if not l then
        l = { bb = compose(w, h, items) }
        layers[key] = l
        for _i, it in ipairs(items) do dropPiece(pieceKey(it)) end
        -- grounds of old looks go (the weather, season or hour changed)
        base_order[#base_order + 1] = key
        while #base_order > GROUNDS do
            local old = table.remove(base_order, 1)
            if layers[old] then layers[old].bb:free(); layers[old] = nil end
        end
    end
    return l.bb
end

-- The name of a backdrop on disk, and what it was composed with.
local function backdropKey(slot, btype, w, h, sig)
    return table.concat({ slot, btype, w, h, sig }, "|"),
        table.concat({ Theme.signature(), lookOf("garden:plant_rose"), lookOf("plant_rose") }, "|")
end

-- Compose the backdrop from its items.
local function composeLayer(btype, w, h, items, fade)
    -- the leading items marked `base` (a backdrop that rarely changes: the garden's ground)
    -- are composed once into a layer of their own, which every change starts from
    local base_items, rest = {}, {}
    for _i, it in ipairs(items) do
        if it.base and #rest == 0 then base_items[#base_items + 1] = it else rest[#rest + 1] = it end
    end
    local canvas = compose(w, h, rest, #base_items > 0 and ground(w, h, base_items) or nil)
    if fade then
        -- the faded copy: the page's colour laid over everything, `fade` of the way opaque
        local p = Theme.get().painted.bg
        canvas:blendRectRGB32(0, 0, w, h, Blitbuffer.ColorRGB32(p[1], p[2], p[3], math.floor(fade * 255 + .5)))
    end
    if btype == Blitbuffer.TYPE_BBRGB32 then return canvas end
    local out = Blitbuffer.new(w, h, btype)
    out:blitFrom(canvas, 0, 0, 0, 0, w, h)
    canvas:free()
    return out
end

-- Let go of the backdrop in `slot`.
local function dropLayer(slot)
    local l = layers[slot]
    if not l then return end
    if l.key then backdrops:drop(l.key) end
    l.bb:free()
    layers[slot] = nil
end

-- Paint a backdrop: `items` are { name, x, y, w, h, vw, vh, param } (or
-- { frame = inset, t = thickness } for a ruled border), composed over the
-- page colour the first time and whenever `sig` (a text naming what is on
-- it) changes, then copied in one go. `slot` names the backdrop.
function Art.prepare(slot, btype, w, h, items, sig, fade)
    sync()
    if fade then sig = sig .. "~fade" .. fade end
    local l = layers[slot]
    if not l or l.sig ~= sig or l.w ~= w or l.h ~= h or l.type ~= btype then
        dropLayer(slot)
        local key, tag = backdropKey(slot, btype, w, h, sig)
        local bb = backdrops:load(slot, key, tag)
        if not bb then
            bb = composeLayer(btype, w, h, items, fade)
            backdrops:keep(slot, key, tag, bb)
        end
        l = { sig = sig, w = w, h = h, type = btype, bb = bb, key = key }
        layers[slot] = l
    end
    return l
end

-- Is this backdrop kept, in memory or on disk, so that showing it is a copy?
function Art.ready(slot, btype, w, h, sig, fade)
    sync()
    if fade then sig = sig .. "~fade" .. fade end
    local l = layers[slot]
    if l and l.sig == sig and l.w == w and l.h == h and l.type == btype then return true end
    local key = backdropKey(slot, btype, w, h, sig)
    return require("libs/libkoreader-lfs").attributes(backdrops:fileOf(slot, key), "mode") == "file"
end

-- Paint a backdrop at (x, y): see `prepare`.
function Art.layer(slot, bb, x, y, w, h, items, sig, fade)
    local l = Art.prepare(slot, bb:getType(), w, h, items, sig, fade)
    bb:blitFrom(l.bb, x, y, 0, 0, w, h)
end

-- The backdrop items among `items` whose drawing is not kept yet (to draw
-- them one at a time while the screen is idle; see Art.draw_piece).
function Art.pending(items)
    sync()
    local out = {}
    for _i, it in ipairs(items) do
        if not it.frame and pieces[pieceKey(it)] == nil then out[#out + 1] = it end
    end
    return out
end

-- Draw and keep one backdrop item now.
function Art.draw_piece(it)
    sync()
    piece(it)
end

-- Let go of the drawings backdrops were composed from (a backdrop on the
-- screen keeps what it shows; a change to it reads them back).
function Art.dropPieces()
    for _i, key in ipairs(piece_order) do dropPiece(key) end
    piece_order = {}
end

-- Let go of everything but what the backdrop `slot` needs to be shown again:
-- its layer and its sprites. (A book is open: the memory is the book's.)
function Art.rest(slot)
    for i = #order, 1, -1 do
        local key = order[i]
        local s = sprites[key]
        if s and s.slot ~= slot then
            release(key, s.bb)
            sprites[key] = nil
            table.remove(order, i)
        end
    end
    local names = {}
    for name in pairs(layers) do names[#names + 1] = name end
    for _i, name in ipairs(names) do
        if name ~= slot then dropLayer(name) end
    end
    base_order = {}
    Art.dropPieces()
end

-- Free every sprite and backdrop (the look changed, or SolarUI closed).
function Art.free()
    for key, s in pairs(sprites) do
        if s then release(key, s.bb) end
    end
    sprites, order, palettes = {}, {}, {}
    Art.rest(nil)
    pieces, piece_bytes = {}, 0
end

return Art
