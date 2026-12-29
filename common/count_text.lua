-- common/count_text.lua — ZenOS
-- Formats a counter with the plural form its language needs:
--   count_text("1 book", "%1 books", count)
-- translation_utils.py extracts both strings, so pass them as literals.

return function(singular, plural, n)
    local _ = require("gettext")
    local text
    if type(_) == "table" and type(_.ngettext) == "function" then
        text = _.ngettext(singular, plural, n)
    else
        text = n == 1 and _(singular) or _(plural)
    end
    return (text:gsub("%%1", tostring(n)))
end
