-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Metadata editor part: providers, service calls, errors, the request runner and result labels.
return function(ctx)
    local Service = require("modules/library/metadata/service")
    local HardcoverStore = require("config/hardcover_token")
    local GoogleBooksStore = require("config/google_books_key")
    local InfoMessage = require("ui/widget/infomessage")
    local UIManager = require("ui/uimanager")
    local logger, zen_plugin = ctx.logger, ctx.zen_plugin
    local _ = require("gettext")
    local T = require("ffi/util").template

    local error_messages = {
        invalid_file = _("This file is no longer available."),
        open_book = _("Close this book before editing its metadata."),
        invalid_epub = _("This EPUB could not be read."),
        invalid_series_index = _("Series position must be a number."),
        missing_title = _("An EPUB title is required."),
        missing_language = _("An EPUB language is required."),
        sidecar_write_failed = _("The KOReader metadata override could not be saved."),
    }

    local function error_text(err, fallback)
        return error_messages[err] or fallback
    end

    local function show_error(err)
        UIManager:show(InfoMessage:new{
            text = error_text(err, _("Metadata could not be loaded.")),
        })
    end

    local function call_service(name, ...)
        local file = select(1, ...)
        logger.dbg("metadata service start operation=", name, " file=", tostring(file))
        local ok, result, err = pcall(Service[name], ...)
        if not ok then
            logger.warn("metadata service crashed operation=", name, " error=", tostring(result))
            return nil, result
        end
        if result == nil or result == false then
            logger.warn("metadata service failed operation=", name, " error=", tostring(err))
        else
            logger.dbg("metadata service complete operation=", name)
        end
        return result, err
    end

    local function resolve_file(doc_settings_or_file)
        if type(doc_settings_or_file) == "table"
                and type(doc_settings_or_file.readSetting) == "function" then
            return doc_settings_or_file:readSetting("doc_path")
        end
        return doc_settings_or_file
    end

    local trim = require("common/core/utils").trim

    local function join_parts(values, separator)
        local parts = {}
        for _i, value in ipairs(values) do
            value = trim(value)
            if value ~= "" then parts[#parts + 1] = value end
        end
        return table.concat(parts, separator or " · ")
    end

    local function metadata_config()
        local config = zen_plugin and zen_plugin.config
        return type(config) == "table" and type(config.metadata) == "table"
            and config.metadata or {}
    end

    local function open_metadata_settings()
        if not zen_plugin then
            UIManager:show(InfoMessage:new{
                text = _("Open Zen Settings > Library > Books > Metadata to configure providers."),
            })
            return
        end
        require("modules/settings/page").show(zen_plugin, {
            path = {
                { key = "_zen_settings_root", value = "library" },
                { key = "text", value = _("Books") },
                { key = "_zen_metadata_settings", value = true },
            },
        })
    end

    local function offer_metadata_settings(text)
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = text,
            cancel_text = _("Keep editing"),
            ok_text = _("Open settings"),
            ok_callback = open_metadata_settings,
        })
    end

    local providers = {
        {
            id = "hardcover",
            label = _("Hardcover"),
            module = "modules/library/metadata/hardcover",
            enabled_key = "hardcover_enabled",
            credential = HardcoverStore.get,
        },
        {
            id = "google_books",
            label = _("Google Books"),
            module = "modules/library/metadata/google_books",
            enabled_key = "google_books_enabled",
            credential = GoogleBooksStore.get,
        },
        {
            id = "open_library",
            label = _("Open Library"),
            module = "modules/library/metadata/open_library",
            enabled_key = "open_library_enabled",
        },
    }

    local providers_by_id = {}
    for _i, provider in ipairs(providers) do providers_by_id[provider.id] = provider end

    local function provider_label(id)
        return providers_by_id[id] and providers_by_id[id].label or ""
    end

    local function active_providers()
        local config = metadata_config()
        local active, missing_credential, enabled = {}, false, false
        for _i, provider in ipairs(providers) do
            if config[provider.enabled_key] ~= false then
                enabled = true
                local credential = provider.credential and provider.credential() or ""
                if not provider.credential or credential ~= "" then
                    active[#active + 1] = {
                        id = provider.id,
                        label = provider.label,
                        module = provider.module,
                        credential = credential,
                    }
                else
                    missing_credential = true
                    logger.dbg("Metadata provider skipped provider=", provider.id,
                        " reason=missing_credential")
                end
            end
        end
        return active, missing_credential, enabled
    end

    local metadata_errors = {
        offline = _("Connect to a network before searching metadata."),
        rate_limited = _("A metadata provider is rate-limiting requests. Try again later."),
        server = _("A metadata provider is unavailable right now. Try again later."),
        malformed = _("A metadata provider returned an unreadable response."),
        no_match = _("No metadata matches were found."),
        network = _("Could not reach a metadata provider."),
    }

    local function show_metadata_error(err)
        local kind = type(err) == "table" and err.kind or nil
        local provider = type(err) == "table" and provider_label(err.provider) or ""
        logger.warn("Metadata request failed provider=", provider, " kind=", tostring(kind),
            " status=", tostring(type(err) == "table" and err.status or nil),
            " retry_after=", tostring(type(err) == "table" and err.retry_after or nil))
        if kind == "unauthorized" or kind == "forbidden" then
            offer_metadata_settings(provider ~= ""
                and T(_("%1 rejected its API credential. Open metadata settings?"), provider)
                or _("A metadata provider rejected its API credential. Open metadata settings?"))
            return
        end
        UIManager:show(InfoMessage:new{
            text = metadata_errors[kind] or _("Metadata lookup failed."),
        })
    end

    local function run_metadata_request(text, task, on_success)
        local Trapper = require("ui/trapper")
        local function run()
            logger.dbg("Metadata task start:", text)
            local owns_notice = ctx.active_metadata_notice == nil
            if owns_notice then
                ctx.active_metadata_notice = InfoMessage:new{ text = text }
                UIManager:show(ctx.active_metadata_notice)
                if UIManager.forceRePaint then UIManager:forceRePaint() end
            end
            local completed, result, err = Trapper:dismissableRunInSubprocess(
                task, ctx.active_metadata_notice)
            local function close_notice()
                if owns_notice then
                    UIManager:close(ctx.active_metadata_notice)
                    ctx.active_metadata_notice = nil
                    if UIManager.forceRePaint then UIManager:forceRePaint() end
                end
            end
            if not completed then
                close_notice()
                logger.dbg("Metadata task cancelled:", text)
                return
            end
            if result == nil then
                close_notice()
                show_metadata_error(err or { kind = "network" })
                return
            end
            logger.dbg("Metadata task complete:", text)
            local ok, callback_err = pcall(on_success, result)
            close_notice()
            if not ok then
                logger.warn("Metadata result handling failed:", tostring(callback_err))
                show_metadata_error({ kind = "malformed" })
            end
        end
        if Trapper:isWrapped() then return run() end
        return Trapper:wrap(run)
    end

    local function first_author(draft)
        return type(draft.authors) == "table" and trim(draft.authors[1]) or ""
    end

    local function series_label(work)
        local name = trim(work.series_name)
        if name == "" then return "" end
        local index = trim(work.series_index)
        return index == "" and name or name .. " #" .. index
    end

    local function work_secondary(work)
        local parts = {}
        parts[#parts + 1] = provider_label(work._provider)
        if work.exact_edition then parts[#parts + 1] = _("Exact ISBN match") end
        parts[#parts + 1] = table.concat(
            type(work.authors) == "table" and work.authors or {}, ", ")
        if work.release_year then parts[#parts + 1] = work.release_year end
        parts[#parts + 1] = series_label(work)
        return join_parts(parts)
    end

    local function language_label(code)
        code = trim(code)
        if code == "" then return "" end
        local name = require("common/books/language_name").get(code)
        return name ~= code and T(_("%1 (%2)"), name, code) or code
    end

    local function edition_primary(edition)
        local value = join_parts({ edition.edition_format, edition.release_year }, ", ")
        return value ~= "" and value or _("Edition")
    end

    local function edition_detail_lines(work, edition)
        local pages = tonumber(edition.pages)
        return {
            table.concat(type(work.authors) == "table" and work.authors or {}, ", "),
            join_parts({ provider_label(edition._provider), edition_primary(edition) }),
            join_parts({
                language_label(edition.language),
                pages and T(_("%1 pages"), pages) or "",
                edition.publisher,
            }),
        }
    end

    local function edition_summary(edition)
        local summary = join_parts({ edition_primary(edition), edition.publisher })
        return summary ~= "" and summary or _("Selected edition")
    end

    ctx.error_text, ctx.show_error = error_text, show_error
    ctx.call_service, ctx.resolve_file = call_service, resolve_file
    ctx.metadata_config, ctx.offer_metadata_settings = metadata_config, offer_metadata_settings
    ctx.providers_by_id, ctx.active_providers = providers_by_id, active_providers
    ctx.show_metadata_error, ctx.run_metadata_request = show_metadata_error, run_metadata_request
    ctx.first_author, ctx.work_secondary, ctx.edition_primary = first_author, work_secondary, edition_primary
    ctx.edition_detail_lines, ctx.edition_summary = edition_detail_lines, edition_summary
end
