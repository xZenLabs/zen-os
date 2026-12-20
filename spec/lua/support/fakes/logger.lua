-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- A logger that keeps what it is given: `logged.warn[1]` holds the first warning's arguments.
-- Serves both KOReader's `logger` and `common/core/zen_logger`, whose `new` hands it out.
local LEVELS = { "dbg", "info", "warn", "err", "perf", "measure" }

return function(fields)
    local logger = fields or {}
    logger.logged = logger.logged or {}
    for _i, level in ipairs(LEVELS) do
        local entries = logger.logged[level] or {}
        logger.logged[level] = entries
        if logger[level] == nil then
            logger[level] = function(...) entries[#entries + 1] = { ... } end
        end
    end
    if logger.new == nil then logger.new = function() return logger end end
    return logger
end
