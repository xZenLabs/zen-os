# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

import json
from pathlib import Path

import pytest

import zen_bench


@pytest.mark.parametrize("rects,expected", [
    ([], (0, 0, 0)),
    ([[0, 0, 10, 10]], (100, 100, 100)),
    ([[0, 0, 10, 10], [5, 5, 10, 10]], (175, 200, 100)),
    ([[0, 0, 10, 10], [0, 0, 10, 10]], (100, 200, 100)),
    ([[-5, -5, 10, 10]], (25, 25, 25)),  # clipped to the screen
    ([[95, 95, 20, 20], [0, 0, 0, 5]], (25, 25, 25)),
])
def test_rect_union(rects, expected) -> None:
    assert zen_bench.rect_union(rects, 100, 100) == expected


def test_stats_percentiles() -> None:
    result = zen_bench.stats([float(value) for value in range(10, 0, -1)])
    assert (result["median"], result["min"], result["max"]) == (5.5, 1, 10)
    assert (result["p10"], result["p90"]) == (1, 9)
    assert zen_bench.stats([]) is None


def _iteration(wall: float, frame: str = "a", status: str = "PASS", modes: tuple = ("ui",)) -> dict:
    return {"status": status, "wall_time_ms": wall, "framebuffer_hash": frame, "time_to_content_ms": wall / 2,
            "refresh_requests": [[0, 0, 50, 100, "ui", False]],
            "actual_refreshes": [[0, 0, 50, 50, mode, 1.0] for mode in modes],
            "tasks": {"(repaint)": [2, 3.0, 2.0, 0.1], "a.lua:1": [1, wall / 10, wall / 10, 0.5]}}


def test_analyze_scenario_metrics_and_frozen_frames() -> None:
    paging = {"kind": "paging", "requested_transitions": 2, "iterations": [_iteration(10, "a"), _iteration(12, "b")]}
    result = zen_bench.analyze_scenario(paging, 100, 100)
    assert result["status"] == "PASS"
    assert result["wall_time_ms"]["median"] == 11
    assert result["unique_dirty_pct"]["median"] == 50
    assert result["actual_unique_dirty_pct"]["median"] == 25

    frozen = {"kind": "paging", "requested_transitions": 2, "iterations": [_iteration(10, "a"), _iteration(12, "a")]}
    assert zen_bench.analyze_scenario(frozen, 100, 100)["status"] == "FAILED"

    short = {"kind": "paging", "requested_transitions": 3, "iterations": [_iteration(10, "a")]}
    assert zen_bench.analyze_scenario(short, 100, 100)["status"] == "FAILED"

    skipped = {"kind": "paging", "status": "UNSUPPORTED", "reason": "one page", "iterations": {}}
    assert zen_bench.analyze_scenario(skipped, 100, 100)["status"] == "UNSUPPORTED"


def test_analyze_scenario_refresh_modes_content_and_tasks() -> None:
    iterations = [_iteration(10, modes=("ui", "full")), _iteration(20, modes=("ui", "full")),
                  _iteration(30, modes=("ui", "partial"))]
    result = zen_bench.analyze_scenario({"kind": "repeated", "iterations": iterations}, 100, 100)
    assert result["refresh_modes"] == {"modes": ["ui", "full"], "share": 2 / 3}
    assert result["actual_refresh_count"]["median"] == 2
    assert result["time_to_content_ms"]["median"] == 10
    assert (result["tasks_ms"]["median"], result["repaint_ms"]["median"]) == (2, 3)
    assert result["tasks"] == [{"task": "a.lua:1", "runs": 1, "ms": 2, "max_ms": 3, "at_ms": 0.5}]
    assert zen_bench._refresh_cell(result) == "2: ui + full (2/3)"
    assert zen_bench._refresh_cell({"refresh_modes": {"modes": ["ui", "ui", "full"], "share": 1}}) == "3: ui×2 + full"


