-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- A widget class whose `new` keeps the options as the widget, sized by `dimen` or width/height.
local Widget = {}

function Widget:extend(subclass)
    self.__index = self
    return setmetatable(subclass or {}, self)
end

function Widget:new(options)
    options = options or {}
    local class = self
    class.__index = class
    setmetatable(options, class)
    if options.init then options:init() end
    return options
end

function Widget:getSize()
    return self.dimen or { w = self.width or 0, h = self.height or 0 }
end

function Widget:paintTo() end
function Widget:free() end

return function(fields)
    return Widget:extend(fields)
end
