-- SPDX-License-Identifier: AGPL-3.0-only AND MIT
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- OPF editing is adapted from Rebind (MIT); see LICENSES.md.

local lfs = require("libs/libkoreader-lfs")
local Files = require("modules/library/metadata/epub/files")
local Opf = require("modules/library/metadata/epub/opf")
local Archive = require("modules/library/metadata/epub/archive")
local Sidecar = require("modules/library/metadata/epub/sidecar")
local Transaction = require("modules/library/metadata/epub/transaction")
local copy_file, ensure_free_space = Files.copy_file, Files.ensure_free_space
local ensure_writable, exists, regular_file = Files.ensure_writable, Files.exists, Files.regular_file
local remove_file, write_json = Files.remove_file, Files.write_json
local edit_opf, has_changes, normalize_draft = Opf.edit_opf, Opf.has_changes, Opf.normalize_draft
local inspect_epub, repack, same_paths = Archive.inspect_epub, Archive.repack, Archive.same_paths
local validate_stage = Archive.validate_stage
local current_hash_sidecar_fingerprint = Sidecar.current_hash_sidecar_fingerprint
local prepare_sidecar = Sidecar.prepare_sidecar
local begin_transaction, companion_payload = Transaction.begin_transaction, Transaction.companion_payload
local finish_replacement, paths = Transaction.finish_replacement, Transaction.paths
local read_companion, recover = Transaction.read_companion, Transaction.recover
local replace_live = Transaction.replace_live

local M = {}

function M.isEpub(path)
    return type(path) == "string" and path:lower():sub(-5) == ".epub"
end

function M.backupPath(path)
    return type(path) == "string" and paths(path).backup or nil
end

function M.read(path)
    if not M.isEpub(path) then return nil, "embedded metadata editing supports EPUB files only" end
    local ok, err = recover(path)
    if not ok then return nil, err end
    local inspected
    inspected, err = inspect_epub(path, false)
    if not inspected then return nil, err end
    return inspected.metadata
end

function M.write(path, draft, options)
    if not M.isEpub(path) then return nil, "embedded metadata editing supports EPUB files only" end
    local values, present, err = normalize_draft(draft)
    if not values then return nil, err end
    options = options or {}
    local snapshot_supplied = rawget(options, "sidecar_snapshot") ~= nil
    local payload
    payload, err = companion_payload(options.sidecar_snapshot)
    if not payload then return nil, err end
    local ok
    ok, err = recover(path)
    if not ok then return nil, err end
    payload.book_hash = require("util").partialMD5(path)
    payload.sidecar_fingerprint, err = current_hash_sidecar_fingerprint(path)
    if err then return nil, err end
    local artifact = paths(path)
    local allowed_existing_hash, allowed_sidecar_fingerprint
    if exists(artifact.companion) then
        local companion = { read_companion(artifact.companion) }
        if companion[2] then return nil, companion[2] end
        allowed_existing_hash = companion[3]
        allowed_sidecar_fingerprint = companion[4]
    end
    local source
    source, err = inspect_epub(path, false)
    if not source then return nil, err end
    local metadata_changed = has_changes(source.metadata, values, present)
    if not metadata_changed and not snapshot_supplied then return true end

    local source_size = lfs.attributes(path, "size") or 0
    ok, err = ensure_free_space(path, source_size * 2)
    if not ok then return nil, err end
    ok, err = ensure_writable(path)
    if not ok then return nil, err end
    source, err = inspect_epub(path, true, artifact.scratch)
    if not source then return nil, err end

    local staged_metadata
    if metadata_changed then
        local edited
        edited, err = edit_opf(source.opf_xml, values, present)
        if not edited then return nil, err end
        ok, err = repack(path, artifact.stage, source.opf_path, edited,
            artifact.scratch)
        if not ok then return nil, err end
        local staged
        staged, err = validate_stage(artifact.stage, source, values, present,
            artifact.scratch, edited)
        ok = staged ~= nil
        staged_metadata = staged and staged.metadata
    else
        ok, err = copy_file(path, artifact.stage)
        if ok then
            local stage
            stage, err = inspect_epub(artifact.stage, false)
            ok = stage ~= nil and same_paths(stage.paths, source.paths)
            staged_metadata = stage and stage.metadata
        end
    end
    if not ok then
        remove_file(artifact.stage)
        return nil, "temporary EPUB validation failed: " .. tostring(err)
    end
    ok, err = copy_file(path, artifact.backup_new)
    if not ok then
        remove_file(artifact.stage)
        remove_file(artifact.backup_new)
        return nil, "could not create EPUB backup: " .. tostring(err)
    end
    local backup_copy
    backup_copy, err = inspect_epub(artifact.backup_new, false)
    if not backup_copy or not same_paths(backup_copy.paths, source.paths) then
        remove_file(artifact.stage)
        remove_file(artifact.backup_new)
        return nil, "EPUB backup validation failed: " .. tostring(err or "entry mismatch")
    end
    ok, err = write_json(artifact.companion_new, payload)
    if not ok then
        remove_file(artifact.stage)
        remove_file(artifact.backup_new)
        remove_file(artifact.companion_new)
        return nil, err
    end

    local sidecar_ok, sidecar_update = prepare_sidecar(
        path, options.prepare_sidecar, staged_metadata, nil, artifact.stage,
        allowed_existing_hash, allowed_sidecar_fingerprint)
    if not sidecar_ok then
        remove_file(artifact.stage)
        remove_file(artifact.backup_new)
        remove_file(artifact.companion_new)
        return nil, sidecar_update
    end

    ok, err = begin_transaction(path, "write", sidecar_update, options.keep_backup)
    if not ok then
        local recovered, recovery_err = recover(path)
        return nil, recovered and tostring(err)
            or tostring(err) .. "; recovery failed: " .. tostring(recovery_err)
    end
    ok, err = replace_live(path, artifact.stage)
    if not ok then
        local recovered, recovery_err = recover(path)
        return nil, recovered and ("could not replace original EPUB: " .. tostring(err))
            or "could not replace original EPUB: " .. tostring(err)
                .. "; recovery failed: " .. tostring(recovery_err)
    end
    return finish_replacement(path, sidecar_update)
