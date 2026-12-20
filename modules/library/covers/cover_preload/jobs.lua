-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Cover jobs for a page: book covers, folder covers and their sizes.
return function(ctx)
    local CoverUtils = require("common/books/cover_utils")
    local FolderCoverFiles = require("common/books/folder_cover_files")
    local FolderCover = require("modules/library/cover_art/folder_cover")
    local PRELOAD_LOOKAHEAD_PAGES = 1

    local function add_path(jobs, seen, path, width, height, render_width, render_height,
            final_render, preserve_aspect)
        if not path or path == "" then
            return
        end
        local existing = seen[path]
        if existing then
            if final_render then existing.final_render = true end
            if preserve_aspect then existing.preserve_aspect = true end
            return
        end
        local job = {
            path = path,
            width = width,
            height = height,
            render_width = render_width,
            render_height = render_height,
            final_render = final_render == true,
            preserve_aspect = preserve_aspect == true,
        }
        seen[path] = job
        jobs[#jobs + 1] = job
    end

    local function cover_job_specs(menu, allow_layout_fallback)
        local specs = menu.display_mode_type == "mosaic"
            and menu._zen_file_cover_specs or menu.cover_specs
        if type(specs) ~= "table" then specs = menu.cover_specs end
        local width = type(specs) == "table" and tonumber(specs.max_cover_w)
        local height = type(specs) == "table" and tonumber(specs.max_cover_h)
        if allow_layout_fallback and (not width or width < 1 or not height or height < 1) then
            local border = tonumber(CoverUtils.BORDER_SIZE) or 2
            width = (tonumber(menu.item_width) or 0) - 2 * border
            height = (tonumber(menu.item_height) or 0) - 2 * border
            local config = require("config/manager").get()
            local features = type(config) == "table" and config.features or nil
            specs = {
                uniform = type(features) == "table"
                    and features.browser_cover_mosaic_uniform == true,
            }
        end
        if not width or width < 1 or not height or height < 1 then return end
        local render_width, render_height = width, height
        if specs.uniform == true then
            render_width, render_height = CoverUtils.calcDims(width, height)
        end
        return width, height, render_width, render_height, specs.uniform == false
    end

    local function add_folder_jobs(menu, item, jobs, gallery_jobs, seen,
            folder_mode, folder_max_covers, width, height,
            render_width, render_height, preserve_aspect, max_jobs,
            deferred_stack_jobs)
        if folder_max_covers <= 0 or not FolderCover.isSupported(item, menu) then return end
        if max_jobs and #jobs + #gallery_jobs >= max_jobs then return end
        local virtual = item._zen_files or item.series_items or item.is_series_group
            or (menu and menu._zen_coll_list and item.name)
        if not virtual and type(item.path) == "string"
                and FolderCoverFiles.has(item.path, folder_mode) then
            return
        end
        local entries, physical, count, descriptor_cache_hit, enumeration_ms,
            descriptor_exact =
            FolderCover.previewEntries(menu, item, folder_max_covers)
        if folder_mode == "gallery" and #entries > 1 then
            gallery_jobs[#gallery_jobs + 1] = {
                kind = "gallery",
                menu = menu,
                entry = item,
                entries = entries,
                physical = physical,
                count = count,
                descriptor_cache_hit = descriptor_cache_hit,
                enumeration_ms = enumeration_ms,
                descriptor_exact = descriptor_exact,
                menu_text = item.text or item.title,
                width = width,
                height = height,
                uniform = not preserve_aspect,
                cover_specs = {
                    max_cover_w = width,
                    max_cover_h = height,
                    uniform = not preserve_aspect,
                },
            }
            return
        end
        local full_size_preview = folder_mode == "normal" or folder_mode == "stack"
            or #entries == 1
        for entry_index = 1, #entries do
            if max_jobs and #jobs + #gallery_jobs >= max_jobs then break end
            local grouped_item = entries[entry_index]
            local path = type(grouped_item) == "table"
                and (grouped_item.path or grouped_item.file) or grouped_item
            local folder_w, folder_h = CoverUtils.getFolderPreviewBounds(
                folder_mode, width, height, #entries, entry_index)
            local job_width = folder_w or width
            local job_height = folder_h or height
            local folder_render_w = folder_w or render_width
            local folder_render_h = folder_h or render_height
            local job = {
                path = path,
                width = job_width,
                height = job_height,
                render_width = folder_render_w,
                render_height = folder_render_h,
                final_render = full_size_preview,
                preserve_aspect = full_size_preview and preserve_aspect,
            }
            if folder_mode == "stack" and entry_index > 1
                    and type(deferred_stack_jobs) == "table" then
                deferred_stack_jobs[#deferred_stack_jobs + 1] = job
            else
                add_path(jobs, seen, job.path, job.width, job.height,
                    job.render_width, job.render_height,
                    job.final_render, job.preserve_aspect)
            end
        end
    end

    local function collect_jobs(menu, direction)
        local items = menu.item_table
        local perpage = tonumber(menu.perpage)
        local page = tonumber(menu.page)
        local width, height, render_width, render_height, preserve_aspect =
            cover_job_specs(menu)
        if type(items) ~= "table" or not perpage or perpage < 1 or not page then
            return {}, {}, {}
        end
        if not width or width < 1 or not height or height < 1 then
            return {}, {}, {}
        end
        local page_count = tonumber(menu.page_num) or math.max(1, math.ceil(#items / perpage))
        local folder_mode, folder_max_covers = CoverUtils.getMode()
        local jobs = {}
        local gallery_jobs = {}
        local status_jobs = {}
        local seen = {}
        local status_seen = {}
        local target_pages = {}
        for page_offset = 1, PRELOAD_LOOKAHEAD_PAGES do
            local target_page = page + direction * page_offset
            if target_page < 1 or target_page > page_count then break end
            target_pages[#target_pages + 1] = target_page
            local first = (target_page - 1) * perpage + 1
            local last = math.min(#items, first + perpage - 1)
            for index = first, last do
                local item = items[index]
                if type(item) == "table" then
                    local is_file = item.is_file or item.file
                        or (item.attr and item.attr.mode == "file")
                    if is_file then
                        local path = item.path or item.file
                        add_path(jobs, seen, path,
                            width, height, render_width, render_height, true, preserve_aspect)
                        if path and path ~= "" and not status_seen[path] then
                            status_seen[path] = true
                            status_jobs[#status_jobs + 1] = path
                        end
                    end
                    if not is_file then
                        add_folder_jobs(menu, item, jobs, gallery_jobs, seen,
                            folder_mode, folder_max_covers, width, height,
                            render_width, render_height, preserve_aspect)
                    end
                end
            end
        end
        for _i, job in ipairs(gallery_jobs) do jobs[#jobs + 1] = job end
        return jobs, target_pages, status_jobs
    end

    ctx.add_path, ctx.cover_job_specs, ctx.add_folder_jobs = add_path, cover_job_specs, add_folder_jobs
    ctx.collect_jobs = collect_jobs
end
