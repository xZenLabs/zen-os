# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""ZenOS emulator benchmarks: corpus, orchestration, analysis and report.

Scenarios and metrics follow https://github.com/d1-m4ss/kindle_benchmark (SCENARIOS.md);
the in-process harness is zen_ui_test_driver.koplugin/zen_bench.lua.
"""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import io
import json
import math
import os
import queue
import random
import statistics
import subprocess
import sys
import threading
import time
import zipfile
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

from zen_driver import window_scale, launch, stop

SPEC_DIR = Path(__file__).parents[1]
CORPUS_CACHE = SPEC_DIR / ".cache" / "bench-corpus"
ARTIFACTS = SPEC_DIR / ".artifacts" / "benchmark"
BASELINES = ARTIFACTS / "baselines"
MOVE_MAP = Path(__file__).with_name("zen_bench_moves.py")  # the layout move, frozen
JITP = os.environ.get("ZEN_UI_BENCH_JITP")
if JITP:
    ARTIFACTS /= f"profile-{JITP}"  # a profiled run never replaces timing results
SCHEMA_VERSION = 2
CORPUS_VERSION = 2
SEED = 42
FIXTURE_TIME = 1_704_067_200
PAGING_MIN_ROOT_BOOKS = 403  # 30 transitions at the coarsest 14-per-page layout
MARKERS = ("BENCHMARK_UI_READY", "BENCHMARK_LIBRARY_READY", "BENCHMARK_COMPLETE", "BENCHMARK_FAILED")

AUTHORS = ["Ada Lovelace", "Alan Turing", "Grace Hopper", "Claude Shannon", "Donald Knuth",
           "Barbara Liskov", "Edsger Dijkstra", "Leslie Lamport", "Ursula Vance", "Isaac Moreau",
           "Octavia Reyes", "Frank Holt", "Ted Okafor", "Iain Brandt", "Vernor Quist", "Dan Ferro"]
GENRES = ["Fiction/SciFi", "Fiction/Classics", "Fiction/Mystery", "Fiction/Fantasy",
          "Nonfiction/Science", "Nonfiction/Mathematics", "Nonfiction/Philosophy", "Nonfiction/History"]
SERIES = ["Foundation Cycle", "Desert Chronicles", "Sprawl Trilogy", "Culture Saga",
          "Hollow Cantos", "Revelation Arc", "Remembrance", "The Expanse Road"]
ADJECTIVES = ["Ancient", "Silent", "Infinite", "Neural", "Digital", "Forgotten", "Synthetic",
              "Parallel", "Abstract", "Luminous", "Dark", "Deep"]
NOUNS = ["Star", "Galaxy", "Protocol", "Algorithm", "Empire", "Void", "Matrix", "Cipher",
         "Horizon", "Vector", "Engine", "Network", "Memory", "Shadow", "Circuit"]
# Flat libraries still keep a few side folders; filled in order while the root keeps >= 3/4.
FLAT_FOLDERS = (("Favorites", 12), ("To Read", 30), ("Downloads", 60))

SCENARIOS = (
    "start_to_home", "home_to_library", "library_first_render",
    "library_sequential_paging", "library_cached_paging",
    "library_folder_enter", "library_folder_back", "change_sort_mode",
    "open_book_minimal", "open_book", "reader_page_turn", "close_book",
    "open_quick_settings", "close_quick_settings", "repeated_nav",
    "zen_settings_open_first", "zen_settings_open", "zen_settings_section", "zen_settings_back",
    "zen_settings_search",
)
METRICS = (
    "wall_time_ms", "time_to_content_ms", "first_refresh_ms", "first_content_paint_ms",
    "action_cpu_ms", "tasks_ms", "repaint_ms", "lua_heap_delta_kb",
    "natural_lua_heap_kb", "rss_peak_kib", "set_dirty_calls", "refresh_count",
    "full_refreshes", "partial_refreshes", "unique_dirty_pct",
    "cumulative_dirty_screen_equivalents", "largest_single_dirty_pct",
    "actual_refresh_count", "actual_unique_dirty_pct", "live_heap_delta_kb", "modules_loaded", "load_ms",
)
REPAINT = "(repaint)"  # UIManager:_repaint in a task window
ZEN_PLUGINS = ("zenos.koplugin", "zen_ui.koplugin")
CHECKPOINTS = ("post_init_idle", "post_library_render_idle", "post_stress_idle")
TOP = 10
# Regression tolerances; see "Comparing runs" in spec/README.md for the repeat runs behind them.
WALL_PCT, HEAP_PCT, MIN_MS, MIN_MIB, NOISE_FACTOR = 0.25, 0.10, 5.0, 0.5, 3.0


# Corpus ----------------------------------------------------------------------

def _cover(title: str, author: str) -> bytes:
    from PIL import Image, ImageDraw

    digest = int(hashlib.md5(f"{title}:{author}".encode()).hexdigest(), 16)
    image = Image.new("L", (600, 800), 200 + digest % 45)
    draw = ImageDraw.Draw(image)
    draw.rectangle([20, 20, 580, 780], outline=30, width=4)
    draw.rectangle([40, 50, 560, 90], fill=40)
    shape = [150, 160, 450, 460]
    (draw.ellipse if digest % 2 else draw.rectangle)(shape, outline=50, width=3)
    draw.text((60, 600), title, fill=20)
    draw.text((60, 640), author, fill=60)
    buffer = io.BytesIO()
    image.save(buffer, "JPEG", quality=80)
    return buffer.getvalue()


def _epub(path: Path, title: str, author: str, series: str | None, index: int | None) -> None:
    series_meta = (f'<meta name="calibre:series" content="{series}"/>'
                   f'<meta name="calibre:series_index" content="{index}"/>') if series else ""
    opf = f"""<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="id" version="2.0">
 <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
  <dc:title>{title}</dc:title><dc:creator opf:role="aut">{author}</dc:creator>
  <dc:identifier id="id">zen-bench-{hashlib.sha1(title.encode()).hexdigest()}</dc:identifier>
  <dc:language>en</dc:language><meta name="cover" content="cover-image"/>{series_meta}
 </metadata>
 <manifest>
  <item id="cover-image" href="cover.jpg" media-type="image/jpeg"/>
  <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
  <item id="c2" href="c2.xhtml" media-type="application/xhtml+xml"/>
 </manifest>
 <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>"""
    paragraph = ("<p>Dirty rectangles merged, partial refreshes pulsed and the page turned with "
                 "relentless consistency while the benchmark recorded every frame it painted.</p>")

    def chapter(heading: str, paragraphs: int) -> bytes:
        return (f'<html xmlns="http://www.w3.org/1999/xhtml"><head><title>{heading}</title></head>'
                f"<body><h2>{heading}</h2>{paragraph * paragraphs}</body></html>").encode()

    members = {
        "META-INF/container.xml": b'<?xml version="1.0"?><container version="1.0" '
            b'xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
            b'<rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>'
            b"</rootfiles></container>",
        "OEBPS/content.opf": opf.encode(),
        "OEBPS/cover.jpg": _cover(title, author),
        "OEBPS/c1.xhtml": chapter(title, 3),
        # Long enough for the pinned reader_page_turn scenario (11+ pages).
        "OEBPS/c2.xhtml": chapter("The Architecture of Speed", 160),
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr(zipfile.ZipInfo("mimetype", (2024, 1, 1, 0, 0, 0)), "application/epub+zip")
        for name, body in members.items():
            info = zipfile.ZipInfo(name, (2024, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, body)
    os.utime(path, (FIXTURE_TIME, FIXTURE_TIME))


def build_corpus(corpus: str, cache: Path = CORPUS_CACHE) -> Path:
    """Return a cached deterministic `flat_N` or `hierarchical_N` library."""
    shape, count = corpus.rsplit("_", 1)
    if shape not in ("flat", "hierarchical"):
        raise ValueError(f"unknown corpus shape: {corpus}")
    root = cache / f"v{CORPUS_VERSION}" / corpus
    stamp = root / ".complete"
    if stamp.exists():
        return root
    rng = random.Random(SEED + int(count))
    side: list[str] = []
    for name, size in FLAT_FOLDERS if shape == "flat" else ():
        if len(side) + size > int(count) // 4:
            break
        side += [name] * size
    series_index = dict.fromkeys(SERIES, 1)
    for number in range(1, int(count) + 1):
        author, title = rng.choice(AUTHORS), f"{rng.choice(ADJECTIVES)} {rng.choice(NOUNS)} {number:04d}"
        series = rng.choice(SERIES) if rng.random() < 0.4 else None
        index = series_index[series] if series else None
        if series:
            series_index[series] += 1
        if shape == "flat":
            folder = side[number - 1] if number <= len(side) else ""
        else:
            folder = f"Series/{series}" if series else rng.choice(GENRES)
        _epub(root / folder / f"{author} - {title}.epub", title, author, series, index)
    stamp.touch()
    return root


def write_targets(library: Path, output: Path, limit: int = 10) -> dict:
    """Deterministic books/folders/paging root/reader book, as the upstream harness picks them."""
    def rank(path: Path) -> bytes:
        return hashlib.sha256(f"{SEED}:{path.relative_to(library)}".encode()).digest()

    books = sorted(library.rglob("*.epub"))
    folders = sorted(path for path in library.rglob("*") if path.is_dir()
                     and not any(part.startswith(".") for part in path.relative_to(library).parts))
    leaves: dict[Path, int] = {}
    for book in books:
        leaves[book.parent] = leaves.get(book.parent, 0) + 1
    targets: dict[str, object] = {
        "seed": SEED,
        "books": [str(path) for path in sorted(books, key=rank)[:limit]],
        "folders": [str(path) for path in sorted(folders, key=rank)[:limit]],
        "root_book_count": leaves.get(library, 0),
        "library_book_count": len(books),
    }
    candidates = {path: n for path, n in leaves.items() if path != library and n > targets["root_book_count"]}
    if targets["root_book_count"] < PAGING_MIN_ROOT_BOOKS and candidates:
        leaf = max(candidates, key=lambda path: (candidates[path], rank(path)))
        targets.update(paging_root=str(leaf), paging_root_book_count=candidates[leaf])
    if books:
        sized = sorted((path.stat().st_size, path) for path in books)
        median = sized[len(sized) // 2][0]
        targets["reader_book"] = str(min(sized, key=lambda item: (abs(item[0] - median), rank(item[1])))[1])
    output.write_text(json.dumps(targets), encoding="utf-8")
    return targets


# Orchestration -----------------------------------------------------------------

def _screen_env() -> dict[str, str]:
    scale = window_scale()
    width, height = str(1236 // scale), str(1648 // scale)
    return {"EMULATE_READER_W": width, "EMULATE_READER_H": height,
            "EMULATE_READER_DPI": "300", "EMULATE_BW_SCREEN": "1"}


def prepare_home(ko_home: Path, library: Path, variant: str = "zenos") -> None:
    settings = ko_home / "settings" / "ZenOS"
    settings.mkdir(parents=True, exist_ok=True)
    path = json.dumps(str(library.resolve()))
    # Sidecars live in KO_HOME so the cached corpus is never mutated.
    disabled = ', ["plugins_disabled"] = { zenos = true, zen_ui = true }' if variant == "stock" else ""
    (ko_home / "settings.reader.lua").write_text(
        f'return {{ ["home_dir"] = {path}, ["lastdir"] = {path}, '
        f'["document_metadata_folder"] = "dir"{disabled} }}\n', encoding="utf-8")
    (settings / "config.lua").write_text(
        "return { updater = { update_auto_check = false } }\n", encoding="utf-8")


def run_process(runtime: Path, ko_home: Path, library: Path, targets: Path, profile: str,
                output: Path, log: Path, timeout: float = 300) -> dict:
    """Launch one emulator process and return its raw result with spawn-relative markers."""
    env = {
        **_screen_env(),
        "ZEN_UI_BENCH": "1",
        "ZEN_UI_BENCH_PROFILE": profile,
        "ZEN_UI_BENCH_LIBRARY": str(library.resolve()),
        "ZEN_UI_BENCH_TARGETS": str(targets),
        "ZEN_UI_BENCH_OUTPUT": str(output),
    }
    boot = output.with_name(output.name + ".boot")
    for stale in (output, boot):
        stale.unlink(missing_ok=True)
    # Early userpatches: they must be in place before the frontend and the plugins load.
    for name in ("zen_bench_requires.lua", *(["zen_bench_profiler.lua"] if JITP else [])):
        patch = ko_home / "patches" / f"1-{name.replace('_', '-')}"
        patch.parent.mkdir(parents=True, exist_ok=True)
        patch.write_bytes((runtime / "plugins" / "zen_ui_test_driver.koplugin" / name).read_bytes())
    started = time.monotonic_ns()
    process = launch(runtime, ko_home, ko_home / "bench.sock", env_overrides=env,
                     initialize_settings=False, capture_output=True)
    lines: queue.Queue[str | None] = queue.Queue()

    def pump() -> None:
        for line in process.stdout:
            lines.put(line)
        lines.put(None)

    threading.Thread(target=pump, daemon=True).start()
    markers: dict[str, float] = {}
    deadline = time.monotonic() + timeout
    log.parent.mkdir(parents=True, exist_ok=True)
    with log.open("w", encoding="utf-8") as sink:
        while time.monotonic() < deadline:
            try:
                line = lines.get(timeout=0.25)
            except queue.Empty:
                continue
            if line is None:
                break
            sink.write(line)
            name = line.strip()[1:-1]
            if name in MARKERS:
                markers[name.lower()] = (time.monotonic_ns() - started) / 1e6
        else:
            stop(process)
            raise TimeoutError(f"benchmark process exceeded {timeout}s; log: {log}")
    returncode = process.wait(timeout=30)
    if not output.exists():
        raise RuntimeError(f"benchmark wrote no result (exit {returncode}); log: {log}")
    data = json.loads(output.read_text(encoding="utf-8"))
    data["boot"] = json.loads(boot.read_text(encoding="utf-8")) if boot.exists() else {}
    data["boot"]["requires"] = _tag_loads(data["boot"].get("requires"), runtime, ko_home)
    data["late_requires"] = _tag_loads(data.get("late_requires"), runtime, ko_home)
    for scenario in (data.get("scenarios") or {}).values():
        for iteration in scenario.get("iterations") or []:
            if iteration.get("requires"):
                iteration["requires"] = _tag_loads(iteration["requires"], runtime, ko_home)
    library_ready = markers.get("benchmark_library_ready")
    data["process"] = {
        "returncode": returncode,
        "spawn_to_ui_ready_ms": markers.get("benchmark_ui_ready"),
        # Without the harness's own stop after the first screen (boot log, forced GC, idle drain).
        "spawn_to_library_ready_ms": library_ready and library_ready - (data.get("harness_pause_ms") or 0),
        "spawn_to_complete_ms": markers.get("benchmark_complete"),
        "clock": "python time.monotonic_ns",
    }
    return data


def _tag_loads(entries: list | None, runtime: Path, ko_home: Path) -> list:
    """Load-log rows as [name, kind, at_us, total_us, own_us, ok, zen], with run-specific paths removed."""
    roots = [runtime / "plugins" / plugin for plugin in ZEN_PLUGINS]
    tagged = []
    for name, kind, *numbers in entries or []:
        if kind == "require":
            zen = any((root / f"{name}.lua").is_file() for root in roots)
        else:
            zen = any(f"{plugin}/" in name for plugin in ZEN_PLUGINS)
            for prefix, short in ((str(ko_home.resolve()), "$KO_HOME"), (str(ko_home), "$KO_HOME"),
                                  (f"{runtime.resolve()}/", ""), (f"{runtime}/", "")):
                name = name.replace(prefix, short)
        tagged.append([name, kind, *numbers, zen])
    return tagged


# Analysis ----------------------------------------------------------------------

def stats(values: list[float]) -> dict[str, float] | None:
    if not values:
        return None
    ordered = sorted(values)

    def percentile(fraction: float) -> float:
        return ordered[max(0, math.ceil(len(ordered) * fraction) - 1)]

    return {
        "count": len(ordered), "mean": statistics.fmean(ordered), "median": statistics.median(ordered),
        "min": ordered[0], "max": ordered[-1], "p10": percentile(0.10), "p90": percentile(0.90),
        "stdev": statistics.stdev(ordered) if len(ordered) > 1 else 0.0,
    }


def rect_union(rects: list, width: int, height: int) -> tuple[int, int, int]:
    """Return (union, cumulative, largest) pixel areas of screen-clipped rectangles."""
    clipped = []
    for rect in rects:
        x, y, w, h = (int(value or 0) for value in rect[:4])
        x1, y1 = max(0, min(width, x)), max(0, min(height, y))
        x2, y2 = max(0, min(width, x + max(0, w))), max(0, min(height, y + max(0, h)))
        if x2 > x1 and y2 > y1:
            clipped.append((x1, y1, x2, y2))
    areas = [(x2 - x1) * (y2 - y1) for x1, y1, x2, y2 in clipped]
    xs = sorted({x for x1, _y1, x2, _y2 in clipped for x in (x1, x2)})
    union = 0
    for left, right in zip(xs, xs[1:]):
        spans = sorted((y1, y2) for x1, y1, x2, y2 in clipped if x1 <= left and x2 >= right)
        covered, start, end = 0, None, None
        for y1, y2 in spans:
            if end is None or y1 > end:
                covered += (end - start) if end is not None else 0
                start, end = y1, y2
            else:
                end = max(end, y2)
        covered += (end - start) if end is not None else 0
        union += (right - left) * covered
    return union, sum(areas), max(areas, default=0)


def summarize_tasks(windows: list[dict], top: int | None = None) -> list[dict]:
    """Scheduled tasks over raw windows (iterations or runs), costliest first: runs and ms per
    window, the longest single run and the earliest start."""
    rows: dict[str, list] = {}
    for window in windows:
        for label, (runs, total, longest, at) in (window or {}).items():
            row = rows.setdefault(label, [0, 0.0, 0.0, at])
            row[:] = row[0] + runs, row[1] + total, max(row[2], longest), min(row[3], at)
    count = len(windows) or 1
    out = [{"task": label, "runs": runs / count, "ms": total / count, "max_ms": longest, "at_ms": at}
           for label, (runs, total, longest, at) in rows.items() if label != REPAINT]
    return sorted(out, key=lambda row: -row["ms"])[:top]


def analyze_loads(entries: list) -> dict[str, dict]:
    """Load cost per module from a tagged load log; repeats of a name are summed."""
    modules: dict[str, dict] = {}
    for name, kind, _at, total, own, ok, zen in entries:
        row = modules.setdefault(name, {"kind": kind, "zen": zen, "count": 0, "failed": 0,
                                        "own_ms": 0.0, "total_ms": 0.0})
        row["count"] += 1
        row["failed"] += not ok
        row["own_ms"] += own / 1000
        row["total_ms"] += total / 1000
    return modules


def load_totals(modules: dict[str, dict]) -> dict:
    def group(rows: list[dict]) -> dict:
        return {"modules": sum(row["failed"] < row["count"] for row in rows),
                "own_ms": sum(row["own_ms"] for row in rows)}

    rows = list(modules.values())
    failed = {name: row for name, row in modules.items() if row["kind"] == "require" and row["failed"]}
    return {"all": group(rows), "zenos": group([row for row in rows if row["zen"]]),
            "failed_requires": {"calls": sum(row["failed"] for row in failed.values()),
                                "ms": sum(row["own_ms"] for row in failed.values()),
                                "names": sorted(failed, key=lambda name: -failed[name]["failed"])[:5]}}


def summarize_loads(runs: list[dict[str, dict]]) -> dict:
    """Median own and cumulative load time per module across the runs' `analyze_loads` tables."""
    merged = {}
    for name in {name for modules in runs for name in modules}:
        rows = [modules[name] for modules in runs if name in modules]
        merged[name] = {**rows[0], **{key: statistics.median(row[key] for row in rows)
                                      for key in ("own_ms", "total_ms")}}
    return {"totals": load_totals(merged),
            "modules": sorted(({"name": name, **row} for name, row in merged.items()),
                              key=lambda row: -row["own_ms"])}


