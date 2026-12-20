-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local lfs = require("libs/libkoreader-lfs")

describe("files", function()
    local Files, root

    local function write(path)
        local file = assert(io.open(path, "wb"))
        file:write("x")
        file:close()
    end

    before_each(function()
        package.loaded["common/core/files"] = nil
        Files = require("common/core/files")
        root = os.tmpname()
        os.remove(root)
        assert(lfs.mkdir(root))
    end)

    after_each(function()
        os.execute(("rm -rf %q"):format(root))
    end)

    it("removes a tree, and a missing path counts as removed", function()
        assert(Files.make_dirs(root .. "/a/b/c"))
        write(root .. "/a/b/c/file")
        write(root .. "/a/top")

        assert.is_true(Files.remove_tree(root .. "/a"))
        assert.is_nil(lfs.attributes(root .. "/a"))
        assert.is_true(Files.remove_tree(root .. "/a"))
    end)

    it("removes a link to a folder without emptying the folder", function()
        assert(lfs.mkdir(root .. "/kept"))
        write(root .. "/kept/file")
        assert(lfs.mkdir(root .. "/tree"))
        assert(lfs.link(root .. "/kept", root .. "/tree/link", true))

        assert.is_true(Files.remove_tree(root .. "/tree"))
        assert.is_nil(lfs.attributes(root .. "/tree"))
        assert.are.equal("file", lfs.attributes(root .. "/kept/file", "mode"))
    end)

    it("makes missing parents and accepts a folder that exists", function()
        assert.is_true(Files.make_dirs(root .. "/x/y"))
        assert.is_true(Files.make_dirs(root .. "/x/y"))
        assert.is_true(Files.is_dir(root .. "/x/y"))
        write(root .. "/x/file")
        assert.is_nil((Files.make_dirs(root .. "/x/file/z")))
    end)

    it("tells a readable file from a folder or nothing", function()
        write(root .. "/file")
        assert.is_true(Files.is_readable_file(root .. "/file"))
        assert.is_false(Files.is_readable_file(root))
        assert.is_false(Files.is_readable_file(root .. "/missing"))
        assert.is_true(Files.exists(root .. "/file"))
        assert.is_false(Files.exists(root .. "/missing"))
    end)
end)
