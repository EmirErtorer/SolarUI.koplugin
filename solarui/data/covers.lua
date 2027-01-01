-- Book covers from CoverBrowser's cache, scaled to the size they are shown at.
-- Nothing is kept here but which books have none: the tile a cover is shown
-- in is kept as a finished picture (see gfx/cutout.lua).

local Books = require("solarui/data/books")
local RenderImage = require("ui/renderimage")
local Settings = require("solarui/settings")
local lfs = require("libs/libkoreader-lfs")

local Covers = {}

local none = {}        -- path -> true: looked for and not found
local there = {}       -- image file -> true: seen on disk

-- Does a cover fill its frame, whatever its proportions? Off by default.
function Covers.stretch()
    return Settings.get("cover_stretch", false)
end

-- `img` (freed here) scaled to fit w x h, to exactly w x h when stretching.
local function fit(img, w, h)
    local nw, nh = w, h
    if not Covers.stretch() then
        local cw, ch = img:getWidth(), img:getHeight()
        local scale = math.min(w / cw, h / ch)
        nw, nh = math.max(1, math.floor(cw * scale)), math.max(1, math.floor(ch * scale))
    end
    return RenderImage:scaleBlitBuffer(img, nw, nh, true)
end

-- The cover of `path` scaled to fit w x h (to exactly w x h when stretching),
-- or nil when there is none. The caller frees it.
function Covers.get(path, w, h)
    if none[path] then return nil end
    local bi = Books.cached(path, true)
    if bi and bi.cover_bb then return fit(bi.cover_bb, w, h) end
    none[path] = true
    return nil
end

-- Is the image file (a cover a plugin keeps itself) there? It may come later.
function Covers.has(file)
    if not there[file] then there[file] = lfs.attributes(file, "mode") == "file" or nil end
    return there[file] == true
end

-- The picture in image file `file` scaled like a book's, or nil. The caller frees it.
function Covers.file(file, w, h)
    if not Covers.has(file) then return nil end
    local ok, img = pcall(RenderImage.renderImageFile, RenderImage, file, false)
    return ok and img and fit(img, w, h) or nil
end

-- Was the book at `path` looked at and no cover found?
function Covers.missing(path)
    return none[path] == true
end

-- Look for the cover of one book again, or for all of them.
function Covers.forget(path)
    if path then none[path], there[path] = nil, nil else none, there = {}, {} end
end

return Covers