def analyze_iteration(iteration: dict, width: int, height: int) -> dict:
    screen = width * height
    union, cumulative, largest = rect_union(iteration.get("refresh_requests") or [], width, height)
    actual = iteration.get("actual_refreshes") or []
    actual_union = rect_union(actual, width, height)[0]
    tasks = iteration.get("tasks")
    if tasks is not None:
        iteration.update(tasks_ms=sum(entry[1] for label, entry in tasks.items() if label != REPAINT),
                         repaint_ms=tasks.get(REPAINT, (0, 0.0))[1])
    loads = iteration.get("requires") or []
    iteration.update(modules_loaded=sum(1 for row in loads if row[5]), load_ms=sum(row[4] for row in loads) / 1000)
    if union > cumulative or not 0 <= union <= screen:
        iteration.update(status="FAILED", reason="Dirty-region invariant violation")
    iteration.update(
        spatial_union_dirty_area_pixels=union,
        cumulative_dirty_area_pixels=cumulative,
        unique_dirty_pct=union / screen * 100,
        cumulative_dirty_screen_equivalents=cumulative / screen,
        largest_single_dirty_pct=largest / screen * 100,
        actual_refresh_count=len(actual),
        actual_unique_dirty_pct=actual_union / screen * 100,
    )
    return iteration


