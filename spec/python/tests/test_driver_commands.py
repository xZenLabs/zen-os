# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

import ast
from pathlib import Path
import re


PYTHON = Path(__file__).resolve().parents[1]
COMMANDS = PYTHON / "zen_ui_test_driver.koplugin" / "zen_test_commands"


def _registered() -> dict[str, list[str]]:
    main = (COMMANDS.parent / "main.lua").read_text()
    areas = re.findall(r'"(\w+)"', re.search(r"for _i, area in ipairs\(\{(.*?)\}\)", main).group(1))
    assert sorted(areas) == sorted(path.stem for path in COMMANDS.glob("*.lua") if path.stem != "helpers")
    names: dict[str, list[str]] = {}
    for area in areas:
        table = (COMMANDS / f"{area}.lua").read_text().rsplit("\nreturn {\n", 1)[1]
        for name in re.findall(r"^    (\w+) = ", table, re.M):
            names.setdefault(name, []).append(area)
    return names


def _used() -> dict[str, set[str]]:
    """Literal command names sent through `.command(...)` or a helper that forwards its argument to it."""
    trees = {path: ast.parse(path.read_text()) for path in PYTHON.rglob("*.py")}
    forwarders: dict[tuple[str, str], int] = {}  # (module, function) -> index of the forwarded name
    forwarded: set[ast.Call] = set()
    for path, tree in trees.items():
        for function in ast.walk(tree):
            if not isinstance(function, ast.FunctionDef):
                continue
            params = [arg.arg for arg in function.args.args]
            for node in ast.walk(function):
                if (_is_command(node) and isinstance(node.args[0], ast.Name)
                        and node.args[0].id in params):
                    forwarders[path.stem, function.name] = params.index(node.args[0].id)
                    forwarded.add(node)
    used: dict[str, set[str]] = {}
    for path, tree in trees.items():
        # A helper is the file's own or imported by name from another test module.
        origin = {alias.asname or alias.name: (node.module, alias.name) for node in ast.walk(tree)
                  if isinstance(node, ast.ImportFrom) for alias in node.names}
        for node in ast.walk(tree):
            helper = isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and origin.get(
                node.func.id, (path.stem, node.func.id))
            if _is_command(node) and node not in forwarded:
                kind = node.args[0]
            elif helper in forwarders:
                kind = node.args[forwarders[helper]]
            else:
                continue
            assert isinstance(kind, ast.Constant), f"{path.name}:{node.lineno}: command name not traceable"
            used.setdefault(kind.value, set()).add(path.name)
    return used


def _is_command(node: ast.AST) -> bool:
    return (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute)
            and node.func.attr == "command" and bool(node.args))


def test_driver_registers_each_command_once():
    names = _registered()
    assert {name: areas for name, areas in names.items() if len(areas) > 1} == {}
    assert len(names) >= 100


def test_every_command_the_python_side_sends_is_registered():
    used = _used()
    assert len(used) >= 90
    assert {name: files for name, files in used.items() if name not in _registered()} == {}