def test_summarize_tasks_averages_over_windows() -> None:
    windows = [{"a.lua:1": [2, 4.0, 3.0, 9.0], "(repaint)": [5, 1.0, 1.0, 0.0]}, {"b.lua:2": [1, 10.0, 10.0, 1.0]},
               {"a.lua:1": [1, 2.0, 2.0, 5.0]}, None]
    assert zen_bench.summarize_tasks(windows, 1) == [
        {"task": "b.lua:2", "runs": 0.25, "ms": 2.5, "max_ms": 10.0, "at_ms": 1.0}]
    assert zen_bench.summarize_tasks(windows)[1] == {
        "task": "a.lua:1", "runs": 0.75, "ms": 1.5, "max_ms": 3.0, "at_ms": 5.0}


def test_load_cost_per_module(tmp_path: Path) -> None:
    runtime, home = tmp_path / "runtime", tmp_path / "home"
    (runtime / "plugins" / "zenos.koplugin" / "common" / "core").mkdir(parents=True)
    (runtime / "plugins" / "zenos.koplugin" / "common" / "core" / "utils.lua").touch()
    log = [["device", "require", 10, 3000, 2000, True], ["common/core/utils", "require", 20, 1500, 1500, True],
           ["modules/ui/feed_view", "require", 30, 200, 200, False],
           ["modules/ui/feed_view", "require", 40, 300, 300, False],
           [f"{home}/settings/x.lua", "dofile", 50, 100, 100, False],
           ["plugins/zenos.koplugin/main.lua", "dofile", 60, 9000, 4000, True]]
    tagged = zen_bench._tag_loads(log, runtime, home)
    assert [row[0] for row in tagged if row[6]] == ["common/core/utils", "plugins/zenos.koplugin/main.lua"]
    assert tagged[4][0] == "$KO_HOME/settings/x.lua"
    modules = zen_bench.analyze_loads(tagged)
    assert modules["modules/ui/feed_view"]["failed"] == 2
    totals = zen_bench.load_totals(modules)
    assert totals["zenos"] == {"modules": 2, "own_ms": 5.5}
    assert totals["all"]["modules"] == 3
    assert totals["failed_requires"] == {"calls": 2, "ms": 0.5, "names": ["modules/ui/feed_view"]}
    slower = zen_bench.analyze_loads([["device", "require", 10, 5000, 3000, True, False]])
    merged = zen_bench.summarize_loads([modules, slower, slower])
    assert [row["name"] for row in merged["modules"][:2]] == ["plugins/zenos.koplugin/main.lua", "device"]
    assert merged["modules"][1]["own_ms"] == 3.0


def test_write_targets_narrows_paging_root_only_when_needed(tmp_path: Path) -> None:
    library = tmp_path / "lib"
    for name in ("a", "b", "c"):
        (library / "Fiction" / f"{name}.epub").parent.mkdir(parents=True, exist_ok=True)
        (library / "Fiction" / f"{name}.epub").write_bytes(b"x" * (ord(name)))
    (library / "Other" / "d.epub").parent.mkdir(parents=True)
    (library / "Other" / "d.epub").write_bytes(b"x")
    targets = zen_bench.write_targets(library, tmp_path / "targets.json")
    assert targets["paging_root"] == str(library / "Fiction")
    assert targets["root_book_count"] == 0
    assert set(targets["folders"]) == {str(library / "Fiction"), str(library / "Other")}
    assert json.loads((tmp_path / "targets.json").read_text()) == targets


def test_corpus_is_deterministic_and_cached(tmp_path: Path) -> None:
    first = zen_bench.build_corpus("hierarchical_6", tmp_path / "one")
    second = zen_bench.build_corpus("hierarchical_6", tmp_path / "two")
    names = sorted(path.relative_to(first) for path in first.rglob("*.epub"))
    assert len(names) == 6
    assert names == sorted(path.relative_to(second) for path in second.rglob("*.epub"))
    assert all((first / name).read_bytes() == (second / name).read_bytes() for name in names)
    with pytest.raises(ValueError):
        zen_bench.build_corpus("nested_5", tmp_path)


def test_flat_corpus_keeps_root_with_side_folders(tmp_path: Path) -> None:
    library = zen_bench.build_corpus("flat_200", tmp_path)
    targets = zen_bench.write_targets(library, tmp_path / "targets.json")
    assert targets["root_book_count"] == 158
    assert sorted(Path(path).name for path in targets["folders"]) == ["Favorites", "To Read"]
    assert "paging_root" not in targets


