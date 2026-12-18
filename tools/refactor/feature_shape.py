#!/usr/bin/env python3
"""One-off: every feature in modules/manifest.lua returns { apply = function(plugin) ... end }.

Rewrites the final `return <function>` of each feature file, then the call sites and spec stubs
that used the old shape (listed below, exact text). Run from the repo root; refuses to run twice.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SKIP = {"modules/library/stats"}  # a page its callers open: no apply

# file -> [(old, new, expected count)]
CALL_SITES = {
    "main.lua": [(
        '    elseif type(incompatible_check) == "function" then\n'
        "        _incompatible_plugins_restart_required = incompatible_check()\n",
        '    elseif type(incompatible_check) == "table" then\n'
        "        _incompatible_plugins_restart_required = incompatible_check.apply()\n", 1)],
    "modules/interface/quick_settings.lua": [(
        '                    local ok, apply = pcall(require, "modules/interface/app_launcher")\n'
        '                    if ok and type(apply) == "function" then apply(zen_plugin) end\n',
        '                    local ok, launcher = pcall(require, "modules/interface/app_launcher")\n'
        '                    if ok and type(launcher) == "table" then launcher.apply(zen_plugin) end\n', 1)],
    "modules/interface/reader_controls.lua": [
        ('require("modules/reader/themes")()', 'require("modules/reader/themes").apply()', 1)],
    "modules/reader/page_browser/widget.lua": [
        ('require("modules/interface/reader_controls")(_plugin_ref)',
         'require("modules/interface/reader_controls").apply(_plugin_ref)', 2)],
    "modules/settings/sections/reader_settings.lua": [
        ('require("modules/reader/highlights/names")(plugin)',
         'require("modules/reader/highlights/names").apply(plugin)', 1)],
    # Reach Home's internals through its apply function's upvalues.
    "spec/python/zen_ui_test_driver.koplugin/main.lua": [
        ('    local apply_home = require("modules/library/home")\n',
         '    local apply_home = require("modules/library/home").apply\n', 1),
        ('                or require("modules/library/home")\n',
         '                or require("modules/library/home").apply\n', 1)],
    "spec/lua/unit/library/home_cache_spec.lua": [
        ('get_home_module(require("modules/library/home"))',
         'get_home_module(require("modules/library/home").apply)', 75)],
    # Stubs standing in for a feature at one of the call sites above.
    "spec/lua/unit/main_lifecycle_spec.lua": [(
        '["modules/library/integrations/incompatible_plugins_check"] = function() return incompatible end,',
        '["modules/library/integrations/incompatible_plugins_check"] = { apply = function() return incompatible end },',
        1)],
    "spec/lua/unit/main_module_init_spec.lua": [(
        '["modules/library/integrations/incompatible_plugins_check"] = function() return false end,',
        '["modules/library/integrations/incompatible_plugins_check"] = { apply = function() return false end },', 1)],
    "spec/lua/unit/settings/sections/reader_settings_spec.lua": [(
        '        ZenSpec.replace("modules/reader/highlights/names", function(plugin)\n'
        "            highlight_names_plugin = plugin\n"
        "        end)\n",
        '        ZenSpec.replace("modules/reader/highlights/names", { apply = function(plugin)\n'
        "            highlight_names_plugin = plugin\n"
        "        end })\n", 1)],
    "spec/lua/unit/interface/quick_settings_plugin_controls_spec.lua": [(
        '        ZenSpec.replace("modules/interface/app_launcher", function(plugin)\n',
        '        ZenSpec.replace("modules/interface/app_launcher", { apply = function(plugin)\n', 1), (
        "                return true\n"
        "            end\n"
        "        end)\n"
        '        ZenSpec.replace("modules/settings/page", {\n',
        "                return true\n"
        "            end\n"
        "        end })\n"
        '        ZenSpec.replace("modules/settings/page", {\n', 1)],
}


def feature_files():
    manifest = (ROOT / "modules/manifest.lua").read_text()
    names = dict(re.findall(r'^local (\w+) = "(modules/[^"]+)"$', manifest, re.M))
    files = re.findall(r'\bfile = "(modules/[^"]+)"', manifest)
    files += [names[name] for name in re.findall(r"\bfile = ([A-Z_]+)\b", manifest)]
    return sorted(set(files) - SKIP)


def convert(path):
    text = (ROOT / (path + ".lua")).read_text()
    lines = text.split("\n")
    returns = [i for i, line in enumerate(lines) if line.startswith("return ")]
    assert returns, path
    last = returns[-1]
    line = lines[last]
    name = re.fullmatch(r"return (\w+)", line)
    if name:
        value = name.group(1)
        is_table = re.search(rf"^(local {value} = \{{|function {value}\.apply\b|{value}\.apply = )", text, re.M)
        if is_table:
            assert re.search(rf"^(function {value}\.apply\b|{value}\.apply = )", text, re.M), path
            return None
        assert re.search(rf"^\s*local function {value}\(", text, re.M), (path, value)
        assert all(not rest.strip() for rest in lines[last + 1:]), path
        lines[last] = f"return {{ apply = {value} }}"
    elif line.startswith("return function("):
        end = max(i for i, rest in enumerate(lines) if rest.strip())
        assert lines[end] == "end", (path, lines[end])
        assert not any(rest.startswith("return ") for rest in lines[last + 1:end]), path
        lines[last] = line.replace("return function(", "return { apply = function(", 1)
        lines[end] = "end }"
    else:
        assert line.startswith("return { apply = "), (path, line)
        return None
    return "\n".join(lines)


def main():
    changed = 0
    for path in feature_files():
        text = convert(path)
        if text is not None:
            (ROOT / (path + ".lua")).write_text(text)
            changed += 1
    if not changed:
        sys.exit("nothing to convert: already run")
    for path, edits in CALL_SITES.items():
        target = ROOT / path
        text = target.read_text()
        for old, new, count in edits:
            assert text.count(old) == count, (path, old)
            text = text.replace(old, new)
        target.write_text(text)
    print(f"{changed} feature files converted, {len(CALL_SITES)} files with call sites or stubs")


if __name__ == "__main__":
    main()
