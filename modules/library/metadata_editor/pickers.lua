-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Metadata editor part: the work and edition pickers.
return function(ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local icon_utils = require("common/ui/icons/icon_utils")
    local trim = require("common/core/utils").trim
    local search_icon = icon_utils.resolveLocalIcon(icon_utils.pluginDir(), "quick_search")
    local logger, providers_by_id = ctx.logger, ctx.providers_by_id
    local offer_metadata_settings = ctx.offer_metadata_settings
    local run_metadata_request, show_metadata_error = ctx.run_metadata_request, ctx.show_metadata_error
    local work_secondary, edition_primary, edition_detail_lines = ctx.work_secondary, ctx.edition_primary,
        ctx.edition_detail_lines
    local apply_provider_selection, cover_editions = ctx.apply_provider_selection, ctx.cover_editions
    local cleanup_cover_previews, prepare_cover_previews = ctx.cleanup_cover_previews, ctx.prepare_cover_previews

    local function edition_picker_items(work, editions)
        local items = {}
        for _i, edition in ipairs(editions) do
            items[#items + 1] = {
                text = trim(work.title) ~= "" and work.title or edition_primary(edition),
                detail_lines = edition_detail_lines(work, edition),
                image_file = edition._cover_path,
                edition = edition,
                work = work,
            }
        end
        return items
    end

    local function present_edition_picker(
            editor, draft, work, editions, cover_only, only_key)
        local items = edition_picker_items(work, editions)
        local picker
        picker = require("common/ui/zen_menu_picker"){
            title = _("Choose an edition"),
            items = items,
            rows_per_page = 5,
            black_text = true,
            title_action_icon = search_icon,
            title_action_keep_open = true,
            title_action_callback = function()
                ctx.show_search_dialog(editor, draft, cover_only, function()
                    picker:onCancelOrClose()
                end, only_key)
            end,
            back_hold_callback = function() return true end,
            on_close = function(item)
                local keep = item and item.edition and item.edition._cover_path
                cleanup_cover_previews(editions, keep)
            end,
            on_select = function(item)
                apply_provider_selection(
                    editor, item.work, item.edition, cover_only, only_key)
            end,
        }
    end

    local function show_edition_picker(
            editor, draft, work, editions, cover_only, only_key)
        if cover_only then editions = cover_editions(editions) end
        if #editions == 0 then
            show_metadata_error({ kind = "no_match" })
            return
        end
        prepare_cover_previews(editions, function(ready)
            present_edition_picker(editor, draft, work, ready, cover_only, only_key)
        end)
    end

    local function select_work(editor, draft, work, cover_only, auto_pick, only_key)
        local provider = providers_by_id[work._provider]
        if not provider then
            show_metadata_error({ kind = "malformed" })
            return
        end
        local credential = provider.credential and provider.credential() or ""
        if provider.credential and credential == "" then
            offer_metadata_settings(_("This metadata provider needs an API credential. Open settings?"))
            return
        end
        local function use_editions(editions)
            for _i, edition in ipairs(editions) do edition._provider = provider.id end
            if cover_only then editions = cover_editions(editions) end
            if auto_pick then
                local best
                for _i, edition in ipairs(editions) do
                    if edition.is_audio ~= true then
                        best = edition
                        break
                    end
                end

                if best then
                    apply_provider_selection(editor, work, best, cover_only, only_key)
                elseif #editions > 0 then
                    show_edition_picker(
                        editor, draft, work, editions, cover_only, only_key)
                else
                    show_metadata_error({ kind = "no_match" })
                end
            elseif #editions == 1 and editions[1].is_audio ~= true then
                apply_provider_selection(
                    editor, work, editions[1], cover_only, only_key)
            else
                show_edition_picker(editor, draft, work, editions, cover_only, only_key)
            end
        end
        if type(work._edition) == "table" then
            use_editions({ work._edition })
            return
        end
        run_metadata_request(_("Searching metadata…"), function()
            local editions, err = require(provider.module).editions(credential, work)
            if not editions and type(err) == "table" then err.provider = provider.id end
            return editions and { editions = editions, work = work } or nil, err
        end, function(result)
            if type(result.work) == "table" then work = result.work end
            use_editions(result.editions)
        end)
    end

    local function work_picker_items(works)
        local items = {}
        for _i, work in ipairs(works) do
            items[#items + 1] = {
                text = work.title,
                secondary_text = work_secondary(work),
                image_file = work._cover_path,
                bold = work.exact_edition ~= nil,
                work = work,
            }
        end
        return items
    end

    local function work_picker_title(remaining, total)
        if remaining <= 0 then return _("Metadata results") end
        return T(_("%1 · %2 / %3 still loading"),
            _("Metadata results"), remaining, total)
    end

    local function show_results_picker(
            editor, draft, items, cover_only, title, on_select, preview_traps, only_key)
        local picker
        local function dismiss_loading()
            if not picker then return end
            local dismiss_callback = picker.dismiss_callback
            picker.dismiss_callback = nil
            if type(dismiss_callback) == "function" then dismiss_callback() end
        end
        picker = require("common/ui/zen_menu_picker"){
            title = title or _("Metadata results"),
            items = items,
            rows_per_page = 5,
            black_text = true,
            title_action_icon = search_icon,
            title_action_keep_open = true,
            title_action_callback = function()
                dismiss_loading()
                picker:addItems({}, _("Metadata results"))
                ctx.show_search_dialog(editor, draft, cover_only, function()
                    picker:onCancelOrClose()
                end, only_key)
            end,
            back_hold_callback = function() return true end,
            on_close = function(item)
                dismiss_loading()
                for _i, trap in ipairs(preview_traps) do
                    trap.cancelled = true
                    local cancel = trap.dismiss_callback
                    if type(cancel) == "function" then cancel() end
                    trap.dismiss_callback = nil
                end
                local keep = item and item.edition and item.edition._cover_path
                for _i, result_item in ipairs(items) do
                    local edition = result_item.edition
                    if edition and edition._cover_path
                            and edition._cover_path ~= keep then
                        os.remove(edition._cover_path)
                        edition._cover_path = nil
                    end
                end
            end,
            on_select = on_select,
        }
        return picker
    end

    local function load_result_previews(picker, items, trap, provider_id)
        local previews = {}
        for _i, item in ipairs(items) do
            local edition = item.edition
            if edition and trim(edition.image_url) ~= "" then
                previews[#previews + 1] = { item = item, edition = edition }
            end
        end
        local total = #previews
        if total == 0 or trap.cancelled then return end
        require("ui/trapper"):wrap(function()
            logger.dbg("Metadata preview loading start provider=", provider_id,
                " total=", total)
            local loaded = 0
            for first = 1, total, 5 do
                local batch = {}
                local last = math.min(first + 4, total)
                for index = first, last do
                    batch[#batch + 1] = previews[index].edition
                end
                local refreshed = false
                prepare_cover_previews(batch, function(ready)
                    for index, edition in ipairs(ready) do
                        previews[first + index - 1].item.image_file = edition._cover_path
                        if edition._cover_path then loaded = loaded + 1 end
                    end
                    if picker:addItems({}) then
                        refreshed = true
                        logger.dbg("Metadata preview loading progress provider=", provider_id,
                            " loaded=", loaded, " processed=", last, " total=", total)
                    else
                        cleanup_cover_previews(ready)
                    end
                end, trap)
                if trap.cancelled or not refreshed then return end
            end
            logger.dbg("Metadata preview loading complete provider=", provider_id,
                " loaded=", loaded, " total=", total)
        end)
    end

    ctx.edition_picker_items, ctx.work_picker_items = edition_picker_items, work_picker_items
    ctx.select_work = select_work
    ctx.work_picker_title, ctx.show_results_picker = work_picker_title, show_results_picker
    ctx.load_result_previews = load_result_previews
end