def analyze_scenario(entry: dict, width: int, height: int) -> dict:
    iterations = [analyze_iteration(it, width, height) for it in entry.get("iterations") or []]
    valid = [it for it in iterations if it.get("status") == "PASS"]
    out = {key: entry[key] for key in ("kind", "total_pages", "per_page", "requested_transitions")
           if key in entry}
    out.update(count=len(iterations), valid_count=len(valid))
    if entry.get("status"):
        out.update(status=entry["status"], reason=entry.get("reason"))
    elif not valid:
        first = iterations[0] if iterations else {}
        out.update(status=first.get("status", "FAILED"), reason=first.get("reason", "No iterations"))
    else:
        bad = next((it for it in iterations if it.get("status") != "PASS"), None)
        out.update(status="PASS", reason=bad and bad.get("reason"))
        if entry.get("kind") == "paging" and len(valid) != entry.get("requested_transitions"):
            out.update(status="FAILED", reason=out["reason"] or "Paging stopped before requested transitions")
        previous = None
        for index, it in enumerate(iterations, 1):
            frame = it.get("framebuffer_hash")
            if entry.get("kind") == "paging" and frame and frame == previous:
                out.update(status="FAILED", reason=f"Screen unchanged at transition {index} (identical framebuffer)")
                break
            previous = frame or previous
    for metric in METRICS:
        values = [it[metric] for it in valid if isinstance(it.get(metric), (int, float))]
        if values:
            out[metric] = stats(values)
    # Modes vary between iterations (every Nth partial is promoted), so keep the commonest sequence.
    sequences = Counter(tuple(entry[4] for entry in it.get("actual_refreshes") or [] if len(entry) > 4)
                        for it in valid)
    if sequences:
        modes, share = sequences.most_common(1)[0]
        out["refresh_modes"] = {"modes": list(modes), "share": share / len(valid)}
    out["tasks"] = summarize_tasks([it.get("tasks") for it in valid], 5)
    loads = [analyze_loads(it["requires"]) for it in valid if it.get("requires")]
    if loads:
        out["loads"] = summarize_loads(loads)
    return out


