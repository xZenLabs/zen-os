-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

require("ffi/loadlib")
require("util") -- as luasettings does; without it a lone run of this file segfaulted on exit
describe("home notes store", function()
    local lfs = require("libs/libkoreader-lfs")
    local root
    local Store

    local function read_file(path)
        local f = assert(io.open(path, "rb"))
        local text = f:read("*a")
        f:close()
        return text
    end

    before_each(function()
        root = os.tmpname()
        os.remove(root)
        assert.is_true(lfs.mkdir(root))
        ZenSpec.replace("config/preset_store", { rootDir = function() return root end })
        ZenSpec.unload("modules/library/home/notes_store")
        Store = require("modules/library/home/notes_store")
    end)

    after_each(function()
        for _i, id in ipairs({ "notes", "lf" }) do os.remove(Store.path(id)) end
        lfs.rmdir(root .. "/notes")
        lfs.rmdir(root)
    end)

    it("keys one markdown file per instance without creating anything", function()
        assert.are.equal(root .. "/notes/notes_2.md", Store.path("notes_2"))
        assert.are.equal(root .. "/notes/a_b.md", Store.path("a/b"))
        assert.is_nil(Store.read("notes"))
        assert.is_nil(lfs.attributes(root .. "/notes"))
    end)

    it("creates the folder on first write and leaves no temporary file", function()
        assert.is_true(Store.write("notes", "hello\n"))
        assert.are.equal("hello\n", Store.read("notes"))
        assert.is_nil(lfs.attributes(Store.path("notes") .. ".tmp"))
    end)

    it("keeps CRLF line endings when saving editor text", function()
        assert.is_true(Store.write("notes", "a\r\nb\r\n"))
        assert.is_true(Store.save("notes", "a\nb\nc"))
        assert.are.equal("a\r\nb\r\nc", read_file(Store.path("notes")))
        assert.is_true(Store.write("lf", "a\n"))
        assert.is_true(Store.save("lf", "a\nb\n"))
        assert.are.equal("a\nb\n", Store.read("lf"))
    end)

    it("parses task lines", function()
        assert.are.same({ false, "milk" }, { Store.parseTask("- [ ] milk") })
        assert.are.same({ true, "eggs **now**" }, { Store.parseTask("  * [X]  eggs **now** ") })
        assert.are.same({ true, "" }, { Store.parseTask("+ [x]") })
        assert.is_nil(Store.parseTask("- [x]milk"))
        assert.is_nil(Store.parseTask("- milk"))
        assert.is_nil(Store.parseTask("[ ] milk"))
    end)

    it("toggles one line and keeps every other byte", function()
        local text = "# Shop\n- [ ] milk\n- [x] eggs\ntail"
        assert.are.equal("# Shop\n- [x] milk\n- [x] eggs\ntail", Store.toggleLine(text, 2))
        assert.are.equal("# Shop\n- [ ] milk\n- [ ] eggs\ntail", Store.toggleLine(text, 3))
        assert.are.equal("- [ ] a\r\n  - [ ] b\r\n", Store.toggleLine("- [ ] a\r\n  - [X] b\r\n", 2))
        assert.are.equal("x\n- [x] last", Store.toggleLine("x\n- [ ] last", 2))
        assert.are.equal("- [x] only", Store.toggleLine("- [ ] only", 1))
    end)

    it("refuses lines that are not tasks or changed since the build", function()
        local text = "a\n- [ ] b\n"
        assert.is_nil(Store.toggleLine(text, 1))
        assert.is_nil(Store.toggleLine(text, 3))
        assert.is_nil(Store.toggleLine(text, 9))
        assert.is_nil(Store.toggleLine(text, 2, "- [ ] c"))
        assert.are.equal("a\n- [x] b\n", Store.toggleLine(text, 2, "- [ ] b"))
        assert.are.equal("a\r\n- [x] b", Store.toggleLine("a\r\n- [ ] b", 2, "- [ ] b"))
    end)

    it("toggles a task in the file", function()
        assert.is_false(Store.toggle("notes", 1))
        assert.is_true(Store.write("notes", "- [ ] a\r\n- [ ] b"))
        assert.is_true(Store.toggle("notes", 2, "- [ ] b"))
        assert.are.equal("- [ ] a\r\n- [x] b", Store.read("notes"))
        assert.is_false(Store.toggle("notes", 2, "- [ ] b"))
    end)
end)