def test_report_renders_with_baseline(tmp_path: Path) -> None:
    run = {
        "run_status": "PASS", "screen": {"w": 100, "h": 100}, "process": {"spawn_to_ui_ready_ms": 300.0},
        "iterations": {"warmup": 2, "measured": 10}, "paging_root": None,
        "memory": {"post_init_idle": {"forced_gc_live_heap_mib": 20.0, "rss_peak_mib": 200.0}},
        "scenarios": {"library_first_render": zen_bench.analyze_scenario(
            {"kind": "repeated", "iterations": [_iteration(20)]}, 100, 100)},
    }
    results = {"environment": {"zenos_commit": "abc"}, "corpora": {"flat_50": run}}
    baseline = tmp_path / "baseline.json"
    baseline.write_text(json.dumps(results))
    report = zen_bench.write_report(results, tmp_path / "out", baseline).read_text()
    assert "| library_first_render | 20.0 ms (20.0–20.0 ms) +0.0% |" in report
    assert "| library_first_render | 10.0 ms (10.0–10.0 ms) +0.0% |" in report  # time to content
    assert "20.0 MiB / 200 MiB" in report
    assert "| library_first_render | PASS | 1/1 | 20.0 ms | 20.0 ms | 20.0 ms | 10.0 ms | — | 2.0 ms | 3.0 ms | 1: ui |" in report
    assert "| library_first_render | `a.lua:1` | 1.0 | 2.0 ms | 2.0 ms |" in report


def test_report_renders_boot_load_cost() -> None:
    modules = zen_bench.analyze_loads([["device", "require", 0, 3000, 2000, True, False],
                                       ["common/core/utils", "require", 0, 1500, 1500, True, True],
                                       ["nope", "require", 0, 100, 100, False, False]])
    run = {"process": {}, "memory": {"post_init_idle": {"forced_gc_live_heap_mib": 14.0}},
           "boot": {"modules": modules, "tasks": {"main.lua:9": [1, 4.0, 4.0, 300.0]}},
           "after_boot": {"idle_ms": 900.0, "tasks": {"warm.lua:3": [2, 6.0, 5.0, 520.0]}}}
    startup = {"corpus": "flat_50", **zen_bench.summarize_startup(run, [run, run])}
    assert startup["restart"]["post_init_heap_mib"]["median"] == 14.0
    report = zen_bench.render_report({"environment": {}, "startup": startup})
    assert "| Live Lua heap after init | 14.0 MiB | 14.0 MiB | 14.0–14.0 MiB |" in report
    assert "| ZenOS | 1 | 1.5 ms |" in report
    assert "Failed `require` calls: 1 (0.1 ms): `nope`" in report
    assert "| `common/core/utils` | 1.5 ms | `common/core/utils` | 1.5 ms |" in report
    assert "| `device` | 2.0 ms | `device` | 3.0 ms |" in report
    assert "| `main.lua:9` | 1.0 | 4.0 ms | 4.0 ms | 300 ms |" in report
    assert "| `warm.lua:3` | 2.0 | 6.0 ms | 5.0 ms | 520 ms |" in report


def test_regressions_respect_tolerances() -> None:
    def run(wall: float, heap: float) -> dict:
        scenario = {"wall_time_ms": {"median": wall}}
        return {"scenarios": {"close_book": scenario},
                "memory": {"post_stress_idle": {"forced_gc_live_heap_mib": heap}}}

    baseline = {"corpora": {"flat_50": run(40.0, 20.0)},
                "startup": {"restart": {"spawn_to_ui_ready_ms": {"median": 500.0}}}}
    steady = {"corpora": {"flat_50": run(48.0, 21.0)},
              "startup": {"restart": {"spawn_to_ui_ready_ms": {"median": 560.0}}}}
    assert zen_bench.regressions(steady, baseline) == []
    worse = {"corpora": {"flat_50": run(60.0, 23.0)},
             "startup": {"restart": {"spawn_to_ui_ready_ms": {"median": 700.0}}}}
    assert [problem.split(":")[0] for problem in zen_bench.regressions(worse, baseline)] == [
        "flat_50/close_book wall ms", "flat_50 post-stress heap MiB", "restart spawn_to_ui_ready_ms"]
    faster = {"corpora": {"flat_50": run(20.0, 20.0)}}
    assert [row["flag"] for row in zen_bench.compare(faster, baseline)] == ["improved", ""]


