-- common/source_badge.lua
-- The badge a book source gives one of its books (source.badge(path), see
-- common/book_sources.lua): an SVG or PNG icon, painted in ZenOS's badge colours
-- in a circle in the cover's bottom-right corner. When ZenOS's series
-- number is there, the source badge moves left of it (shift()). It never
-- covers ZenOS's own badges: on a cover too small for it beside them (the
-- series number, the page count in the bottom-left corner), it's left out.
--
-- Painted by the covers ZenOS draws for a book: the library mosaic and
-- list, Home's strips (only when they show badges) and its featured book,
-- and the book switcher. Group and folder covers, which show several
-- books (or none), get no source badge.
--
-- An icon pack can replace a badge's icon when the source names it (see
-- common/book_sources.lua): "<source id>.badge.<name>.svg" (or .png). Like the
-- source's own icon, it's drawn in the badge colours, so its colours
-- aren't kept. The icons are drawn (and cached) by common/badge_icon.lua.

local Device = require("device")
local utils = require("common/utils")

local M = {}

local function plugin_config()
    local plugin = rawget(_G, "__ZEN_UI_PLUGIN")
    return plugin and type(plugin.config) == "table" and plugin.config or nil
end

--- The badge a source gives this path ({ icon = path, name = icon pack
-- name or nil }), or nil. When the active icon pack (or the custom icons
-- folder) has an icon by the badge's name, icon is that file.
function M.get(path)
    if type(path) ~= "string" or path == "" then return nil end
    local BookSources = package.loaded["common/book_sources"]
    if type(BookSources) ~= "table" or type(BookSources.badge) ~= "function" then return nil end
    local ok, badge = pcall(BookSources.badge, path)
    if not ok or type(badge) ~= "table" then return nil end
    local IconPacks = package.loaded["common/icon_packs"]
    if badge.name and type(IconPacks) == "table" and type(IconPacks.custom) == "function" then
        local custom = IconPacks.custom(badge.name)
        if type(custom) == "string" then badge.icon = custom end
    end
    return badge
end

-- The badge's full size (the size of ZenOS's other cover badges) and the
-- largest it may be on a cover of this size.
local function sizes(width, height, config)
    local base = math.max(Device.screen:scaleBySize(20), math.floor(width * 0.14))
    local size = math.floor(base * utils.getBadgeScale(config or plugin_config()))
    return size, math.floor(math.min(width, height) * 0.45)
end

--- The badge's radius on a cover of this size: the size of ZenOS's other
-- cover badges, but at most about half the cover's shorter side.
function M.radius(width, height, config)
    local size, max_size = sizes(width, height, config)
    return math.max(1, math.floor(math.min(size, max_size) / 2))
end

--- Whether the badge fits a cover of this size at its full size. Covers
-- with no other badges to make room for (list rows) leave it out when it
-- doesn't, rather than hiding much of a small cover.
function M.fits(width, height, config)
    if not (width and height and width > 0 and height > 0) then return false end
    local size, max_size = sizes(width, height, config)
    return size <= max_size
end

--- Where the source badge goes on a cover of this size, beside ZenOS's
-- badges along the bottom edge: how far left of the corner it moves (0: in
-- the corner), or nil when it doesn't fit, so it's left out.
-- series_radius: the radius of the series number in the bottom-right
-- corner, if shown; the badge moves left of it. left_limit: how far the
-- page count in the bottom-left corner reaches from the cover's left edge
-- (its outline included), if shown; the badge must stay clear of it.
function M.shift(width, height, config, series_radius, left_limit)
    local r = M.radius(width, height, config)
    local gap = math.max(2, math.floor(r * 0.4))
    local shift = 0
    if series_radius then
        -- gap between their outlines (2px each, as with the page count):
        -- centres r + series_radius + 4 + gap apart; each is inset from
        -- the corner by its own radius and inset.
        local series_inset = utils.getBadgeInset(series_radius)
        shift = 2 * series_radius + series_inset + 4 + gap - utils.getBadgeInset(r)
    end
    -- Its centre, from the cover's left edge, less its outlined radius.
    local left = width - r - utils.getBadgeInset(r) - shift - (r + 2)
    if left < (left_limit and left_limit + gap or 0) then return nil end
    return shift
end

--- Paints badge (from get()) in the bottom-right corner of the cover at
-- x, y (width × height), moved shift pixels left (shift(); 0 or nil: in the
-- corner) and lift pixels up (above a progress bar along the bottom with
-- ZenOS's other bottom badges; 0 or nil: not moved). config: ZenOS's
-- config (its badge colours and size), or nil for the running plugin's.
function M.paint(bb, badge, x, y, width, height, config, shift, lift)
    if type(badge) ~= "table" or type(badge.icon) ~= "string" then return end
    if not (width and height and width > 0 and height > 0) then return end
    config = config or plugin_config()
    local r = M.radius(width, height, config)
    local inset = utils.getBadgeInset(r)
    local cx = x + width - r - inset - (shift or 0)
    local cy = y + height - r - inset - (lift or 0)
    local foreground = utils.getBadgeTextColor(config)
    utils.paintBadgeCircle(bb, cx, cy, r + 2, foreground)
    utils.paintBadgeCircle(bb, cx, cy, r, utils.getBadgeColor(config))
    require("common/badge_icon").paint(bb, badge.icon, cx, cy, r * 1.45, foreground)
end

--- Paints the source badge for path on a cover frame (after the frame
-- paints itself), for covers ZenOS draws without other badges. The badge
-- is asked for at each paint, so one a source gives after the cover was
-- built still shows. config: ZenOS's config, or nil for the running
-- plugin's.
function M.decorate(frame, path, config)
    if type(frame) ~= "table" or type(frame.paintTo) ~= "function" then return end
    local orig = frame.paintTo
    frame.paintTo = function(self, bb, x, y)
        orig(self, bb, x, y)
        local badge = M.get(path)
        local d = self.dimen
        if badge and d and d.w and d.h then M.paint(bb, badge, x, y, d.w, d.h, config) end
    end
end

return M
