-- Cover utils part: folder art from book covers: gallery, stack, single and no-image.
---@param M ZenCoverUtils
return function(M)
    ---@class ZenCoverUtils
    local CoverUtils = M
    local Blitbuffer = require("ffi/blitbuffer")
    local library_font = require("common/ui/fonts/library_font")
    local DecodeCache = require("common/data/cover_decode_cache")
    local RenderCache = require("common/data/cover_render_cache")
    local now = require("common/core/zen_logger").now

    -- FrameContainer bg for covers: gray on eink (dark mode inverts once -> dark gray);
    -- white on LCD/non-eink where color inversion doesn't apply.
    local function coverBg()
        local ok, Device = pcall(require, "device")
        if ok and not Device:hasEinkScreen() then
            return Blitbuffer.COLOR_WHITE
        end
        return Blitbuffer.COLOR_LIGHT_GRAY
    end

    local function previewCover(cover, max_w, max_h, uniform, ImageWidget)
        if type(cover) ~= "table" or cover.data == nil then cover = { data = cover } end
        local source_w, source_h = tonumber(cover.w), tonumber(cover.h)
        if not source_w or source_w <= 0 or not source_h or source_h <= 0 then
            local ok, width, height = pcall(function()
                return cover.data:getWidth(), cover.data:getHeight()
            end)
            if ok then source_w, source_h = width, height end
        end

        local width, height, scale_factor
        if uniform == false then
            width, height = CoverUtils.fitDims(max_w, max_h, source_w, source_h)
            scale_factor = 0
        else
            width, height = CoverUtils.calcDims(max_w, max_h)
            if source_w and source_w > 0 and source_h and source_h > 0 then
                scale_factor = math.max(width / source_w, height / source_h)
            end
        end
        if cover.cache_key then
            cover.data = RenderCache:render(cover.cache_key, cover.data, width, height)
            source_w, source_h = width, height
        end
        if source_w == width and source_h == height then
            scale_factor = 1
        end
        return ImageWidget:new{
            image = cover.data,
            image_disposable = true,
            alpha = cover.alpha == true,
            width = width,
            height = height,
            scale_factor = scale_factor,
        }, width, height
    end

    ---@param identity? string
    ---@param entries? table
    ---@param portrait_w number
    ---@param portrait_h number
    ---@param uniform? boolean
    ---@return string?
    function CoverUtils.galleryCacheKey(identity, entries, portrait_w, portrait_h, uniform)
        if not identity or type(entries) ~= "table" then return nil end
        local parts = {
            "zen-gallery-v1", tostring(identity), tostring(portrait_w), tostring(portrait_h),
            tostring(uniform ~= false), tostring(CoverUtils.getRatio()),
            tostring(library_font.getFontName()), tostring(library_font.getBaseSize()),
        }
        for index = 1, math.min(4, #entries) do
            local entry = entries[index]
            local path = type(entry) == "table" and (entry.path or entry.file) or entry
            if not path then return nil end
            local metadata = type(DecodeCache.getFreshMetadata) == "function"
                and DecodeCache:getFreshMetadata(path, now(), 30) or nil
            if type(metadata) ~= "table" then return nil end
            parts[#parts + 1] = table.concat({
                tostring(path), tostring(metadata.filesize), tostring(metadata.filemtime),
                tostring(metadata.cover_fetched), tostring(metadata.has_cover),
                tostring(metadata.cover_sizetag), tostring(metadata.ignore_cover),
                tostring(metadata.ignore_meta),
                tostring(metadata.cover_w), tostring(metadata.cover_h),
                tostring(metadata.title), tostring(metadata.authors),
            }, "\30")
        end
        return table.concat(parts, "\31")
    end

    local gallery_rect_cache = { values = {}, order = {} }
    local GalleryImageWidget

    local function rememberGalleryRects(cache_key, rects)
        if not cache_key then return end
        if not gallery_rect_cache.values[cache_key] then
            gallery_rect_cache.order[#gallery_rect_cache.order + 1] = cache_key
        end
        gallery_rect_cache.values[cache_key] = rects
        while #gallery_rect_cache.order > 64 do
            gallery_rect_cache.values[table.remove(gallery_rect_cache.order, 1)] = nil
        end
    end

    local function galleryFrame(image_bb, portrait_w, portrait_h, border, bg, cover_rects)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local FrameContainer = require("ui/widget/container/framecontainer")
        if not GalleryImageWidget then
            local ImageWidget = require("ui/widget/imagewidget")
            local Screen = require("device").screen
            GalleryImageWidget = ImageWidget:extend{}
            function GalleryImageWidget:paintTo(bb, x, y)
                if self.hide then return end
                ImageWidget.paintTo(self, bb, x, y)
                if not Screen.night_mode then return end
                for _i, rect in ipairs(self.cover_rects or {}) do
                    bb:invertRect(x + rect.x, y + rect.y, rect.w, rect.h)
                end
            end
        end
        local dimen = { w = portrait_w + 2 * border, h = portrait_h + 2 * border }
        return FrameContainer:new{
            padding = 0,
            bordersize = border,
            width = dimen.w,
            height = dimen.h,
            background = bg,
            CenterContainer:new{
                dimen = { w = portrait_w, h = portrait_h },
                GalleryImageWidget:new{
                    image = image_bb,
                    image_disposable = true,
                    width = portrait_w,
                    height = portrait_h,
                    scale_factor = 1,
                    original_in_nightmode = false,
                    cover_rects = cover_rects,
                },
            },
            overlap_align = "center",
        }
    end

    ---@param cache_key? string
    ---@param portrait_w number
    ---@param portrait_h number
    ---@param border number
    ---@param bg_fn? fun(): ZenBlitbuffer
    ---@return table?
    function CoverUtils.getCachedGallery(cache_key, portrait_w, portrait_h, border, bg_fn)
        if not cache_key then return nil end
        local cached = RenderCache:get(cache_key, portrait_w, portrait_h)
        if not cached then return nil end
        local bg = bg_fn and bg_fn() or coverBg()
        return galleryFrame(cached, portrait_w, portrait_h, border, bg,
            gallery_rect_cache.values[cache_key])
    end

    ---@param cache_key? string
    ---@param portrait_w number
    ---@param portrait_h number
    ---@return boolean
    function CoverUtils.hasCachedGallery(cache_key, portrait_w, portrait_h)
        if not cache_key then return false end
        if type(RenderCache.touchExact) == "function" then
            return RenderCache:touchExact(cache_key, portrait_w, portrait_h)
        end
        return type(RenderCache.hasExact) == "function"
            and RenderCache:hasExact(cache_key, portrait_w, portrait_h) or false
    end

    ---@param covers table[]
    ---@param portrait_w number
    ---@param portrait_h number
    ---@param border number
    ---@param bg_fn? fun(): ZenBlitbuffer
    ---@param uniform? boolean
    ---@param cache_key? string
    ---@return table
    ---@return boolean cache_hit
    ---@return boolean stored
    function CoverUtils.drawGallery(covers, portrait_w, portrait_h, border, bg_fn, uniform,
            cache_key)
        local bg = bg_fn and bg_fn() or coverBg()
        if not bg_fn then
            for _i, cover in ipairs(covers) do
                if cover.alpha == true then
                    bg = Blitbuffer.COLOR_LIGHT_GRAY
                    break
                end
            end
        end
        local cached = CoverUtils.getCachedGallery(
            cache_key, portrait_w, portrait_h, border, bg_fn)
        if cached then
            for index = 1, #covers do
                local data = covers[index] and covers[index].data
                if data and type(data.free) == "function" then pcall(data.free, data) end
            end
            return cached, true, false
        end
        local sep = 1
        local half_w = math.floor((portrait_w - sep) / 2)
        local half_w2 = portrait_w - sep - half_w
        local half_h = math.floor((portrait_h - sep) / 2)
        local half_h2 = portrait_h - sep - half_h
        local cell_dims = {
            { w = half_w,  h = half_h  },
            { w = half_w2, h = half_h  },
            { w = half_w,  h = half_h2 },
            { w = half_w2, h = half_h2 },
        }

        local CenterContainer = require("ui/widget/container/centercontainer")
        local FrameContainer = require("ui/widget/container/framecontainer")
        local HorizontalGroup = require("ui/widget/horizontalgroup")
        local ImageWidget = require("ui/widget/imagewidget")
        local LineWidget = require("ui/widget/linewidget")
        local VerticalGroup = require("ui/widget/verticalgroup")
        local VerticalSpan = require("ui/widget/verticalspan")

        local cells = {}
        local cover_rects = {}
        local cell_origins = {
            { x = 0, y = 0 },
            { x = half_w + sep, y = 0 },
            { x = 0, y = half_h + sep },
            { x = half_w + sep, y = half_h + sep },
        }
        for i = 1, 4 do
            local c = covers[i]
            local cd = cell_dims[i]
            if c then
                local image, image_w, image_h = previewCover(
                    c, cd.w, cd.h, uniform, ImageWidget)
                image.original_in_nightmode = false
                cover_rects[#cover_rects + 1] = {
                    x = cell_origins[i].x + math.floor((cd.w - image_w) / 2),
                    y = cell_origins[i].y + math.floor((cd.h - image_h) / 2),
                    w = image_w,
                    h = image_h,
                }
                cells[i] = CenterContainer:new{
                    dimen = { w = cd.w, h = cd.h },
                    image,
                }
            else
                cells[i] = CenterContainer:new{
                    dimen = { w = cd.w, h = cd.h },
                    VerticalSpan:new{ width = 1 },
                }
            end
        end

        local dimen = { w = portrait_w + 2 * border, h = portrait_h + 2 * border }
        local inner = CenterContainer:new{
            dimen = { w = portrait_w, h = portrait_h },
            VerticalGroup:new{
                HorizontalGroup:new{
                    cells[1],
                    LineWidget:new{
                        background = Blitbuffer.COLOR_WHITE,
                        dimen = { w = sep, h = half_h },
                    },
                    cells[2],
                },
                LineWidget:new{
                    background = Blitbuffer.COLOR_WHITE,
                    dimen = { w = portrait_w, h = sep },
                },
                HorizontalGroup:new{
                    cells[3],
                    LineWidget:new{
                        background = Blitbuffer.COLOR_WHITE,
                        dimen = { w = sep, h = half_h2 },
                    },
                    cells[4],
                },
            },
        }
        local ok_buffer, composite = pcall(
            Blitbuffer.new, portrait_w, portrait_h, Blitbuffer.TYPE_BBRGB32)
        local ok_paint = false
        if ok_buffer and composite then
            composite:paintRect(0, 0, portrait_w, portrait_h, bg)
            ok_paint = pcall(inner.paintTo, inner, composite, 0, 0)
        end
        if not ok_paint then
            if composite and type(composite.free) == "function" then composite:free() end
            return FrameContainer:new{
                padding = 0,
                bordersize = border,
                width = dimen.w,
                height = dimen.h,
                background = bg,
                inner,
                overlap_align = "center",
            }, false, false
        end
        inner:free()
        local stored = false
        if cache_key then
            RenderCache:put(cache_key, portrait_w, portrait_h, composite)
            stored = type(RenderCache.hasExact) == "function"
                and RenderCache:hasExact(cache_key, portrait_w, portrait_h) or false
            if stored then rememberGalleryRects(cache_key, cover_rects) end
        end
        return galleryFrame(
            composite, portrait_w, portrait_h, border, bg, cover_rects), false, stored
    end

    ---@param covers table[]
    ---@param portrait_w number
    ---@param portrait_h number
    ---@param border number
    ---@param bg_fn? fun(): ZenBlitbuffer
    ---@param uniform? boolean
    ---@return table
    function CoverUtils.drawStack(covers, portrait_w, portrait_h, border, bg_fn, uniform)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local FrameContainer = require("ui/widget/container/framecontainer")
        local ImageWidget = require("ui/widget/imagewidget")
        local OverlapGroup = require("ui/widget/overlapgroup")
        local VerticalSpan = require("ui/widget/verticalspan")

        local stack_count = #covers
        local dimen = { w = portrait_w + 2 * border, h = portrait_h + 2 * border }
        if stack_count == 0 then
            return FrameContainer:new{
                padding = 0,
                bordersize = border,
                width = dimen.w,
                height = dimen.h,
                background = Blitbuffer.COLOR_WHITE,
                CenterContainer:new{
                    dimen = { w = portrait_w, h = portrait_h },
                    VerticalSpan:new{ width = 1 },
                },
                overlap_align = "center",
            }
        end

        -- A single cover uses the same sizing policy as an opened book.
        if stack_count == 1 then
            local image, image_w, image_h = previewCover(
                covers[1], portrait_w, portrait_h, uniform, ImageWidget)
            local frame_w, frame_h = image_w + 2 * border, image_h + 2 * border
            return FrameContainer:new{
                padding = 0,
                bordersize = border,
                width = frame_w,
                height = frame_h,
                background = covers[1].alpha == true
                    and Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_WHITE,
                CenterContainer:new{
                    dimen = { w = image_w, h = image_h },
                    image,
                },
                overlap_align = "center",
            }
        end

        -- Multi-book stack via OverlapGroup: each ImageWidget handles night mode at
        -- paint time, so the bg (FrameContainer white) and covers update immediately
        -- on night mode toggle without needing a page turn.
        local book_width  = math.floor(portrait_w * 0.72)
        local book_height = math.floor(book_width * (portrait_h / portrait_w))
        local base_x = math.floor((portrait_w - book_width) / 2)
        local base_y = math.floor((portrait_h - book_height) / 2)
        local step_x = math.floor(base_x / 2)
        local step_y = math.floor(base_y / 2)

        local n = math.min(stack_count, 4)
        local offsets
        if n == 2 then
            offsets = { { x = step_x, y = -step_y }, { x = -step_x, y = step_y } }
        elseif n == 3 then
            offsets = { { x = step_x, y = -step_y }, { x = 0, y = 0 }, { x = -step_x, y = step_y } }
        else
            -- 4 covers: outer pair at ±step, inner pair at ±step/3.
            local s3x = math.floor(step_x / 3)
            local s3y = math.floor(step_y / 3)
            offsets = {
                { x =  step_x, y = -step_y },
                { x =  s3x,    y = -s3y    },
                { x = -s3x,    y =  s3y    },
                { x = -step_x, y =  step_y },
            }
        end

        -- Insert children back-to-front: index 1 = bottom layer (painted first by OverlapGroup).
        local children = {}
        for i = n, 1, -1 do
            local cover = covers[i]
            local off = offsets[n - i + 1] or { x = 0, y = 0 }
            local image, image_w, image_h = previewCover(
                cover, book_width, book_height, uniform, ImageWidget)
            local frame_w, frame_h = image_w + 2 * border, image_h + 2 * border
            table.insert(children, FrameContainer:new{
                padding = 0,
                bordersize = border,
                width = frame_w,
                height = frame_h,
                background = cover.alpha == true
                    and Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_WHITE,
                overlap_offset = {
                    math.floor((portrait_w - frame_w) / 2) + off.x,
                    math.floor((portrait_h - frame_h) / 2) + off.y,
                },
                image,
            })
        end

        return FrameContainer:new{
            padding = 0,
            bordersize = border,
            width = dimen.w,
            height = dimen.h,
            background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = { w = portrait_w, h = portrait_h },
                OverlapGroup:new{
                    dimen = { w = portrait_w, h = portrait_h },
                    allow_mirroring = false, -- don't flip manually-computed pixel offsets for RTL
                    table.unpack(children),
                },
            },
            overlap_align = "center",
        }
    end

    ---@param folder_name string
    ---@param portrait_w number
    ---@param portrait_h number
    ---@param border number
    ---@return table
    function CoverUtils.drawNoImage(folder_name, portrait_w, portrait_h, border)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local FrameContainer = require("ui/widget/container/framecontainer")
        local ImageWidget = require("ui/widget/imagewidget")

        local bg = Blitbuffer.COLOR_WHITE
        local final_bb = CoverUtils.genCover(
            "zen-folder-placeholder:" .. folder_name,
            portrait_w,
            portrait_h,
            true,
            { title = folder_name, authors = "", title_only = true }
        )

        local dimen = { w = portrait_w + 2 * border, h = portrait_h + 2 * border }

        return FrameContainer:new{
            padding = 0,
            bordersize = border,
            width = dimen.w,
            height = dimen.h,
            background = bg,
            CenterContainer:new{
                dimen = { w = portrait_w, h = portrait_h },
                ImageWidget:new{
                    image = final_bb,
                    image_disposable = true,
                    width = portrait_w,
                    height = portrait_h,
                    original_in_nightmode = true,
                },
            },
            overlap_align = "center",
        }
    end

    ---@param cover table|ZenBlitbuffer
    ---@param portrait_w number
    ---@param portrait_h number
    ---@param border number
    ---@param uniform? boolean
    ---@return table
    function CoverUtils.drawSingle(cover, portrait_w, portrait_h, border, uniform)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local FrameContainer = require("ui/widget/container/framecontainer")
        local ImageWidget = require("ui/widget/imagewidget")

        local image, image_w, image_h = previewCover(
            cover, portrait_w, portrait_h, uniform, ImageWidget)
        local bg = Blitbuffer.COLOR_LIGHT_GRAY
        local dimen = { w = image_w + 2 * border, h = image_h + 2 * border }

        return FrameContainer:new{
            padding = 0,
            bordersize = border,
            width = dimen.w,
            height = dimen.h,
            background = bg,
            CenterContainer:new{
                dimen = { w = image_w, h = image_h },
                image,
            },
            overlap_align = "center",
        }
    end
end
