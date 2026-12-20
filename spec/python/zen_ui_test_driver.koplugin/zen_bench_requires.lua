-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Times every first require() and every dofile(): wall time, own and with children.
-- Installed as an early userpatch so frontend and plugin loading are covered.
local R = rawget(_G, "__ZEN_BENCH_REQUIRES") -- lint: allow globals shared by the early userpatch and the driver plugin
if R then return R end
local time = require("ui/time")
local now, loaded = time.monotonic, package.loaded
local load_module, load_file = require, dofile
local entries, children, depth = {}, {}, 0
R = { started = now() }

local function finish(kind, name, t0, ok, ...)
    local total = now() - t0
    local own = total - children[depth]
    depth = depth - 1
    if depth > 0 then children[depth] = children[depth] + total end
    entries[#entries + 1] = { name, kind, time.to_us(t0 - R.started), time.to_us(total), time.to_us(own), ok }
    if not ok then error((...), 0) end
    return ...
end

local function timed(kind, load, name)
    depth = depth + 1
    children[depth] = 0
    local t0 = now()
    return finish(kind, name, t0, pcall(load, name))
end

-- A cached module still goes through the real require, so hot inline requires cost what they cost.
rawset(_G, "require", function(name)
    if loaded[name] ~= nil then return load_module(name) end
    return timed("require", load_module, name)
end)

rawset(_G, "dofile", function(path)
    if path == nil then return load_file() end
    return timed("dofile", load_file, path)
end)

-- { name, kind, at_us, total_us, own_us, ok } since the last call.
function R.drain()
    local out = entries
    entries = {}
    return out
end

-- Entries logged since `mark` (an earlier R.mark()), left in place for drain().
function R.mark() return #entries end
function R.since(mark) return { unpack(entries, mark + 1) } end

rawset(_G, "__ZEN_BENCH_REQUIRES", R) -- lint: allow globals shared by the early userpatch and the driver plugin
return R