def analyze_run(data: dict) -> dict:
    width, height = data["screen"]["w"], data["screen"]["h"]
    memory = {name: {"forced_gc_live_heap_mib": snap["forced_gc_live_heap_kb"] / 1024,
                     "rss_peak_mib": snap["rss_peak_kib"] / 1024}
              for name, snap in (data.get("memory_checkpoints") or {}).items()}
    boot = data.get("boot") or {}
    modules = analyze_loads(boot.get("requires") or [])
    return {
        "variant": data.get("variant"),
        "run_status": data.get("run_status"),
        "failure_reason": data.get("failure_reason"),
        "screen": data["screen"],
        "process": data.get("process", {}),
        "internal_harness_to_ui_ready_ms": data.get("internal_harness_to_ui_ready_ms"),
        "paging_root": data.get("paging_root"),
        "iterations": {"warmup": data.get("iterations_warmup"), "measured": data.get("iterations_measured")},
        "boot": {"patch_to_ui_ready_ms": boot.get("patch_to_ui_ready_ms"), "tasks": boot.get("tasks") or {},
                 "loads": load_totals(modules), "modules": modules},
        "late_loads": load_totals(analyze_loads(data.get("late_requires") or [])),
        "after_boot": data.get("after_boot"),
        "after_close": data.get("after_close"),
        "memory": memory,
        "scenarios": {name: analyze_scenario(entry, width, height)
                      for name, entry in (data.get("scenarios") or {}).items()},
    }


def summarize_startup(first_run: dict, restarts: list[dict]) -> dict:
    def series(key: str) -> dict | None:
        return stats([run["process"][key] for run in restarts if run["process"].get(key) is not None])

    def heap(run: dict, checkpoint: str) -> float | None:
        snap = run.get("memory", {}).get(checkpoint)
        return snap and snap["forced_gc_live_heap_mib"]

    def heaps(checkpoint: str) -> dict | None:
        return stats([value for run in restarts if (value := heap(run, checkpoint)) is not None])

    drains = [run["after_boot"] for run in restarts if run.get("after_boot")]
    return {
        "first_run": {
            "spawn_to_ui_ready_ms": first_run["process"].get("spawn_to_ui_ready_ms"),
            "spawn_to_library_ready_ms": first_run["process"].get("spawn_to_library_ready_ms"),
            "post_init_heap_mib": heap(first_run, "post_init_idle"),
            "post_library_render_heap_mib": heap(first_run, "post_library_render_idle"),
        },
        "restart": {
            "spawn_to_ui_ready_ms": series("spawn_to_ui_ready_ms"),
            "spawn_to_library_ready_ms": series("spawn_to_library_ready_ms"),
            "post_init_heap_mib": heaps("post_init_idle"),
            "post_library_render_heap_mib": heaps("post_library_render_idle"),
        },
        "loads": summarize_loads([run["boot"]["modules"] for run in restarts if run.get("boot")]),
        "boot_tasks": summarize_tasks([run["boot"]["tasks"] for run in restarts if run.get("boot")], TOP),
        "after_boot": {"idle_ms": statistics.median(drain["idle_ms"] for drain in drains) if drains else None,
                       "tasks": summarize_tasks([drain["tasks"] for drain in drains], TOP)},
        "runs": len(restarts),
    }


def failures(results: dict) -> list[str]:
    problems = []
    for corpus, run in results.get("corpora", {}).items():
        if run.get("run_status") != "PASS":
            problems.append(f"{corpus}: run {run.get('run_status')}: {run.get('failure_reason')}")
        for name, scenario in run["scenarios"].items():
            if scenario["status"] == "FAILED":
                problems.append(f"{corpus}/{name}: {scenario.get('reason')}")
    return problems


def _ordered(scenarios: dict) -> list[str]:
    return sorted(scenarios, key=lambda name: SCENARIOS.index(name) if name in SCENARIOS else len(SCENARIOS))


def _pick(tree: dict | None, *path: str):
    for key in path:
        tree = tree.get(key) if isinstance(tree, dict) else None
    return tree


def _number(value) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def compare(results: dict, baseline: dict, wall_pct: float = WALL_PCT, heap_pct: float = HEAP_PCT,
            min_ms: float = MIN_MS) -> list[dict]:
    """One row per comparable number, flagged once it moves past its limit: the larger of the
    relative tolerance, the absolute floor and NOISE_FACTOR x the baseline's own run-to-run range."""
    rows = []

    def row(label: str, path: tuple, pct: float, floor: float) -> None:
        current, previous = _pick(results, *path), _pick(baseline, *path)
        if not (_number(current) and _number(previous)):
            return
        noise = _pick(baseline, *path[:-1], "_spread", path[-1]) or 0.0
        limit = max(abs(previous) * pct, floor, NOISE_FACTOR * noise)
        delta = current - previous
        rows.append({"label": label, "baseline": previous, "current": current, "delta": delta,
                     "noise": noise, "limit": limit,
                     "flag": "REGRESSION" if delta > limit else "improved" if delta < -limit else ""})

    for corpus, run in results.get("corpora", {}).items():
        for name in _ordered(run["scenarios"]):
            scenario = ("corpora", corpus, "scenarios", name)
            row(f"{corpus}/{name} wall ms", (*scenario, "wall_time_ms", "median"), wall_pct, min_ms)
            row(f"{corpus}/{name} content ms", (*scenario, "time_to_content_ms", "median"), wall_pct, min_ms)
            row(f"{corpus}/{name} refreshes", (*scenario, "actual_refresh_count", "median"), 0, 0.5)
            loaded = (*scenario, "modules_loaded", "median")
            if _pick(results, *loaded) or _pick(baseline, *loaded):  # most scenarios load nothing
                row(f"{corpus}/{name} modules loaded", loaded, 0, 0.5)
            row(f"{corpus}/{name} live heap KiB", (*scenario, "live_heap_delta_kb", "median"), heap_pct, MIN_MIB * 1024)
        for checkpoint in CHECKPOINTS:
            row(f"{corpus} {checkpoint.removesuffix('_idle').replace('_', '-')} heap MiB",
                ("corpora", corpus, "memory", checkpoint, "forced_gc_live_heap_mib"), heap_pct, MIN_MIB)
    for key in ("spawn_to_ui_ready_ms", "spawn_to_library_ready_ms"):
        row(f"restart {key}", ("startup", "restart", key, "median"), wall_pct, min_ms)
    for key in ("post_init_heap_mib", "post_library_render_heap_mib"):
        row(f"restart {key}", ("startup", "restart", key, "median"), heap_pct, MIN_MIB)
    for group in ("zenos", "all"):
        row(f"boot load own ms ({group})", ("startup", "loads", "totals", group, "own_ms"), wall_pct, min_ms)
    return rows


