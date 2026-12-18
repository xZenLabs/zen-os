-- Horizontal battery icon for the status bars, drawn so its fill steps every 10%.
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local Widget = require("ui/widget/widget")
local raw_paint = require("common/ui/raw_paint")

local BatteryIcon = Widget:extend{
    face = nil,       -- text face the icon is sized against
    fgcolor = Blitbuffer.COLOR_BLACK, -- outline and bolt
    fill_color = nil, -- level color; defaults to fgcolor
}

-- Material "flash" bolt in a unit box, filled by scanline.
local BOLT = { { 0, 0 }, { 0, 0.55 }, { 0.3, 0.55 }, { 0.3, 1 }, { 1, 0.4 }, { 0.6, 0.4 }, { 1, 0 } }

-- Nearest 10% so repaints only happen on visible steps; any charge keeps a sliver.
local function bucket(level)
    if level <= 0 then return 0 end
    return math.min(100, math.max(10, math.floor(level / 10 + 0.5) * 10))
end

-- Returns (fill bucket, plugged in), or nil without a battery.
function BatteryIcon.readState()
    local Device = require("device")
    if not Device:hasBattery() then return nil end
    local powerd = Device:getPowerDevice()
    return bucket(powerd:getCapacity()), powerd:isCharging() or powerd:isCharged()
end

-- Changes exactly when the drawn icon does; bars track it to decide repaints.
function BatteryIcon.stateKey()
    local level, charging = BatteryIcon.readState()
    if not level then return nil end
    return level .. (charging and "+" or "")
end

local function round(v) return math.floor(v + 0.5) end

function BatteryIcon:init()
    if self.level == nil then self.level, self.charging = BatteryIcon.readState() end
    self.level = self.level or 0
    local h = math.max(6, round((self.face and self.face.size or require("device").screen:scaleBySize(14)) * 0.6))
    self._h = h
    self._border = math.max(1, round(h / 9))
    self._body_w = round(h * 1.9)
    self._nub_w = math.max(1, round(self._border * 1.5))
    self._pad = math.max(1, round(h * 0.2))
    self._bolt_w = self.charging and round(h * 0.55) or 0
    self.width = self._pad * 2 + self._body_w + self._nub_w + (self.charging and self._pad + self._bolt_w or 0)
    self.height = h
    self.dimen = Geom:new{ w = self.width, h = self.height }
end

function BatteryIcon:getSize()
    return self.dimen
end

-- Slot fitting: a drawing can't truncate like text, so it hides when capped below its width.
function BatteryIcon:setMaxWidth(max_width)
    if max_width < self.width then self.dimen.w, self._hidden = 0, true end
end

local function fillRect(bb, x, y, w, h, color)
    if w <= 0 or h <= 0 then return end
    if Blitbuffer.isColor8(color) then
        bb:paintRect(x, y, w, h, color)
    else
        raw_paint.run(bb, bb.paintRectRGB32, bb, x, y, w, h, color)
    end
end

local function paintBolt(bb, x, y, w, h, color)
    local n = #BOLT
    for row = 0, h - 1 do
        local py = (row + 0.5) / h
        local xs = {}
        for i = 1, n do
            local a, b = BOLT[i], BOLT[i % n + 1]
            if (a[2] <= py) ~= (b[2] <= py) then
                xs[#xs + 1] = a[1] + (py - a[2]) / (b[2] - a[2]) * (b[1] - a[1])
            end
        end
        table.sort(xs)
        for i = 1, #xs - 1, 2 do
            local x0, x1 = round(xs[i] * w), round(xs[i + 1] * w)
            fillRect(bb, x + x0, y + row, math.max(1, x1 - x0), 1, color)
        end
    end
end

function BatteryIcon:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    if self._hidden then return end
    local h, b, fg = self._h, self._border, self.fgcolor
    local bx = x + self._pad
    fillRect(bb, bx, y, self._body_w, b, fg)
    fillRect(bb, bx, y + h - b, self._body_w, b, fg)
    fillRect(bb, bx, y + b, b, h - 2 * b, fg)
    fillRect(bb, bx + self._body_w - b, y + b, b, h - 2 * b, fg)
    local nub_h = math.max(2, round(h * 0.4))
    fillRect(bb, bx + self._body_w, y + round((h - nub_h) / 2), self._nub_w, nub_h, fg)

    local fill = self.fill_color
    -- Pre-invert level RGB so night mode shows the real color, as ColorTextWidget does.
    if fill and not Blitbuffer.isColor8(fill) and require("device").screen.night_mode then fill = fill:invert() end
    fill = fill or fg
    local inset = 2 * b
    local inner_w = self._body_w - 2 * inset
    fillRect(bb, bx + inset, y + inset, round(inner_w * self.level / 100), h - 2 * inset, fill)

    if self.charging then
        paintBolt(bb, bx + self._body_w + self._nub_w + self._pad, y, self._bolt_w, h, fg)
    end
end

return BatteryIcon
