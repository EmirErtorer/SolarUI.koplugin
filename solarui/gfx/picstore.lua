-- Finished pictures kept on disk: drawings already rasterised, backdrops
-- already composed, covers already cut. Making one again takes an e-reader up
-- to a second; a kept one is read straight from its own small file. Files are
-- written one at a time while nothing is going on, and only so many are kept.

local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")

local PicStore = {}
PicStore.__index = PicStore

PicStore.WAIT_S = 2       -- seconds after a picture was made that writing begins
PicStore.PAUSE_S = .05    -- seconds between two files
PicStore.root = nil       -- the folder of every store; a test sets another one

local HEAD = "SOLARUI-PICTURE 1"
local stores = {}   -- every store made, so all can be written at once

-- A store in the cache folder `name` that keeps at most `max` files.
function PicStore.new(name, max)
    local s = setmetatable({ name = name, max = max, pending = {}, order = {} }, PicStore)
    stores[#stores + 1] = s
    return s
end

-- The folder of the store's files.
function PicStore:folder()
    return (PicStore.root or (DataStorage:getDataDir() .. "/cache")) .. "/" .. self.name
end

-- A file name part from a string (two hashes, so two names hardly ever meet;
-- the full key is in the file and checked as well).
local function hash(s)
    local a, b = 5381, 52711
    for i = 1, #s do
        local c = s:byte(i)
        a, b = (a * 33 + c) % 4294967296, (b * 31 + c) % 4294967296
    end
    return string.format("%08x%08x", a, b)
end

-- The file of a picture: its group first (a book's path), so all of a group's are found.
function PicStore:fileOf(group, key)
    return self:folder() .. "/" .. hash(group) .. "-" .. hash(key)
end

-- The key and its tag (what the picture was made from, as it is now) as one line.
local function line(key, tag)
    return (key .. "\t" .. tag):gsub("%c", " ")
end

-- The picture kept under `key`, or nil when there is none or its tag is
-- another one; then the numbers it was kept with.
function PicStore:load(group, key, tag)
    local f = io.open(self:fileOf(group, key), "rb")
    if not f then return nil end
    local head, name, form, data = f:read("*l"), f:read("*l"), f:read("*l"), f:read("*a")
    f:close()
    if head ~= HEAD or name ~= line(key, tag) then return nil end
    local n = {}
    for v in (form or ""):gmatch("%S+") do n[#n + 1] = tonumber(v) end
    local w, h, kind, stride = n[1], n[2], n[3], n[4]
    if not stride then return nil end
    local ok, buf, size = pcall(require("ffi/zstd").zstd_uncompress, data, #data)
    if not ok then return nil end
    if tonumber(size) ~= stride * h then
        ffi.C.free(buf)
        return nil
    end
    local bb = Blitbuffer.new(w, h, kind, buf, stride)
    bb:setAllocated(1)   -- (the unpacked picture is freed with the buffer)
    return bb, n[5], n[6], n[7]
end

-- Write one picture.
function PicStore:write(key, e)
    local zstd = require("ffi/zstd")
    local bb = e.bb
    local ok, buf, size = pcall(zstd.zstd_compress, bb.data, bb.stride * bb:getHeight())
    if not ok then return end
    local file = self:fileOf(e.group, key)
    local f = io.open(file .. ".new", "wb")
    if f then
        local form = { bb:getWidth(), bb:getHeight(), bb:getType(), tonumber(bb.stride) }
        for _i, n in ipairs(e.numbers) do form[#form + 1] = n end
        local written = f:write(HEAD, "\n", line(key, e.tag), "\n", table.concat(form, " "), "\n", ffi.string(buf, size))
        f:close()
        -- (a full disk: nothing is kept rather than half a picture)
        if written then os.rename(file .. ".new", file) else os.remove(file .. ".new") end
    end
    ffi.C.free(buf)
end

-- Every kept file: { { file, name, time } }.
function PicStore:files()
    local out, dir = {}, self:folder()
    local ok, iter, state = pcall(lfs.dir, dir)
    if not ok then return out end
    for name in iter, state do
        if name:sub(1, 1) ~= "." then
            out[#out + 1] = { file = dir .. "/" .. name, name = name, time = lfs.attributes(dir .. "/" .. name, "modification") or 0 }
        end
    end
    return out
end

-- Keep no more than `max` files: when there are more, the oldest quarter goes too.
function PicStore:prune()
    local all = self:files()
    if #all <= self.max then return end
    table.sort(all, function(a, b) return a.time < b.time end)
    for i = 1, #all - math.floor(self.max * .75) do os.remove(all[i].file) end
end

-- Write the next picture waiting. True while there are more.
function PicStore:step()
    while #self.order > 0 do
        local key = table.remove(self.order, 1)
        local e = self.pending[key]
        if e then
            self.pending[key] = nil
            local cache, dir = self:folder():match("^(.*)/[^/]+$"), self:folder()
            if lfs.attributes(dir, "mode") ~= "directory" then
                lfs.mkdir(cache)
                if not lfs.mkdir(dir) then self.pending, self.order = {}, {}; return false end
            end
            self:write(key, e)
            self.wrote = true
            return true
        end
    end
    if self.wrote then self.wrote = nil; self:prune() end
    return false
end

-- Ask for `bb` to be kept under `key` with up to three numbers. The buffer
-- stays the caller's: call `drop` before it is freed.
function PicStore:keep(group, key, tag, bb, ...)
    if not self.pending[key] then self.order[#self.order + 1] = key end
    self.pending[key] = { group = group, tag = tag, bb = bb, numbers = { ... } }
    if self.scheduled then return end
    self.scheduled = true
    local UIManager = require("ui/uimanager")
    local function step()
        if self:step() then UIManager:scheduleIn(PicStore.PAUSE_S, step) else self.scheduled = false end
    end
    UIManager:scheduleIn(PicStore.WAIT_S, step)
end

-- The picture under `key` is about to be freed: it is not written any more.
function PicStore:drop(key)
    self.pending[key] = nil
end

-- Is anything waiting to be written in any store?
function PicStore.busy()
    for _i, s in ipairs(stores) do
        if next(s.pending) then return true end
    end
    return false
end

-- Write everything waiting, now.
function PicStore:flush()
    while self:step() do end
end
function PicStore.flushAll()
    for _i, s in ipairs(stores) do s:flush() end
end

-- Forget what is kept of one group, or everything.
function PicStore:forget(group)
    for key, e in pairs(self.pending) do
        if not group or e.group == group then self.pending[key] = nil end
    end
    local start = group and hash(group)
    for _i, f in ipairs(self:files()) do
        if not start or f.name:sub(1, #start) == start then os.remove(f.file) end
    end
end

return PicStore
