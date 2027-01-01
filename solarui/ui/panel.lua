-- A container that frames one child in the style's shapes: "chamfer" (a
-- leaf: the corners named in `corners` are rounded, outlined in ink),
-- "frame" (a quiet outline with round corners, `radius` pixels when given),
-- "header" (a frame with a title over a budded rule), "rail" (a bar down the
-- left, or the right with side = "r") or "none". `line` names another
-- outline colour (false for none); `double` rules a fine second line inside
-- the edge, as on a poster. A `label` sits on the border. `backdrop` and `trim` are optional functions
-- (bb, x, y, w, h, top, pad) that paint behind the content and over the border;
-- top is the height of the title strip, pad the padding on the left.

local Clip = require("solarui/ui/clip")
local Element = require("solarui/ui/element")
local Layout = require("solarui/ui/layout")
local Art = require("solarui/gfx/art")
local Paint = require("solarui/gfx/paint")
local Text = require("solarui/gfx/text")
local Theme = require("solarui/theme")

local Panel = Element:extend({ shape = "frame", corners = "t", cut = "cut", thick = "stroke", pad = 0 })

-- Padding in pixels; a header strip adds to the top.
function Panel:insets()
    local t, r, b, l = Layout.pads(self.pad)
    if self.shape == "header" then t = t + self:headerHeight() end
    return t, r, b, l
end

-- Height of the header strip.
function Panel:headerHeight()
    return Text.height("label") + 2 * Theme.get().space.s
end

-- The panel's only child (it holds one).
function Panel:init()
    self.children = { self.child }
end

-- Size the child inside the padding.
function Panel:layout(w, h)
    local t, r, b, l = self:insets()
    self.w = self.width or w or ((self.child:naturalWidth() or 0) + l + r)
    h = self.height or h
    self.child:layout(self.w - l - r, h and (h - t - b) or nil)
    self.h = h or (self.child.h + t + b)
end

-- Natural width of the child plus padding.
function Panel:naturalWidth()
    if self.width then return self.width end
    local cw = self.child:naturalWidth()
    if not cw then return nil end
    local _t, r, _b, l = self:insets()
    return cw + l + r
end

-- Draw the frame shape, then the label on the border.
function Panel:draw(bb, x, y)
    local th = Theme.get()
    local w, h = self.w, self.h
    local stroke = th.size[self.thick] or self.thick
    local fill = self.fill and Theme.color(self.fill)
    local shape = self.shape
    if shape == "brackets" then shape = "frame" end
    local line
    if self.line ~= false then line = Theme.color(self.line or (shape == "chamfer" and "ink" or "line")) end
    local soft = self.radius or th.size.cut_small
    local gap = Theme.px(4)
    if shape == "chamfer" then
        local r = th.size[self.cut] or self.cut
        Paint.roundBox(bb, x, y, w, h, r, self.corners, stroke, fill, line)
        if self.double then
            Paint.roundFrame(bb, x + gap, y + gap, w - 2 * gap, h - 2 * gap, r - gap, self.corners, th.size.hair, th.c.line)
        end
        if self.curls then
            -- a tendril curling in each corner, drawn in the room the padding leaves
            local cs = th.space.xl - Theme.px(4)
            local k = Theme.px(100) / 178
            for i, p in ipairs({ { x + gap, y + gap }, { x + w - gap - cs, y + gap }, { x + w - gap - cs, y + h - gap - cs }, { x + gap, y + h - gap - cs } }) do
                Art.draw(bb, "card_curl", p[1], p[2], cs, cs, cs / k, cs / k, i - 1)
            end
        end
    else
        if fill then
            if shape == "frame" or shape == "header" then Paint.round(bb, x, y, w, h, soft, "trbl", fill) else Paint.fill(bb, x, y, w, h, fill) end
        end
        if self.backdrop then self.backdrop(bb, x, y, w, h, shape == "header" and self:headerHeight() or 0) end
        if (shape == "frame" or shape == "header") and line then
            Paint.roundFrame(bb, x, y, w, h, soft, "trbl", stroke, line)
        elseif shape == "rail" and line then
            local bar = Theme.px(4)
            Paint.round(bb, self.side == "r" and x + w - bar or x, y, bar, h, Theme.px(2), "trbl", line)
        end
    end
    if shape == "header" then
        local hh = self:headerHeight()
        local pad = th.space.m
        local ty = y + math.floor((hh - Text.height("label")) / 2)
        if self.title then Text.draw(bb, x + pad, ty, "label", Text.fit("label", self.title, w - 2 * pad), th.c.ink) end
        if self.title_right then
            local s = Text.fit("label", self.title_right)
            Text.draw(bb, x + w - pad - Text.width("label", s), ty, "label", s, th.c.muted)
        end
        -- the rule under the title, growing out of a bud
        local d = Theme.px(5)
        Paint.disc(bb, x + pad, y + hh - d, d, th.c.leaf)
        Paint.fill(bb, x + pad + d + Theme.px(3), y + hh - math.ceil(d / 2), w - 2 * pad - d - Theme.px(3), th.size.hair, th.c.line)
    end
    if self.label then
        -- a small caption breaking the top border
        local s = Text.fit("micro", self.label, w)
        local lw = Text.width("micro", s)
        local lh = Text.height("micro")
        local lx = x + th.size.bracket + th.space.s
        local ly = y - math.floor(lh / 2) + math.floor(stroke / 2)
        Paint.fill(bb, lx - th.space.xs, ly, lw + 2 * th.space.xs, lh, fill or th.c.bg)
        Text.draw(bb, lx, ly, "micro", s, th.c.muted)
    end
end

-- Paint the frame, then the child inside the padding.
function Panel:paint(bb, x, y)
    self.x, self.y = Clip.place(x, y)
    self:draw(bb, x, y)
    local t, _r, _b, l = self:insets()
    Clip.paint(self.child, bb, x + l, y + t)
    if self.trim then self.trim(bb, x, y, self.w, self.h, self.shape == "header" and self:headerHeight() or 0, l) end
end

return Panel