end

function M.canRestore(path)
    if not M.isEpub(path) then return false end
    local ok, err = recover(path)
    if not ok then return false, err end
    local artifact = paths(path)
    if not regular_file(artifact.backup) then return false end
    local inspected
    inspected, err = inspect_epub(artifact.backup, false)
    if not inspected then return false, err end
    local snapshot
    snapshot, err = read_companion(artifact.companion)
    if not snapshot then return false, err end
    return true
end

function M.restore(path, options)
    if not M.isEpub(path) then return nil, "embedded metadata editing supports EPUB files only" end
    options = options or {}
    local payload, err = companion_payload(options.sidecar_snapshot)
    if not payload then return nil, err end
    local ok
    ok, err = recover(path)
    if not ok then return nil, err end
    payload.book_hash = require("util").partialMD5(path)
    payload.sidecar_fingerprint, err = current_hash_sidecar_fingerprint(path)
    if err then return nil, err end

    local artifact = paths(path)
    if not regular_file(artifact.backup) then return nil, "no EPUB metadata backup is available" end
    local current_size = lfs.attributes(path, "size") or 0
    local backup_size = lfs.attributes(artifact.backup, "size") or 0
    ok, err = ensure_free_space(path, current_size + backup_size)
    if not ok then return nil, err end
    local current, backup
    current, err = inspect_epub(path, true, artifact.scratch)
    if not current then return nil, err end
    ok, err = ensure_writable(path)
    if not ok then return nil, err end
    backup, err = inspect_epub(artifact.backup, true, artifact.scratch)
    if not backup then return nil, "EPUB metadata backup is invalid: " .. tostring(err) end
    local restored_snapshot, restored_hash, restored_fingerprint
    restored_snapshot, err, restored_hash, restored_fingerprint =
        read_companion(artifact.companion)
    if not restored_snapshot then return nil, err end

    ok, err = copy_file(artifact.backup, artifact.restore_stage)
    if not ok then return nil, "could not stage EPUB restore: " .. tostring(err) end
    local restore_copy
    restore_copy, err = inspect_epub(artifact.restore_stage, false)
    if not restore_copy or not same_paths(restore_copy.paths, backup.paths) then
        remove_file(artifact.restore_stage)
        return nil, "staged EPUB restore failed validation: " .. tostring(err or "entry mismatch")
    end
    ok, err = copy_file(path, artifact.backup_new)
    if not ok then
        remove_file(artifact.restore_stage)
        remove_file(artifact.backup_new)
        return nil, "could not stage undo backup: " .. tostring(err)
    end
    local undo_copy
    undo_copy, err = inspect_epub(artifact.backup_new, false)
    if not undo_copy or not same_paths(undo_copy.paths, current.paths) then
        remove_file(artifact.restore_stage)
        remove_file(artifact.backup_new)
        return nil, "undo backup failed validation: " .. tostring(err or "entry mismatch")
    end
    ok, err = write_json(artifact.companion_new, payload)
    if not ok then
        remove_file(artifact.restore_stage)
        remove_file(artifact.backup_new)
        remove_file(artifact.companion_new)
        return nil, err
    end

    local sidecar_ok, sidecar_update = prepare_sidecar(
        path, options.prepare_sidecar, backup.metadata, restored_snapshot,
        artifact.restore_stage, restored_hash, restored_fingerprint)
    if not sidecar_ok then
        remove_file(artifact.restore_stage)
        remove_file(artifact.backup_new)
        remove_file(artifact.companion_new)
        return nil, sidecar_update
    end

    ok, err = begin_transaction(path, "restore", sidecar_update)
    if not ok then
        local recovered, recovery_err = recover(path)
        return nil, recovered and tostring(err)
            or tostring(err) .. "; recovery failed: " .. tostring(recovery_err)
    end
    ok, err = replace_live(path, artifact.restore_stage)
    if not ok then
        local recovered, recovery_err = recover(path)
        return nil, recovered and ("could not restore EPUB: " .. tostring(err))
            or "could not restore EPUB: " .. tostring(err)
                .. "; recovery failed: " .. tostring(recovery_err)
    end
    ok, err = finish_replacement(path, sidecar_update)
    if not ok then return nil, err end
    return restored_snapshot
end

return M
