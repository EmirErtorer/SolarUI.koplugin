-- A file of answers worth keeping between starts (numbers that are slow to
-- work out again). It is opened on first use, a damaged one counts as empty,
-- and what changed is written a little later, when nothing is going on.

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")

local KeptFile = {}
KeptFile.__index = KeptFile

-- A kept file called `name` in KOReader's cache folder, written `wait_s`
-- seconds after a change.
function KeptFile:new(name, wait_s)
    return setmetatable({ name = name, wait_s = wait_s }, self)
end

-- The open file. `at` (optional) is another place for it (tests).
function KeptFile:open(at)
    if not self.store then
        self.store = LuaSettings:open(at or (DataStorage:getDataDir() .. "/cache/" .. self.name))
        if type(self.store.data) ~= "table" then self.store.data = {} end
    end
    return self.store
end

-- The table kept under `key`, empty when there is none.
function KeptFile:read(key, at)
    local store = self:open(at)
    if type(store.data[key]) ~= "table" then store.data[key] = {} end
    return store.data[key]
end

-- Something changed: write it in a while.
function KeptFile:touch()
    if self.changed then return end
    self.changed = true
    self.writer = self.writer or function() self:flush() end
    require("ui/uimanager"):scheduleIn(self.wait_s, self.writer)
end

-- Write what changed since the last time.
function KeptFile:flush()
    if not self.changed then return end
    self.changed = false
    self.store:flush()
end

-- Forget what was read from the file (tests).
function KeptFile:reset()
    self.store, self.changed = nil, false
end

return KeptFile
