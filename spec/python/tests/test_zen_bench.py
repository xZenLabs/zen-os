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
    (runtime / "plugins" / "zenos.koplugin" / "common").mkdir(parents=True)
    (runtime / "plugins" / "zenos.koplugin" / "common" / "utils.lua").touch()
    log = [["device", "require", 10, 3000, 2000, True], ["common/utils", "require", 20, 1500, 1500, True],
           ["modules/ui/feed_view", "require", 30, 200, 200, False],
           ["modules/ui/feed_view", "require", 40, 300, 300, False],
           [f"{home}/settings/x.lua", "dofile", 50, 100, 100, False],
           ["plugins/zenos.koplugin/main.lua", "dofile", 60, 9000, 4000, True]]
    tagged = zen_bench._tag_loads(log, runtime, home)
    assert [row[0] for row in tagged if row[6]] == ["common/utils", "plugins/zenos.koplugin/main.lua"]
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
                                       ["common/utils", "require", 0, 1500, 1500, True, True],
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
    assert "| `common/utils` | 1.5 ms | `common/utils` | 1.5 ms |" in report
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

