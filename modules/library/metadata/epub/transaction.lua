-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The crash-safe replace: backup and state files, the recovery marker, rollback and commit.
local ffi = require("ffi")
local Files = require("modules/library/metadata/epub/files")
local Archive = require("modules/library/metadata/epub/archive")
local Sidecar = require("modules/library/metadata/epub/sidecar")
local atomic_replace_file, copy_file, exists = Files.atomic_replace_file, Files.copy_file, Files.exists
local files_equal, move_file, read_json = Files.files_equal, Files.move_file, Files.read_json
local regular_file, remove_file, sync_directory = Files.regular_file, Files.remove_file, Files.sync_directory
local write_json = Files.write_json
local inspect_epub, same_paths = Archive.inspect_epub, Archive.same_paths
local commit_sidecar, finish_sidecar = Sidecar.commit_sidecar, Sidecar.finish_sidecar
local rollback_sidecar, validate_sidecar_update = Sidecar.rollback_sidecar, Sidecar.validate_sidecar_update

local BACKUP_SUFFIX = ".zen-metadata.bak"
local TRANSACTION_VERSION = 1

local function paths(path)
    local backup = path .. BACKUP_SUFFIX
    return {
        backup = backup,
        companion = backup .. ".json",
        stage = path .. ".zen-metadata.tmp",
        restore_stage = path .. ".zen-metadata.restore",
        backup_new = backup .. ".new",
        backup_old = backup .. ".old",
        companion_new = backup .. ".json.new",
        companion_old = backup .. ".json.old",
        marker = path .. ".zen-metadata.txn",
        marker_new = path .. ".zen-metadata.txn.new",
        marker_old = path .. ".zen-metadata.txn.old",
        live_old = path .. ".zen-metadata.live-old",
        scratch = path .. ".zen-metadata.entry",
    }
end

local function companion_payload(snapshot)
    if snapshot ~= nil and type(snapshot) ~= "table" then
        return nil, "sidecar_snapshot must be a table"
    end
    return {
        version = TRANSACTION_VERSION,
        sidecar_snapshot = snapshot or {},
    }
end

local function read_companion(path)
    if not exists(path) then return nil, "EPUB metadata backup state is missing" end
    local payload, err = read_json(path)
    if not payload then return nil, err end
    if payload.version ~= TRANSACTION_VERSION or type(payload.sidecar_snapshot) ~= "table" then
        return nil, "unsupported metadata backup state"
    end
    if payload.book_hash ~= nil and (type(payload.book_hash) ~= "string"
            or not payload.book_hash:match("^[0-9a-fA-F]+$")) then
        return nil, "unsupported metadata backup state"
    end
    if payload.sidecar_fingerprint ~= nil
            and (type(payload.sidecar_fingerprint) ~= "string"
                or not payload.sidecar_fingerprint:match("^[0-9a-fA-F]+$")) then
        return nil, "unsupported metadata backup state"
    end
    return payload.sidecar_snapshot, nil, payload.book_hash,
        payload.sidecar_fingerprint
end

local function restore_old(current, old, had_current)
    if exists(old) then
        local ok, err = remove_file(current)
        if not ok then return nil, err end
        return move_file(old, current)
    end
    if had_current == false then return remove_file(current) end
    return true
end

local function transaction_stage(artifact, marker)
    return marker.operation == "restore" and artifact.restore_stage or artifact.stage
end

local VALID_PHASES = {
    prepared = true,
    replaced = true,
    rolled_back_file = true,
    committed = true,
}

local function validate_marker(marker, path)
    if type(marker) ~= "table"
            or marker.version ~= TRANSACTION_VERSION
            or (marker.operation ~= "write" and marker.operation ~= "restore")
            or not VALID_PHASES[marker.phase]
            or type(marker.had_backup) ~= "boolean"
            or type(marker.had_companion) ~= "boolean"
            or (marker.keep_backup ~= nil
                and type(marker.keep_backup) ~= "boolean") then
        return nil, "unsupported EPUB metadata recovery marker"
    end
    local artifact = paths(path)
    return validate_sidecar_update(marker.sidecar, false, path, {
        path,
        artifact.backup,
        transaction_stage(artifact, marker),
        artifact.live_old,
    })
end