def _percent(row: dict) -> str:
    return f"{row['delta'] / row['baseline'] * 100:+.0f}%" if row["baseline"] else "new"


def regressions(results: dict, baseline: dict, **tolerances: float) -> list[str]:
    """ZenOS numbers that got slower or heavier than the baseline beyond the noise limits."""
    return [f"{row['label']}: {row['baseline']:.1f} -> {row['current']:.1f} ({_percent(row)})"
            for row in compare(results, baseline, **tolerances) if row["flag"] == "REGRESSION"]


def control_drift(results: dict, baseline: dict) -> float | None:
    """Median relative change of the stock variant's timings: how far the machine itself moved."""
    moves = [row["delta"] / row["baseline"]
             for row in compare(results.get("stock") or {}, baseline.get("stock") or {})
             if row["label"].endswith(" ms") and row["baseline"] > 0]
    return statistics.median(moves) if moves else None


def comparison_notes(results: dict, baseline: dict) -> list[str]:
    """Reasons the two runs may not be comparable."""
    env, base_env = results.get("environment", {}), baseline.get("environment", {})
    notes = [f"{key} differs: baseline {base_env.get(key, '?')}, this run {env.get(key, '?')}"
             for key in ("schema_version", "koreader", "host", "corpus_version", "iterations", "profiler")
             if env.get(key) != base_env.get(key)]
    drift = control_drift(results, baseline)
    if drift is not None:
        notes.append(f"stock control moved {drift:+.1%} (median of its timings)"
                     + ("; the machine's speed differed from the baseline runs, so timing flags are unreliable"
                        if abs(drift) > 0.10 else ""))
    return notes


def module_moves(path: Path = MOVE_MAP) -> dict[str, str]:
    """Old -> new module paths of the layout move (phase 1); empty without the map."""
    if not path.is_file():
        return {}
    spec = importlib.util.spec_from_file_location("zen_move_map", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return {old[:-4]: new[:-4] for old, new, _kind in module.MAP if old.endswith(".lua")}


def moved_name(name: str, moves: dict[str, str]) -> str:
    """A require name, or a ZenOS file path or task label (`zenos.koplugin/<path>.lua:12`), moved."""
    if name in moves:
        return moves[name]
    for plugin in ZEN_PLUGINS:
        head, sep, rest = name.partition(f"{plugin}/")
        if sep:
            path, lua, tail = rest.partition(".lua")
            return f"{head}{sep}{moves.get(path, path)}{lua}{tail}"
    return name


def align_modules(current: list[dict], baseline: list[dict], moves: dict[str, str]) -> dict:
    """Own load time per module on both sides, baseline names moved to the current layout. A name
    the current side still loads stays as it is (common/restart is now a shim at its old path)."""
    now = {row["name"]: row for row in current}
    then = {(row["name"] if row["name"] in now else moved_name(row["name"], moves)): row for row in baseline}

    def one_side(rows: dict, other: dict) -> list[dict]:
        return sorted(({"name": name, "zen": row["zen"], "own_ms": row["own_ms"]}
                       for name, row in rows.items() if name not in other), key=lambda row: -row["own_ms"])

    both = [{"name": name, "zen": row["zen"], "baseline": then[name]["own_ms"], "current": row["own_ms"],
             "noise": _pick(then[name], "_spread", "own_ms") or 0.0} for name, row in now.items() if name in then]
    return {"both": sorted(both, key=lambda row: -abs(row["current"] - row["baseline"])),
            "only_baseline": one_side(then, now), "only_current": one_side(now, then),
            "moved": sum(name != row["name"] for name, row in then.items())}


def format_comparison(results: dict, baseline: dict) -> str:
    rows = compare(results, baseline)
    width = max((len(row["label"]) for row in rows), default=10)
    lines = [f"Baseline {baseline['environment'].get('zenos_commit', '?')} "
             f"({baseline.get('runs', 1)} run(s), {baseline['environment'].get('generated', '?')})",
             *(f"note: {note}" for note in comparison_notes(results, baseline)), "",
             f"{'metric':{width}}  {'baseline':>10} {'current':>10} {'delta':>10} {'':>6} {'limit':>8} {'noise':>8}"]
    for row in rows:
        lines.append(f"{row['label']:{width}}  {row['baseline']:10.1f} {row['current']:10.1f} "
                     f"{row['delta']:+10.1f} {_percent(row):>6} {row['limit']:8.1f} {row['noise']:8.1f}  {row['flag']}")
    flagged = Counter(row["flag"] for row in rows)
    lines += ["", f"{flagged['REGRESSION']} regression(s), {flagged['improved']} improvement(s), {len(rows)} compared",
              "", *_module_section(results, baseline)]
    return "\n".join(lines)


def merge_runs(runs: list):
    """One tree from repeat runs: every number becomes its median, and each dict gains `_spread`,
    the range of its numeric children across the runs."""
    first = runs[0]
    if isinstance(first, list) and all(isinstance(run, list) for run in runs):
        # Module and task rows merge per name; any other list is the first run's.
        key = next((key for key in ("name", "task")
                    if all(isinstance(row, dict) and key in row for run in runs for row in run)), None)
        if key is None:
            return first
        groups: dict = {}
        for run in runs:
            for row in run:
                groups.setdefault(row[key], []).append(row)
        return [merge_runs(rows) for rows in groups.values()]
    if not isinstance(first, dict):
        return statistics.median(runs) if all(map(_number, runs)) else first
    merged, spread = {}, {}
    for key in first:
        values = [run[key] for run in runs if key in run]
        merged[key] = merge_runs(values)
        if len(values) > 1 and all(map(_number, values)):
            spread[key] = max(values) - min(values)
    if spread:
        merged["_spread"] = spread
    return merged


def load_baseline(ref: str | Path) -> dict:
    """A named baseline, or a results.json path, merged over its repeat runs."""
    path = Path(ref)
    if not path.is_file():
        path = BASELINES / f"{ref}.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    runs = data["runs"] if isinstance(data.get("runs"), list) else [data]
    return {**merge_runs(runs), "runs": len(runs)}


def save_baseline(name: str, results: dict, reset: bool = False) -> Path:
    """Add a run to the named baseline; repeat runs give it a measured noise range."""
    path = BASELINES / f"{name}.json"
    runs = [] if reset or not path.exists() else json.loads(path.read_text(encoding="utf-8"))["runs"]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"runs": [*runs, results]}), encoding="utf-8")
    return path