def _results(wall: float, refreshes: float = 1, stock_wall: float = 30.0) -> dict:
    def bucket(value: float) -> dict:
        scenario = {"wall_time_ms": {"median": value}, "actual_refresh_count": {"median": refreshes}}
        return {"corpora": {"flat_50": {"scenarios": {"open_book": scenario}, "memory": {}}}}

    return {"environment": {"koreader": "v1", "zenos_commit": "abc"}, **bucket(wall), "stock": bucket(stock_wall)}


def test_named_baseline_carries_run_to_run_noise(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setattr(zen_bench, "BASELINES", tmp_path)
    for wall in (40.0, 50.0, 70.0):
        path = zen_bench.save_baseline("phase0", _results(wall))
    baseline = zen_bench.load_baseline("phase0")
    assert baseline["runs"] == 3
    scenario = baseline["corpora"]["flat_50"]["scenarios"]["open_book"]
    assert (scenario["wall_time_ms"]["median"], scenario["wall_time_ms"]["_spread"]["median"]) == (50.0, 30.0)
    assert zen_bench.load_baseline(path)["runs"] == 3
    # 25% of 50 would flag 70, but the baseline's own runs ranged over 30: the limit is 3 x 30.
    assert zen_bench.regressions(_results(139.0), baseline) == []
    assert zen_bench.regressions(_results(141.0), baseline) == ["flat_50/open_book wall ms: 50.0 -> 141.0 (+182%)"]
    assert zen_bench.regressions(_results(50.0, refreshes=2), baseline) == [
        "flat_50/open_book refreshes: 1.0 -> 2.0 (+100%)"]
    zen_bench.save_baseline("phase0", _results(40.0), reset=True)
    assert zen_bench.load_baseline("phase0")["runs"] == 1
    with pytest.raises(FileNotFoundError):
        zen_bench.load_baseline("missing")


def test_comparison_reports_control_drift_and_mismatches() -> None:
    baseline = _results(50.0)
    slow_machine = _results(80.0, stock_wall=45.0)
    slow_machine["environment"]["koreader"] = "v2"
    assert zen_bench.control_drift(slow_machine, baseline) == 0.5
    notes = zen_bench.comparison_notes(slow_machine, baseline)
    assert notes[0] == "koreader differs: baseline v1, this run v2"
    assert "stock control moved +50.0%" in notes[1] and "unreliable" in notes[1]
    text = zen_bench.format_comparison(slow_machine, baseline)
    assert "REGRESSION" in text and "1 regression(s), 0 improvement(s), 2 compared" in text
    assert "unreliable" not in zen_bench.comparison_notes(_results(50.0, stock_wall=31.0), baseline)[0]


def test_scenario_loads_and_live_heap_reach_the_report() -> None:
    loads = [["modules/settings/page", "require", 0, 9000, 6000, True, True],
             ["ui/widget/menu", "require", 0, 1000, 1000, True, False],
             ["modules/ui/feed_view", "require", 0, 200, 200, False, True]]
    iteration = {**_iteration(40), "requires": loads, "live_heap_delta_kb": 900.0}
    entry = zen_bench.analyze_scenario({"kind": "repeated", "iterations": [iteration]}, 100, 100)
    assert (entry["modules_loaded"]["median"], entry["load_ms"]["median"]) == (2, 7.2)
    assert entry["loads"]["totals"]["zenos"] == {"modules": 1, "own_ms": 6.2}
    run = {"run_status": "PASS", "screen": {"w": 100, "h": 100}, "process": {}, "memory": {},
           "iterations": {"warmup": 0, "measured": 1}, "scenarios": {"zen_settings_open_first": entry}}
    report = zen_bench.render_report({"environment": {}, "corpora": {"flat_50": run}})
    assert ("| zen_settings_open_first | 1 / 2 | 7.2 ms | 900 KiB | `modules/settings/page` 6.0 ms, "
            "`ui/widget/menu` 1.0 ms, `modules/ui/feed_view` 0.2 ms |") in report
    baseline = {"corpora": {"flat_50": {"scenarios": {"zen_settings_open_first": entry}, "memory": {}}}}
    labels = [row["label"] for row in zen_bench.compare({"corpora": baseline["corpora"]}, baseline)]
    assert "flat_50/zen_settings_open_first modules loaded" in labels
    assert "flat_50/zen_settings_open_first live heap KiB" in labels


def test_moved_names_follow_the_move_map(tmp_path: Path) -> None:
    moves = {"common/utils": "common/core/utils"}
    assert zen_bench.moved_name("common/utils", moves) == "common/core/utils"
    assert zen_bench.moved_name("plugins/zenos.koplugin/common/utils.lua", moves) == \
        "plugins/zenos.koplugin/common/core/utils.lua"
    assert zen_bench.moved_name("zenos.koplugin/common/utils.lua:12", moves) == "zenos.koplugin/common/core/utils.lua:12"
    assert zen_bench.moved_name("plugins/coverbrowser.koplugin/common/utils.lua", moves).startswith("plugins/cover")
    assert zen_bench.moved_name("device", moves) == "device"
    map_file = tmp_path / "move_map.py"
    map_file.write_text('MAP = [("common/utils.lua", "common/core/utils.lua", "common"), ("a.crt", "b/a.crt", "asset")]\n')
    assert zen_bench.module_moves(map_file) == moves
    assert zen_bench.module_moves(tmp_path / "missing.py") == {}


def test_module_tables_line_up_across_the_move(tmp_path: Path, monkeypatch) -> None:
    def rows(*pairs) -> list[dict]:
        return [{"name": name, "kind": "require", "zen": name != "device", "own_ms": own, "total_ms": own}
                for name, own in pairs]

    def startup(modules: list[dict]) -> dict:
        return {"environment": {}, "startup": {"loads": {"modules": modules}}}

    monkeypatch.setattr(zen_bench, "BASELINES", tmp_path)
    for own in (1.0, 2.0, 1.5):  # repeat runs list the modules in different orders
        zen_bench.save_baseline("old", startup(rows(("modules/registry", 0.8), ("device", 3.0),
                                                    ("common/restart", 0.5), ("common/utils", own))[::-1 if own == 2 else 1]))
    baseline = zen_bench.load_baseline("old")
    merged = {row["name"]: row for row in baseline["startup"]["loads"]["modules"]}
    assert (merged["common/utils"]["own_ms"], merged["common/utils"]["_spread"]["own_ms"]) == (1.5, 1.0)
    current = rows(("common/core/utils", 2.0), ("common/restart", 0.1), ("common/core/loader", 1.0), ("device", 3.0))
    aligned = zen_bench.align_modules(current, baseline["startup"]["loads"]["modules"], {
        "common/utils": "common/core/utils", "common/restart": "common/core/restart"})
    assert [(row["name"], row["baseline"], row["current"]) for row in aligned["both"]] == [
        ("common/core/utils", 1.5, 2.0), ("common/restart", 0.5, 0.1), ("device", 3.0, 3.0)]
    assert [row["name"] for row in aligned["only_baseline"]] == ["modules/registry"]
    assert [row["name"] for row in aligned["only_current"]] == ["common/core/loader"]
    assert aligned["moved"] == 1
    monkeypatch.setattr(zen_bench, "module_moves", lambda: {"common/utils": "common/core/utils"})
    text = "\n".join(zen_bench._module_section(startup(current), baseline))
    assert "| ZenOS, on both sides | 2 | 2.0 ms | 2.1 ms | +0.1 ms |" in text
    assert "| Only in baseline | 1 | 0.8 ms | — | |" in text
    assert "| `common/core/utils` | 1.50 ms | 2.00 ms | +0.50 ms | 1.00 ms |" in text
    assert "Only now: `common/core/loader` 1.00 ms" in text