local function write_marker(path, marker)
    local artifact = paths(path)
    local ok, err = write_json(artifact.marker_new, marker)
    if not ok then return nil, err end
    if ffi.os ~= "Windows" or not exists(artifact.marker) then
        ok, err = move_file(artifact.marker_new, artifact.marker)
        if not ok then return nil, err end
        return sync_directory(path)
    end

    ok, err = remove_file(artifact.marker_old)
    if not ok then return nil, err end
    ok, err = move_file(artifact.marker, artifact.marker_old)
    if not ok then return nil, err end
    ok, err = sync_directory(path)
    if not ok then
        move_file(artifact.marker_old, artifact.marker)
        sync_directory(path)
        return nil, err
    end
    ok, err = move_file(artifact.marker_new, artifact.marker)
    if not ok then
        move_file(artifact.marker_old, artifact.marker)
        sync_directory(path)
        return nil, err
    end
    ok, err = sync_directory(path)
    if not ok then return nil, err end
    ok, err = remove_file(artifact.marker_old)
    if not ok then return nil, err end
    return sync_directory(path)
end

local function recover_marker(path)
    local artifact = paths(path)
    if not exists(artifact.marker_old) then return true end
    local ok, err
    if exists(artifact.marker) then
        local current = read_json(artifact.marker)
        if current then
            ok, err = remove_file(artifact.marker_old)
        else
            ok, err = remove_file(artifact.marker)
            if ok then ok, err = move_file(artifact.marker_old, artifact.marker) end
        end
    else
        ok, err = move_file(artifact.marker_old, artifact.marker)
    end
    if not ok then return nil, err end
    return sync_directory(path)
end

local function replace_live(path, stage)
    local ok, err = atomic_replace_file(stage, path)
    if not ok then return nil, err end
    ok, err = sync_directory(path)
    if not ok then return nil, err end
    return true
end

local function set_transaction_phase(path, phase)
    local marker, err = read_json(paths(path).marker)
    if not marker then return nil, err end
    marker.phase = phase
    return write_marker(path, marker)
end