# Report ------------------------------------------------------------------------

MS, MIB, KIB, PCT = " ms", " MiB", " KiB", "%"


def _fmt(value: float | None, unit: str = "", digits: int = 1, sign: bool = False) -> str:
    if value is None:
        return "—"
    if unit == MS and abs(value) >= 1000:
        value, unit, digits = value / 1000, " s", 2
    return f"{value:{'+' if sign else ''}.{digits}f}{unit}"


def _range(low: float | None, high: float | None, unit: str = MS, digits: int = 1) -> str:
    """`7.2–8.6 ms`; the unit repeats only when the ends differ (ms vs s)."""
    if low is None or high is None:
        return "—"
    start, end = _fmt(low, unit, digits), _fmt(high, unit, digits)
    number, _sep, suffix = start.rpartition(" ")
    return f"{number}–{end}" if number and end.endswith(f" {suffix}") else f"{start}–{end}"


def _median(scenario: dict | None, metric: str = "wall_time_ms") -> float | None:
    block = scenario and scenario.get(metric)
    return block and block["median"]


def _delta(current: float | None, previous: float | None) -> str:
    if current is None or previous is None or previous == 0:
        return "—"
    return f"{(current - previous) / previous * 100:+.1f}%"


def _diff(zen: float | None, stock: float | None, unit: str = MS) -> str:
    return "—" if zen is None or stock is None else _fmt(zen - stock, unit, sign=True)


def _rows(head: str, names: list[str], cells) -> list[str]:
    """A scenario x corpus table; `cells(scenario, corpus)` renders one cell, all-empty rows drop out."""
    lines = [f"| {head} | " + " | ".join(names) + " |", "|---|" + "---:|" * len(names)]
    for scenario in SCENARIOS:
        row = [cells(scenario, corpus) for corpus in names]
        if any(cell != "—" for cell in row):
            lines.append(f"| {scenario} | " + " | ".join(row) + " |")
    return [*lines, ""]


def _stock_section(results: dict, stock: dict) -> list[str]:
    lines = ["## ZenOS vs stock KOReader (median; ZenOS / stock, Δ = ZenOS − stock, + is slower/larger)", ""]
    zen_startup, stock_startup = results.get("startup") or {}, stock.get("startup") or {}
    if zen_startup and stock_startup:
        lines += ["| Startup | ZenOS | Stock | Δ |", "|---|---:|---:|---:|"]
        for label, key, unit in (("Restart → first screen", "spawn_to_ui_ready_ms", MS),
                                 ("Restart → library", "spawn_to_library_ready_ms", MS),
                                 ("Heap after init", "post_init_heap_mib", MIB),
                                 ("Heap after library render", "post_library_render_heap_mib", MIB)):
            zen = (zen_startup["restart"].get(key) or {}).get("median")
            base = (stock_startup["restart"].get(key) or {}).get("median")
            lines.append(f"| {label} | {_fmt(zen, unit)} | {_fmt(base, unit)} | {_diff(zen, base, unit)} |")
        lines.append("")
    names = [name for name in results.get("corpora", {}) if name in stock.get("corpora", {})]
    if names:
        def versus(metric: str):
            def cell(scenario: str, corpus: str) -> str:
                zen = _median(results["corpora"][corpus]["scenarios"].get(scenario), metric)
                base = _median(stock["corpora"][corpus]["scenarios"].get(scenario), metric)
                return ("—" if zen is None and base is None
                        else f"{_fmt(zen, MS)} / {_fmt(base, MS)} ({_diff(zen, base)})")
            return cell

        lines += _rows("Wall time", names, versus("wall_time_ms"))
        lines += _rows("Time to content", names, versus("time_to_content_ms"))
        lines += ["| Live heap | " + " | ".join(names) + " |", "|---|" + "---:|" * len(names)]
        for checkpoint in CHECKPOINTS:
            cells = []
            for corpus in names:
                zen, base = ((run["memory"].get(checkpoint) or {}).get("forced_gc_live_heap_mib")
                             for run in (results["corpora"][corpus], stock["corpora"][corpus]))
                cells.append(f"{_fmt(zen, MIB)} / {_fmt(base, MIB)} ({_diff(zen, base, MIB)})")
            lines.append(f"| {checkpoint} | " + " | ".join(cells) + " |")
        lines.append("")
    return lines


def _task_table(rows: list[dict], head: str = "Task") -> list[str]:
    lines = [f"| {head} | Runs | Total | Longest | First at |", "|---|---:|---:|---:|---:|"]
    lines += [f"| `{row['task']}` | {_fmt(row['runs'], digits=1)} | {_fmt(row['ms'], MS)} | "
              f"{_fmt(row['max_ms'], MS)} | {_fmt(row['at_ms'], MS, 0)} |" for row in rows if row["ms"] >= 0.05]
    return [*lines, ""] if len(lines) > 2 else []


def _boot_section(startup: dict, stock_startup: dict, top: int) -> list[str]:
    loads = startup.get("loads") or {}
    if not loads.get("modules"):
        return []
    lines = [f"## Boot load cost ({startup['corpus']}, restart median)", "",
             "Wall time of every first `require` and every `dofile` before the first screen. "
             "Own time leaves out what the module loads itself.", "",
             "| | Modules | Own time |", "|---|---:|---:|"]
    for label, totals in (("ZenOS", loads["totals"]["zenos"]), ("ZenOS run, all", loads["totals"]["all"]),
                          ("Stock run, all", _pick(stock_startup, "loads", "totals", "all"))):
        if totals:
            lines.append(f"| {label} | {totals['modules']} | {_fmt(totals['own_ms'], MS)} |")
    failed = loads["totals"]["failed_requires"]
    lines += ["", f"Failed `require` calls: {failed['calls']} ({_fmt(failed['ms'], MS)})"
              + (": " + ", ".join(f"`{name}`" for name in failed["names"]) if failed["names"] else ""), ""]
    for label, rows in (("ZenOS module", [row for row in loads["modules"] if row["zen"]]),
                        ("Any module", loads["modules"])):
        own = sorted(rows, key=lambda row: -row["own_ms"])[:top]
        total = sorted(rows, key=lambda row: -row["total_ms"])[:top]
        lines += [f"| {label}, by own time | Own | {label}, with children | Total |", "|---|---:|---|---:|"]
        lines += [f"| `{a['name']}` | {_fmt(a['own_ms'], MS)} | `{b['name']}` | {_fmt(b['total_ms'], MS)} |"
                  for a, b in zip(own, total)]
        lines.append("")
    drain = startup.get("after_boot") or {}
    return [*lines,
            *_task_table(startup.get("boot_tasks") or [], "Scheduled task before the first screen (from process start)"),
            *_task_table(drain.get("tasks") or [], "Scheduled task after the first screen (from that screen; "
                         f"idle after {_fmt(drain.get('idle_ms'), MS, 0)})")]


