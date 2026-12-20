-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Metadata editor part: the metadata search, its dialog and the Find metadata action.
return function(ctx)
    local Match = require("modules/library/metadata/match")
    local InfoMessage = require("ui/widget/infomessage")
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    local trim = require("common/core/utils").trim
    local logger, metadata_config, active_providers = ctx.logger, ctx.metadata_config, ctx.active_providers
    local offer_metadata_settings, show_metadata_error = ctx.offer_metadata_settings, ctx.show_metadata_error
    local run_metadata_request, first_author = ctx.run_metadata_request, ctx.first_author
    local apply_provider_selection, select_work = ctx.apply_provider_selection, ctx.select_work
    local edition_picker_items, work_picker_items = ctx.edition_picker_items, ctx.work_picker_items
    local work_picker_title, show_results_picker = ctx.work_picker_title, ctx.show_results_picker
    local load_result_previews = ctx.load_result_previews

    local start_hardcover_search
    local show_search_dialog

    start_hardcover_search = function(
            editor, draft, query, cover_only, replace_callback, only_key)
        local active, missing_credential, any_enabled = active_providers()
        if #active == 0 then
            offer_metadata_settings(not any_enabled
                and _("No metadata providers are enabled. Open settings?")
                or missing_credential
                    and _("Enabled metadata providers need an API credential. Open settings?")
                    or _("No metadata providers are available. Open settings?"))
            return
        end
        local NetworkMgr = require("ui/network/manager")
        if not NetworkMgr:isConnected() then
            -- Prompt for Wi-Fi, then rerun once connected.
            NetworkMgr:runWhenConnected(function()
                start_hardcover_search(editor, draft, query, cover_only, replace_callback, only_key)
            end)
            return
        end
        local auto_pick = metadata_config().hardcover_auto_match ~= false
        local explicit_query = query ~= nil
        query = query or draft
        if not auto_pick then
            query = {
                title = query.title,
                author = explicit_query and query.author or nil,
                isbn = query.isbn,
                limit = query.limit,
            }
        end
        local provider_ids = {}
        for _i, provider in ipairs(active) do
            provider_ids[#provider_ids + 1] = provider.id
        end
        logger.dbg("Metadata search requested providers=", table.concat(provider_ids, ","),
            " cover_only=", tostring(cover_only == true),
            " mode=", auto_pick and "auto" or "progressive",
            " auto_pick=", tostring(auto_pick),
            " isbn=", trim(query.isbn) ~= "" and "yes" or "no")
        if not auto_pick then
            local Trapper = require("ui/trapper")
            local function run()
                local owns_notice = ctx.active_metadata_notice == nil
                if owns_notice then
                    ctx.active_metadata_notice = InfoMessage:new{ text = _("Searching metadata…") }
                    UIManager:show(ctx.active_metadata_notice)
                    if UIManager.forceRePaint then UIManager:forceRePaint() end
                end
                local function close_notice()
                    if owns_notice and ctx.active_metadata_notice then
                        UIManager:close(ctx.active_metadata_notice)
                        ctx.active_metadata_notice = nil
                        if UIManager.forceRePaint then UIManager:forceRePaint() end
                    end
                end

                local picker, first_error
                local result_items = {}
                local preview_traps = {}
                for provider_index, provider in ipairs(active) do
                    logger.dbg("Metadata provider search start provider=", provider.id,
                        " index=", provider_index, " total=", #active)
                    local trap_widget = picker or ctx.active_metadata_notice
                    local completed, result, err = Trapper:dismissableRunInSubprocess(
                        function()
                            local Client = require(provider.module)
                            local works, search_err = Client.search(provider.credential, query)
                            if cover_only or not works then return works, search_err end
                            local work
                            for _i, candidate in ipairs(works) do
                                if candidate.exact_edition then
                                    work = candidate
                                    break
                                end
                            end
                            -- ponytail: expand the closest work only; batch lookups if ambiguity matters.
                            work = work or Match.best(works, query)
                            local editions, editions_err = Client.editions(
                                provider.credential, work)
                            if not editions then return nil, editions_err end
                            return { work = work, editions = editions, works = #works }
                        end,
                        trap_widget
                    )
                    if trap_widget then trap_widget.dismiss_callback = nil end
                    if not completed then
                        logger.dbg("Metadata provider search cancelled provider=", provider.id,
                            " index=", provider_index, " total=", #active)
                        close_notice()
                        return
                    end
                    if result == nil and err == nil then err = { kind = "network" } end

                    local works = cover_only and result or nil
                    local work = not cover_only and type(result) == "table"
                        and result.work or nil
                    local editions = work and result.editions or nil
                    local batch = {}
                    if works then
                        for _i, found_work in ipairs(works) do
                            found_work._provider = provider.id
                            if type(found_work.exact_edition) == "table" then
                                found_work.exact_edition._provider = provider.id
                            end
                        end
                        batch = work_picker_items(works)
                    elseif work and editions then
                        work._provider = provider.id
                        for _i, edition in ipairs(editions) do
                            edition._provider = provider.id
                        end
                        batch = edition_picker_items(work, editions)
                    end

                    logger.dbg("Metadata provider search complete provider=", provider.id,
                        " works=", cover_only and #batch
                            or type(result) == "table" and result.works or 0,
                        " results=", #batch,
                        " status=", result and "ok"
                            or tostring(type(err) == "table" and err.kind or "error"))

                    local had_picker = picker ~= nil
                    if not result and type(err) == "table" and err.kind ~= "no_match"
                            and not first_error then
                        err.provider = provider.id
                        first_error = err
                    end

                    local title = work_picker_title(#active - provider_index, #active)
                    if had_picker then
                        logger.dbg("Metadata results append start provider=", provider.id,
                            " items=", #batch)
                        local added = picker:addItems(batch, title)
                        if not added then
                            logger.dbg("Metadata results closed while loading provider=",
                                provider.id)
                            return
                        end
                        logger.dbg("Metadata results appended provider=", provider.id,
                            " added=", #batch, " total=", #result_items)
                    elseif #batch > 0 then
                        if replace_callback then
                            replace_callback()
                            replace_callback = nil
                        end
                        if cover_only and #active == 1 and works[1].exact_edition then
                            select_work(editor, draft, works[1], true, false, only_key)
                            close_notice()
                            return
                        end
                        for _i, item in ipairs(batch) do
                            result_items[#result_items + 1] = item
                        end
                        picker = show_results_picker(
                            editor, draft, result_items, cover_only, title,
                            cover_only and function(item)
                                select_work(editor, draft, item.work, true, nil, only_key)
                            end or function(item)
                                apply_provider_selection(
                                    editor, item.work, item.edition, false, only_key)
                            end,
                            preview_traps, only_key)
                        logger.dbg("Metadata results opened provider=", provider.id,
                            " results=", #result_items,
                            " remaining_providers=", #active - provider_index)
                        close_notice()
                    end
                    if picker and not cover_only and #batch > 0 then
                        local trap = {}
                        local preview_items = batch
                        local preview_provider = provider.id
                        preview_traps[#preview_traps + 1] = trap
                        UIManager:scheduleIn(0, function()
                            load_result_previews(
                                picker, preview_items, trap, preview_provider)
                        end)
                    end
                end
                close_notice()
                if not picker then
                    show_metadata_error(first_error or { kind = "no_match" })
                end
            end
            if Trapper:isWrapped() then return run() end
            return Trapper:wrap(run)
        end

        run_metadata_request(_("Searching metadata…"), function()
            local works, first_error = {}, nil
            for provider_index, provider in ipairs(active) do
                logger.dbg("Metadata provider search start provider=", provider.id,
                    " index=", provider_index, " total=", #active)
                local found, err = require(provider.module)
                    .search(provider.credential, query)
                logger.dbg("Metadata provider search complete provider=", provider.id,
                    " results=", type(found) == "table" and #found or 0,
                    " status=", found and "ok"
                        or tostring(type(err) == "table" and err.kind or "error"))
                if found then
                    local found_exact = false
                    for _j, work in ipairs(found) do
                        work._provider = provider.id
                        if type(work.exact_edition) == "table" then
                            work.exact_edition._provider = provider.id
                            found_exact = true
                        end
                        works[#works + 1] = work
                    end
                    if found_exact then break end
                elseif type(err) == "table" and err.kind ~= "no_match"
                        and not first_error then
                    err.provider = provider.id
                    first_error = err
                end
            end
            if #works == 0 then
                return nil, first_error or { kind = "no_match" }
            end
            return works
        end, function(works)
            if replace_callback then replace_callback() end
            if #active == 1 and works[1] and works[1].exact_edition then
                select_work(editor, draft, works[1], cover_only, false, only_key)
            else
                local selected
                for _i, work in ipairs(works) do
                    if work.exact_edition then
                        selected = work
                        break
                    end
                end
                selected = selected or Match.best(works, query)
                if selected then
                    select_work(editor, draft, selected, cover_only,
                        selected.exact_edition == nil, only_key)
                else
                    show_metadata_error({ kind = "no_match" })
                end
            end
        end)
    end

    show_search_dialog = function(
            editor, draft, cover_only, replace_callback, only_key)
        local MultiInputDialog = require("ui/widget/multiinputdialog")
        local ZenModalClose = require("common/ui/zen_modal_close")
        local dialog
        local function close()
            UIManager:close(dialog)
            return true
        end
        local function search()
            local fields = dialog:getFields()
            local title = trim(fields[1])
            if title == "" then
                editor:showError(_("Enter a title to search metadata."))
                return
            end
            local query = { title = title, author = trim(fields[2]) }
            UIManager:close(dialog)
            UIManager:nextTick(function()
                start_hardcover_search(
                    editor, draft, query, cover_only, replace_callback, only_key)
            end)
        end
        dialog = MultiInputDialog:new{
            title = _("Search metadata"),
            fields = {
                { description = _("Title"), text = draft.title },
                { description = _("Author"), text = first_author(draft) },
            },
            buttons = {{
                { text = _("Cancel"), id = "close", callback = close },
                { text = _("Search"), is_enter_default = true, callback = search },
            }},
        }
        ZenModalClose.installDialog(dialog, close)
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    local function native_hardcover(draft, editor, only_key)
        if (metadata_config().hardcover_auto_match == false
                and trim(editor.edition_summary) ~= "")
                or trim(draft.title) == "" then
            show_search_dialog(editor, draft, nil, nil, only_key)
            return
        end
        start_hardcover_search(editor, draft, nil, nil, nil, only_key)
    end

    ctx.start_hardcover_search, ctx.show_search_dialog = start_hardcover_search, show_search_dialog
    ctx.native_hardcover = native_hardcover
end
