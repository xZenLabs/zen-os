-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Untranslated gettext: every string comes back as written.
return function()
    return setmetatable({
        ngettext = function(singular, plural, n) return n == 1 and singular or plural end,
        pgettext = function(_context, text) return text end,
        npgettext = function(_context, singular, plural, n) return n == 1 and singular or plural end,
    }, { __call = function(_self, text) return text end })
end