def _refresh_cell(entry: dict) -> str:
    """`2: ui + full`: the commonest sequence of refresh modes, with its share when iterations differ."""
    block = entry.get("refresh_modes")
    if not block:
        return _fmt(_median(entry, "actual_refresh_count"), digits=0)
    parts = [f"{mode}×{count}" if count > 1 else mode for mode, count in Counter(block["modes"]).items()]
    share = "" if block["share"] == 1 else f" ({round(block['share'] * entry['valid_count'])}/{entry['valid_count']})"
    return f"{len(block['modes'])}: {' + '.join(parts)}{share}" if parts else f"0{share}"


def _module_section(results: dict, baseline: dict, top: int = TOP) -> list[str]:
    current, previous = _pick(results, "startup", "loads", "modules"), _pick(baseline, "startup", "loads", "modules")
    if not (current and previous):
        return []
    moves = module_moves()
    aligned = align_modules(current, previous, moves)
    source = (f"{aligned['moved']} baseline names moved through `spec/python/zen_bench_moves.py`" if moves
              else "`spec/python/zen_bench_moves.py` not found, names compared as they are")
    lines = ["## Boot load cost per module vs baseline (own time, restart median)", "",
             f"{source}; a name still loaded under its old path keeps it.", "",
             "| Modules | Count | Baseline | Now | Δ |", "|---|---:|---:|---:|---:|"]
    for label, zen in (("ZenOS, on both sides", True), ("Others, on both sides", False)):
        rows = [row for row in aligned["both"] if row["zen"] == zen]
        old, new = sum(row["baseline"] for row in rows), sum(row["current"] for row in rows)
        lines.append(f"| {label} | {len(rows)} | {_fmt(old, MS)} | {_fmt(new, MS)} | {_fmt(new - old, MS, sign=True)} |")
    for label, key, column in (("Only in baseline", "only_baseline", 0), ("Only now", "only_current", 1)):
        total = _fmt(sum(row["own_ms"] for row in aligned[key]), MS)
        cells = [total, "—"] if column == 0 else ["—", total]
        lines.append(f"| {label} | {len(aligned[key])} | {cells[0]} | {cells[1]} | |")
    lines += ["", "| Largest changes | Baseline | Now | Δ | Baseline range |", "|---|---:|---:|---:|---:|"]
    lines += [f"| `{row['name']}` | {_fmt(row['baseline'], MS, 2)} | {_fmt(row['current'], MS, 2)} | "
              f"{_fmt(row['current'] - row['baseline'], MS, 2, sign=True)} | {_fmt(row['noise'], MS, 2)} |"
              for row in aligned["both"][:top]]
    for label, key in (("Only in baseline", "only_baseline"), ("Only now", "only_current")):
        names = ", ".join(f"`{row['name']}` {_fmt(row['own_ms'], MS, 2)}" for row in aligned[key])
        lines += ["", f"{label}: {names or 'none'}"]
    return [*lines, ""]


def render_report(results: dict, baseline: dict | None = None, top: int = TOP) -> str:
    env = results["environment"]
    corpora = results.get("corpora", {})
    stock = results.get("stock") or {}
    lines = [
        "# ZenOS benchmark report", "",
        "| | |", "|---|---|",
        *(f"| {key} | {value} |" for key, value in env.items()), "",
    ]
    if baseline:
        flagged = [row for row in compare(results, baseline) if row["flag"]]
        lines += [f"Baseline: `{baseline['environment'].get('zenos_commit', '?')}` "
                  f"({baseline['environment'].get('generated', '?')}, {baseline.get('runs', 1)} run(s))", "",
                  *(f"- {note}" for note in comparison_notes(results, baseline)), ""]
        if flagged:
            lines += ["| Changed beyond noise | Baseline | Now | Δ | Limit | |", "|---|---:|---:|---:|---:|---|"]
            lines += [f"| {row['label']} | {row['baseline']:.1f} | {row['current']:.1f} | {row['delta']:+.1f} "
                      f"({_percent(row)}) | {row['limit']:.1f} | {row['flag']} |" for row in flagged]
            lines.append("")

    startup = results.get("startup")
    if startup:
        base = (baseline or {}).get("startup") or {}
        rows = (("Spawn → first screen (UI ready)", "spawn_to_ui_ready_ms", MS),
                ("Spawn → library ready (restart + navigation)", "spawn_to_library_ready_ms", MS),
                ("Live Lua heap after init", "post_init_heap_mib", MIB),
                ("Live Lua heap after library render", "post_library_render_heap_mib", MIB))
        lines += [f"## Startup ({startup['corpus']}, {startup['runs']} restarts)", "",
                  "| Metric | First run (cold) | Restart median | Restart min–max |"
                  + (" Δ vs baseline |" if baseline else ""),
                  "|---|---:|---:|---:|" + ("---:|" if baseline else "")]
        for label, key, unit in rows:
            restart = startup["restart"].get(key) or {}
            prior = ((base.get("restart") or {}).get(key) or {}).get("median")
            lines.append(f"| {label} | {_fmt(startup['first_run'].get(key), unit)} | "
                         f"{_fmt(restart.get('median'), unit)} | "
                         f"{_range(restart.get('min'), restart.get('max'), unit)} |"
                         + (f" {_delta(restart.get('median'), prior)} |" if baseline else ""))
        lines.append("")

    if stock.get("corpora") or stock.get("startup"):
        lines += _stock_section(results, stock)
    if startup:
        lines += _boot_section(startup, stock.get("startup") or {}, top)
    if baseline:
        lines += _module_section(results, baseline, top)
    if corpora:
        names = list(corpora)

        def timing(metric: str):
            def cell(scenario: str, corpus: str) -> str:
                entry = corpora[corpus]["scenarios"].get(scenario)
                if not entry:
                    return "—"
                if entry["status"] != "PASS":
                    return entry["status"]
                block = entry.get(metric)
                if not block:
                    return "—"
                text = f"{_fmt(block['median'], MS)} ({_range(block['p10'], block['p90'])})"
                prior = _pick(baseline, "corpora", corpus, "scenarios", scenario)
                return f"{text} {_delta(block['median'], _median(prior, metric))}" if baseline else text
            return cell

        lines += ["## Scenario wall time (median, p10–p90)", "", *_rows("Scenario", names, timing("wall_time_ms")),
                  "## Time to content (median, p10–p90)", "",
                  "From the action to the first refresh of at least half the screen once the result is in place.", "",
                  *_rows("Scenario", names, timing("time_to_content_ms")),
                  "## Memory checkpoints (forced-GC live Lua heap / RSS peak)", "",
                  "| Corpus | " + " | ".join(CHECKPOINTS) + " |", "|---|---:|---:|---:|"]
        for corpus, run in corpora.items():
            cells = [f"{_fmt(snap['forced_gc_live_heap_mib'], MIB)} / {_fmt(snap['rss_peak_mib'], MIB, 0)}"
                     if (snap := run["memory"].get(name)) else "—" for name in CHECKPOINTS]
            lines.append(f"| {corpus} | " + " | ".join(cells) + " |")
        lines.append("")
        for corpus, run in corpora.items():
            late = _pick(run, "late_loads", "failed_requires") or {}
            lines += [f"## {corpus}", "",
                      f"Run {run['run_status']}; screen {run['screen']['w']}×{run['screen']['h']}; "
                      f"{run['iterations']['warmup']} warm-ups + {run['iterations']['measured']} measured; "
                      f"spawn → UI ready {_fmt(run['process'].get('spawn_to_ui_ready_ms'), MS, 0)}"
                      + (f"; paging root `{Path(run['paging_root']).name}`" if run.get("paging_root") else "")
                      + (f"; {late['calls']} failed `require` calls after boot ({_fmt(late['ms'], MS)}): "
                         + ", ".join(f"`{name}`" for name in late["names"]) if late.get("calls") else ""),
                      "",
                      "| Scenario | Status | n | Wall median | min | p90 | To content | Action CPU | Tasks | Paint | "
                      "Refreshes | Refreshed area | setDirty | Heap Δ |",
                      "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---|---:|---:|---:|"]
            ordered = [(name, run["scenarios"][name]) for name in _ordered(run["scenarios"])]
            for name, entry in ordered:
                wall = entry.get("wall_time_ms") or {}
                lines.append(" | ".join([
                    f"| {name}", entry["status"], f"{entry['valid_count']}/{entry['count']}",
                    _fmt(wall.get("median"), MS), _fmt(wall.get("min"), MS), _fmt(wall.get("p90"), MS),
                    _fmt(_median(entry, "time_to_content_ms"), MS),
                    _fmt(_median(entry, "action_cpu_ms"), MS),
                    _fmt(_median(entry, "tasks_ms"), MS),
                    _fmt(_median(entry, "repaint_ms"), MS),
                    _refresh_cell(entry),
                    _fmt(_median(entry, "actual_unique_dirty_pct"), PCT),
                    _fmt(_median(entry, "set_dirty_calls"), digits=0),
                    _fmt(_median(entry, "lua_heap_delta_kb"), KIB, 0),
                ]) + " |")
            lines.append("")
            costly = [(name, row) for name, entry in ordered
                      for row in (entry.get("tasks") or [])[:2] if row["ms"] >= 0.5]
            if costly:
                lines += ["| Scenario | Costliest scheduled tasks, per iteration | Runs | Total | Longest |",
                          "|---|---|---:|---:|---:|"]
                lines += [f"| {name} | `{row['task']}` | {_fmt(row['runs'], digits=1)} | {_fmt(row['ms'], MS)} | "
                          f"{_fmt(row['max_ms'], MS)} |" for name, row in costly]
                lines.append("")
            loading = [(name, entry) for name, entry in ordered
                       if _median(entry, "load_ms") or _median(entry, "live_heap_delta_kb") is not None]
            if loading:
                lines += ["| Scenario | Modules loaded (ZenOS / all) | Load time | Live heap Δ | Costliest loads |",
                          "|---|---:|---:|---:|---|"]
                for name, entry in loading:
                    totals = _pick(entry, "loads", "totals") or {}
                    costliest = ", ".join(f"`{row['name']}` {_fmt(row['own_ms'], MS)}"
                                          for row in (_pick(entry, "loads", "modules") or [])[:3])
                    lines.append(f"| {name} | {_pick(totals, 'zenos', 'modules') or 0} / "
                                 f"{_pick(totals, 'all', 'modules') or 0} | {_fmt(_median(entry, 'load_ms'), MS)} | "
                                 f"{_fmt(_median(entry, 'live_heap_delta_kb'), KIB, 0)} | {costliest} |")
                lines.append("")
            drain = run.get("after_close") or {}
            lines += _task_table(summarize_tasks([drain.get("tasks")], 5),
                                 f"Scheduled task after closing a book (idle {_fmt(drain.get('idle_ms'), MS, 0)})")
    notes = [f"- {corpus}/{name}: {entry['status']} — {entry.get('reason')}"
             for corpus, run in corpora.items() for name, entry in run["scenarios"].items()
             if entry["status"] != "PASS" or entry.get("reason")]
    if notes:
        lines += ["## Failures and unsupported scenarios", "", *notes, ""]
    return "\n".join(lines)


