-- Finished pictures kept on disk (gfx/picstore.lua): what was kept comes back
-- the same, never after what it was made from changed, and a damaged, missing
-- or unwritable file is only a picture to make again. Then the artwork on top
-- of it: the same pixels from disk as drawn, and memory let go of.
-- Run: cd <emulator>/koreader && ./luajit <repo>/tests/picstore.lua <repo>

local REPO = arg[1] or "."
local Kit = dofile(REPO .. "/tests/kit.lua").boot(REPO)
local Blitbuffer = require("ffi/blitbuffer")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local PicStore = require("solarui/gfx/picstore")

PicStore.root = os.tmpname() .. "-pictures"

-- A picture with a pattern in it, of a pixel type.
local function picture(w, h, kind)
    local bb = Blitbuffer.new(w, h, kind)
    local p = ffi.cast("uint8_t*", bb.data)
    for i = 0, tonumber(bb.stride) * h - 1 do p[i] = (i * 7 + math.floor(i / 50)) % 256 end
    return bb
end
local function same(a, b)
    return a and b and a:getType() == b:getType() and a:getWidth() == b:getWidth() and a:getHeight() == b:getHeight() and a.stride == b.stride
        and ffi.C.memcmp(a.data, b.data, a.stride * a:getHeight()) == 0
end

local store = PicStore.new("test", 8)
for _, kind in ipairs({ Blitbuffer.TYPE_BB8, Blitbuffer.TYPE_BBRGB16, Blitbuffer.TYPE_BBRGB32 }) do
    local bb = picture(37, 23, kind)
    store:keep("g", "key\n" .. kind, "tag", bb, -4, 9, 1)
    store:flush()
    local back, dx, dy, cut = store:load("g", "key\n" .. kind, "tag")
    Kit.ok(same(bb, back) and dx == -4 and dy == 9 and cut == 1, "a picture of type " .. kind .. " comes back as it was")
    Kit.ok(store:load("g", "key\n" .. kind, "another") == nil, "but not once what it was made from changed")
    back:free(); bb:free()
end
Kit.ok(store:load("g", "never", "tag") == nil, "what was never kept is not there")

-- a file cut short or filled with rubbish
do
    local bb = picture(40, 40, Blitbuffer.TYPE_BB8)
    store:keep("g", "broken", "tag", bb); store:flush()
    local file = store:fileOf("g", "broken")
    local f = io.open(file, "rb"); local all = f:read("*a"); f:close()
    for name, text in pairs({ ["cut short"] = all:sub(1, #all - 30), ["with a hole"] = all:sub(1, #all - 40) .. ("x"):rep(40), empty = "", ["of text"] = "SOLARUI-PICTURE 1\nbroken\ttag\n" }) do
        f = io.open(file, "wb"); f:write(text); f:close()
        local ok, back = pcall(store.load, store, "g", "broken", "tag")
        Kit.ok(ok and back == nil, "a file " .. name .. " gives no picture and no error")
    end
    bb:free()
end

-- groups, dropping before writing, and no more files than allowed
do
    local bb = picture(10, 10, Blitbuffer.TYPE_BB8)
    store:keep("book1", "a", "t", bb); store:keep("book2", "b", "t", bb); store:keep("book2", "c", "t", bb)
    store:drop("c")
    store:flush()
    Kit.ok(store:load("book2", "c", "t") == nil, "a picture freed before it was written is not written")
    store:forget("book1")
    Kit.ok(store:load("book1", "a", "t") == nil and store:load("book2", "b", "t") ~= nil, "one book's pictures are forgotten, the others stay")
    for i = 1, 30 do store:keep("many", "n" .. i, "t", bb) end
    store:flush()
    Kit.ok(#store:files() <= 8, "no more files than allowed are kept (" .. #store:files() .. ")")
    store:forget()
    Kit.ok(#store:files() == 0, "everything can be forgotten")
    -- a folder that cannot be made
    PicStore.root = "/dev/null"
    store:keep("g", "x", "t", bb)
    Kit.ok(pcall(store.flush, store) and store:load("g", "x", "t") == nil, "no room to write: nothing is kept and nothing fails")
    PicStore.root = os.tmpname() .. "-pictures"
    bb:free()
end

-- the artwork: drawn, then read back
do
    local Art = require("solarui/gfx/art")
    local RenderImage = require("ui/renderimage")
    local drawn, render = 0, RenderImage.renderSVGImageFile
    RenderImage.renderSVGImageFile = function(...) drawn = drawn + 1; return render(...) end
    local items = { { "plant_rose", 20, 30, 120, 160, 150, 200, "4", key = "a" }, { frame = 4, t = 2, key = "b" }, { "snail", 150, 200, 60, 40, 46, 31, key = "c" } }
    local function paint()
        local bb = Blitbuffer.new(300, 300, Blitbuffer.TYPE_BBRGB32)
        bb:fill(Blitbuffer.COLOR_WHITE)
        Art.slot = "page"
        Art.layer("page", bb, 0, 0, 300, 300, items, "items")
        Art.draw(bb, "bee", 200, 40, 80, 50, 130, 70)
        Art.slot = nil
        return bb
    end
    local first = paint()
    local count = drawn
    Kit.ok(count >= 3, "the first time everything is drawn (" .. count .. ")")
    PicStore.flushAll()
    Art.free()
    local second = paint()
    Kit.ok(same(first, second) and drawn == count, "after that it is read back, and looks the same (" .. drawn - count .. " drawn)")
    Art.sprite("snail", 90, 60, 46, 31)
    Art.rest("page")
    local third = paint()
    Kit.ok(same(first, third), "letting go of the rest leaves the page as it was")
    lfs.rmdir(PicStore.root)
    first:free(); second:free(); third:free()
    RenderImage.renderSVGImageFile = render
end

os.execute("rm -rf '" .. PicStore.root .. "'")
Kit.finish("picstore")