local function finish_transaction(path, committed)
    local artifact = paths(path)
    local marker, err = read_json(artifact.marker)
    if not marker then return nil, err end
    local valid
    valid, err = validate_marker(marker, path)
    if not valid then return nil, err end

    local stage = transaction_stage(artifact, marker)
    committed = committed == true
    local sidecar_ok
    sidecar_ok, err = finish_sidecar(marker.sidecar, committed)
    if not sidecar_ok then return nil, "could not recover sidecar metadata: " .. tostring(err) end
    if committed then
        local stale_files = {
            artifact.backup_old,
            artifact.companion_old,
            artifact.backup_new,
            artifact.companion_new,
            artifact.live_old,
        }
        if marker.keep_backup == false then
            stale_files[#stale_files + 1] = artifact.backup
            stale_files[#stale_files + 1] = artifact.companion
        end
        for _i, stale in ipairs(stale_files) do
            local ok
            ok, err = remove_file(stale)
            if not ok then return nil, err end
        end
    else
        local ok
        ok, err = restore_old(artifact.backup, artifact.backup_old,
            marker.had_backup == true)
        if not ok then return nil, "could not recover metadata backup: " .. tostring(err) end
        ok, err = restore_old(artifact.companion, artifact.companion_old,
            marker.had_companion == true)
        if not ok then return nil, "could not recover metadata state: " .. tostring(err) end
        for _i, stale in ipairs({
            artifact.backup_new,
            artifact.companion_new,
        }) do
            ok, err = remove_file(stale)
            if not ok then return nil, err end
        end
        ok, err = sync_directory(path)
        if not ok then return nil, err end
    end
    local ok
    ok, err = remove_file(artifact.marker_new)
    if not ok then return nil, err end
    ok, err = remove_file(artifact.marker_old)
    if not ok then return nil, err end
    ok, err = remove_file(artifact.marker)
    if not ok then return nil, err end
    ok, err = sync_directory(path)
    if not ok then return nil, err end
    local durable_outcome = committed and "committed" or "rolled_back"
    for _i, stale in ipairs({ stage, artifact.live_old }) do
        ok, err = remove_file(stale)
        if not ok then return nil, err, durable_outcome end
    end
    ok, err = sync_directory(path)
    if not ok then return nil, err, durable_outcome end
    return true, nil, durable_outcome
end

local function rollback_replacement(path)
    local artifact = paths(path)
    local marker, err = read_json(artifact.marker)
    if not marker then return nil, err end
    local stage = transaction_stage(artifact, marker)
    local previous_path = artifact.backup
    local previous
    previous, err = inspect_epub(previous_path, true, artifact.scratch)
    if not previous then
        return nil, "replacement rollback original is invalid: " .. tostring(err)
    end

    local live_is_previous = false
    if exists(stage) then
        local attempted
        attempted, err = inspect_epub(stage, false)
        if not attempted or not same_paths(attempted.paths, previous.paths) then
            return nil, "replacement rollback attempted EPUB is invalid: "
                .. tostring(err or "entry mismatch")
        end
        if exists(path) then
            live_is_previous, err = files_equal(path, previous_path)
            if live_is_previous == nil then return nil, err end
            if not live_is_previous then
                local live_is_attempted
                live_is_attempted, err = files_equal(path, stage)
                if live_is_attempted == nil then return nil, err end
                if not live_is_attempted then
                    return nil, "replacement rollback live state is invalid"
                end
            end
        end
    elseif not regular_file(path) then
        return nil, "replacement rollback EPUB is missing"
    end

    if not live_is_previous then
        if exists(artifact.live_old) then
            local matches
            matches, err = files_equal(artifact.live_old, previous_path)
            if matches == nil then return nil, err end
            if not matches then return nil, "replacement rollback original changed" end
        else
            local copied
            copied, err = copy_file(previous_path, artifact.live_old)
            if not copied then
                return nil, "could not stage replacement rollback: " .. tostring(err)
            end
            local staged
            staged, err = inspect_epub(artifact.live_old, false)
            if not staged or not same_paths(staged.paths, previous.paths) then
                remove_file(artifact.live_old)
                return nil, "replacement rollback validation failed: "
                    .. tostring(err or "entry mismatch")
            end
            local synced
            synced, err = sync_directory(path)
            if not synced then return nil, err end
        end
        if not exists(stage) then
            local copied
            copied, err = copy_file(path, stage)
            if not copied then return nil, "could not preserve replaced EPUB: " .. tostring(err) end
            copied, err = sync_directory(path)
            if not copied then return nil, err end
            local attempted
            attempted, err = inspect_epub(stage, false)
            if not attempted or not same_paths(attempted.paths, previous.paths) then
                return nil, "replacement rollback attempted EPUB is invalid: "
                    .. tostring(err or "entry mismatch")
            end
        end
    end
    local sidecar_ok
    sidecar_ok, err = rollback_sidecar(marker.sidecar)
    if not sidecar_ok then
        return nil, "could not roll back sidecar metadata: " .. tostring(err)
    end
    local ok
    if not live_is_previous then
        ok, err = atomic_replace_file(artifact.live_old, path)
        if not ok then return nil, "could not restore original EPUB: " .. tostring(err) end
        ok, err = sync_directory(path)
        if not ok then return nil, err end
    end
    ok, err = set_transaction_phase(path, "rolled_back_file")
    if not ok then return nil, err end
    return finish_transaction(path, false)
end

local function cleanup_stale(path)
    local artifact = paths(path)
    local changed = false
    for _i, stale in ipairs({
        artifact.stage,
        artifact.restore_stage,
        artifact.backup_new,
        artifact.companion_new,
        artifact.marker_new,
        artifact.marker_old,
        artifact.scratch,
    }) do
        if exists(stale) then
            local ok, err = remove_file(stale)
            if not ok then return nil, err end
            changed = true
        end
    end
    if exists(artifact.backup_old) then
        if exists(artifact.backup) then
            local ok, err = remove_file(artifact.backup_old)
            if not ok then return nil, err end
        else
            local ok, err = move_file(artifact.backup_old, artifact.backup)
            if not ok then return nil, err end
        end
        changed = true
    end
    if exists(artifact.companion_old) then
        if exists(artifact.companion) then
            local ok, err = remove_file(artifact.companion_old)
            if not ok then return nil, err end
        else
            local ok, err = move_file(artifact.companion_old, artifact.companion)
            if not ok then return nil, err end
        end
        changed = true
    end
    if exists(artifact.live_old) then
        local ok, err
        if exists(path) then
            ok, err = remove_file(artifact.live_old)
        else
            ok, err = move_file(artifact.live_old, path)
        end
        if not ok then return nil, err end
        changed = true
    end
    if changed then return sync_directory(path) end
    return true
end

local function recover(path, force_sync)
    local artifact = paths(path)
    local marker_ok, marker_err = recover_marker(path)
    if not marker_ok then return nil, marker_err end
    if exists(artifact.marker) then
        local marker, err = read_json(artifact.marker)
        if not marker then return nil, err end
        local valid
        valid, err = validate_marker(marker, path)
        if not valid then return nil, err end
        local stage = transaction_stage(artifact, marker)
        if marker.phase == "committed" then
            local ok, outcome
            ok, err, outcome = finish_transaction(path, true)
            if ok or outcome == "committed" then return true, nil, "committed" end
            return nil, err
        end
        if marker.phase == "rolled_back_file" then
            local ok
            ok, err = finish_transaction(path, false)
            return ok, err, ok and "rolled_back" or nil
        end
        if marker.phase == "replaced"
                or exists(artifact.live_old)
                or (marker.phase == "prepared" and not exists(stage)) then
            local ok
            ok, err = rollback_replacement(path)
            return ok, err, ok and "rolled_back" or nil
        end
        local ok
        ok, err = finish_transaction(path, false)
        return ok, err, ok and "rolled_back" or nil
    end
    local ok, err = cleanup_stale(path)
    if ok and force_sync then ok, err = sync_directory(path) end
    return ok, err, ok and "clean" or nil
end

local function begin_transaction(path, operation, sidecar, keep_backup)
    local artifact = paths(path)
    local marker = {
        version = TRANSACTION_VERSION,
        operation = operation,
        phase = "prepared",
        had_backup = exists(artifact.backup),
        had_companion = exists(artifact.companion),
        keep_backup = keep_backup ~= false,
        sidecar = sidecar,
    }
    local ok, err = write_marker(path, marker)
    if not ok then
        rollback_sidecar(sidecar)
        return nil, err
    end

    if marker.had_backup then
        ok, err = move_file(artifact.backup, artifact.backup_old)
        if not ok then return nil, err end
    end
    if marker.had_companion then
        ok, err = move_file(artifact.companion, artifact.companion_old)
        if not ok then return nil, err end
    end
    ok, err = move_file(artifact.backup_new, artifact.backup)
    if not ok then return nil, err end
    ok, err = move_file(artifact.companion_new, artifact.companion)
    if not ok then return nil, err end
    return sync_directory(path)
end

local function finish_replacement(path, sidecar)
    local marked, mark_err = set_transaction_phase(path, "replaced")
    if not marked then
        local rolled, rollback_err = rollback_replacement(path)
        return nil, rolled and tostring(mark_err)
            or tostring(mark_err) .. "; rollback failed: " .. tostring(rollback_err)
    end
    local sidecar_ok, sidecar_err = commit_sidecar(sidecar)
    if not sidecar_ok then
        local rolled, rollback_err = rollback_replacement(path)
        sidecar_err = tostring(sidecar_err or "sidecar update failed")
        return nil, rolled and sidecar_err
            or sidecar_err .. "; rollback failed: " .. tostring(rollback_err)
    end
    local phase_ok, phase_err = set_transaction_phase(path, "committed")
    if not phase_ok then
        local recovered, recovery_err, outcome = recover(path)
        if recovered and outcome == "committed" then return true end
        return nil, recovered and tostring(phase_err)
            or tostring(phase_err) .. "; recovery failed: " .. tostring(recovery_err)
    end
    local finished, finish_err, outcome = finish_transaction(path, true)
    if not finished then
        if outcome == "committed" then return true end
        local recovered, recovery_err, recovered_outcome = recover(path, true)
        if recovered and (recovered_outcome == "committed"
                or recovered_outcome == "clean") then
            return true
        end
        return nil, "could not finish EPUB transaction: " .. tostring(finish_err)
            .. "; recovery failed: " .. tostring(recovery_err)
    end
    return true
end

return {
    begin_transaction = begin_transaction, companion_payload = companion_payload,
    finish_replacement = finish_replacement, paths = paths, read_companion = read_companion,
    recover = recover, replace_live = replace_live,
}
