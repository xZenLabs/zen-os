-- A 600x800 touch screen that answers false to every capability question (is*, has*, can*, ...).
-- The spec's own fields win; a `screen` table it passes keeps the default screen behind it.
local function no() return false end
local PREDICATE = { "^is%u", "^has%u", "^can%u", "^should%u", "^needs%u" }

local function predicates(defaults)
    return {
        __index = function(_self, key)
            local value = defaults[key]
            if value ~= nil or type(key) ~= "string" then return value end
            for _i, pattern in ipairs(PREDICATE) do
                if key:find(pattern) then return no end
            end
        end,
    }
end

local screen_meta = predicates({
    getWidth = function() return 600 end,
    getHeight = function() return 800 end,
    getSize = function(self) return { w = self:getWidth(), h = self:getHeight() } end,
    getDPI = function() return 160 end,
    scaleBySize = function(_self, size) return size end,
    scaleByDPI = function(_self, size) return size end,
    getRotationMode = function() return 0 end,
    getScreenMode = function() return "portrait" end,
})

local function with_meta(fields, meta)
    if getmetatable(fields) == nil then setmetatable(fields, meta) end
    return fields
end

return function(fields)
    fields = fields or {}
    fields.screen = with_meta(fields.screen or {}, screen_meta)
    return with_meta(fields, predicates({ model = "spec" }))
end
