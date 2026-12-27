# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

from pathlib import Path

import pytest

DOCS = Path(__file__).resolve().parents[3] / "docs"


@pytest.mark.parametrize("name", ["_meta.lua", "main.lua"])
def test_guide_shows_the_example_plugin_as_it_is(name: str) -> None:
    source = (DOCS / "examples" / "exampletimer.koplugin" / name).read_text(encoding="utf-8")
    code = source.split("\n\n", 1)[1].strip()  # without the license header
    assert f"`{name}`:\n\n```lua\n{code}\n```\n" in (DOCS / "plugin-api.md").read_text(encoding="utf-8")