def environment(runtime: Path) -> dict[str, str]:
    def git(*args: str) -> str:
        result = subprocess.run(["git", *args], cwd=SPEC_DIR, capture_output=True, text=True)
        return result.stdout.strip() or "?"

    rev = runtime / "git-rev"
    return {
        "generated": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "zenos_commit": git("rev-parse", "--short", "HEAD") + (" (dirty)" if git("status", "--porcelain") != "?" else ""),
        "koreader": rev.read_text().strip() if rev.exists() else "?",
        "host": f"{sys.platform} {os.uname().machine}",
        "load_average": f"{os.getloadavg()[0]:.1f}",  # at the start; a busy machine inflates every timing
        "iterations": f"{os.environ.get('ZEN_UI_BENCH_WARMUP', '2')}+{os.environ.get('ZEN_UI_BENCH_MEASURE', '10')}",
        "corpus_version": str(CORPUS_VERSION),
        "schema_version": str(SCHEMA_VERSION),
        **({"profiler": JITP} if JITP else {}),
    }


def write_report(results: dict, out_dir: Path = ARTIFACTS, baseline: str | Path | None = None,
                 top: int = TOP) -> Path:
    """Write results.json and REPORT.md; `baseline` is a name or a results.json path."""
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "results.json").write_text(json.dumps(results, indent=1), encoding="utf-8")
    report = out_dir / "REPORT.md"
    report.write_text(render_report(results, load_baseline(baseline) if baseline else None, top), encoding="utf-8")
    return report


def profile_summary(folded: Path, top: int = 25) -> str:
    """Self and inclusive sample counts per frame from a ZEN_UI_BENCH_JITP folded-stack file."""
    inclusive: Counter[str] = Counter()
    leaf: Counter[str] = Counter()
    total = 0
    for line in folded.read_text().splitlines():
        stack, _sep, samples = line.rpartition(" ")
        frames = [frame.split("koreader/", 1)[-1] for frame in stack.split(";")]
        total += int(samples)
        leaf[frames[-1]] += int(samples)
        for frame in set(frames):
            inclusive[frame] += int(samples)
    lines = [f"{total} samples (1 ms)", "", "inclusive  self  frame"]
    for frame, count in inclusive.most_common(top):
        lines.append(f"{count / total:9.1%} {leaf[frame] / total:5.1%}  {frame}")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="Re-render a report, keep or compare a baseline, or summarize a profile")
    parser.add_argument("results", type=Path, nargs="?", default=ARTIFACTS / "results.json",
                        help="results.json (default: the last run), or a .folded profile")
    parser.add_argument("--baseline", help="baseline name or results.json for the report's delta columns")
    parser.add_argument("--save", metavar="NAME", help="add this run to the named baseline")
    parser.add_argument("--reset", action="store_true", help="with --save: drop the baseline's earlier runs")
    parser.add_argument("--compare", metavar="NAME", help="print deltas against a baseline; exit 1 on a regression")
    parser.add_argument("--output", type=Path, default=ARTIFACTS)
    parser.add_argument("--top", type=int, help="rows per ranking (default 10; 25 for a profile)")
    args = parser.parse_args()
    if args.results.suffix == ".folded":
        print(profile_summary(args.results, args.top or 25))
        return 0
    results = json.loads(args.results.read_text(encoding="utf-8"))
    if args.save:
        print(save_baseline(args.save, results, args.reset))
    elif args.compare:
        baseline = load_baseline(args.compare)
        print(format_comparison(results, baseline))
        return 1 if regressions(results, baseline) else 0
    else:
        print(write_report(results, args.output, args.baseline, args.top or TOP))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
