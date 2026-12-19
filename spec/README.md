# ZenOS tests

Run all commands from the plugin root through `./spec/run`.

- `lua` runs Busted specs with KOReader's LuaJIT and a fresh `KO_HOME`.
- `smoke` runs the deterministic Python smoke contract against the stable runtime.
- `full` runs Lua, smoke, visual golden checks, and package validation.
- `nightly-smoke` repeats the smoke contract against the latest KOReader master runtime.
- `legacy-upgrade` stages the compatibility package, enables a disabled legacy install
  through KOReader's plugin manager, and verifies both restart boundaries plus final state.
- `updater-roundtrip` installs old releases (downloaded once into `spec/.cache/releases/`), lets each
  update itself to a package built from this tree, from Home and from an open book, and checks the
  restart and first boot. Logs per case: `spec/.artifacts/updater-roundtrip/`. Not part of `full`.
- `update-goldens` is the only command allowed to replace committed PNG baselines.
- `package-check` builds the plugin and asserts that only `build.sh`'s allow-list ships,
  the paths old updaters need exist, and every internal `require` resolves.
- `bench` runs emulator benchmarks and writes `spec/.artifacts/benchmark/REPORT.md`.

## Benchmarks

`./spec/run bench` measures the scenarios and metrics of
[kindle_benchmark](https://github.com/d1-m4ss/kindle_benchmark) (`SCENARIOS.md`) against
ZenOS and stock KOReader: start/home/library navigation, first render, sequential and
cached paging, folder enter/back, sort, open/close book, reader page turn, quick settings,
repeated navigation, memory checkpoints, and restart (spawn → first screen, spawn → library).
ZenOS alone also gets Zen Settings scenarios, run last so the modules they load stay out of
every other number: the process's first open, a repeat open, entering the Library section,
back to the root (which rebuilds the tree), and a first search for "font" on a freshly opened
page (which builds the index; called without the title bar's typing debounce).

The harness (`zen_ui_test_driver.koplugin/zen_bench.lua`) runs in-process with no
socket polling; `zen_bench.py` generates deterministic synthetic corpora (cached in
`spec/.cache/bench-corpus`; `flat_N` keeps ≥ 3/4 of books in the root plus 12/30/60-book
side folders, `hierarchical_N` nests genre and series folders), orchestrates processes and aggregates. A scenario that
fails its semantic postcondition fails the test; timings never do. The emulator is
pinned to the upstream 1236×1648 @ 300 DPI framebuffer, so numbers are comparable in
shape but stay emulator-relative.

What each sample records:

| Report column | Meaning |
|---|---|
| Wall | Action, two repaint passes, then the postcondition check. Includes any background task that lands in between |
| To content | Action to the first refresh of at least half the screen issued once the postcondition holds. `—` when no such refresh happened |
| Action CPU | CPU time of the synchronous part of the action |
| Tasks | Time in UIManager scheduled tasks during the sample; the costliest are listed by `file:line` under the table |
| Paint | Time in `UIManager:_repaint` (a task that forces a repaint counts it too) |
| Refreshes | What reached the framebuffer refresh call, with its mode: `2: ui + full`. Every Nth `partial` is promoted, so the commonest sequence is shown with its share |
| Refreshed area | Share of the screen those refreshes covered |
| setDirty | `setDirty` calls: requests, which UIManager merges before refreshing |
| Heap Δ | Lua heap change over the sample, no forced collection |
| Modules loaded | First `require`s and `dofile`s during the sample, with their own time and the costliest names |
| Live heap Δ | Zen Settings only: heap after two forced collections, after the action minus before it |

Around the scenarios the harness also records:

- **Boot load cost**: an early userpatch (`zen_bench_requires.lua`) times every first
  `require` and every `dofile` up to the first screen, with own and cumulative time, and
  counts failed `require` calls. The report ranks ZenOS modules and all modules from the
  restart runs. This is load cost only: what a feature does in `apply` or `init` shows up
  in the sampling profile and the task tables.
- **Scheduled tasks**: before the first screen, in an idle wait after it, and in an idle
  wait after the last `close_book`. The wait ends when nothing is due within 1.5 s (3 s at
  most), which also keeps delayed warm-ups out of the scenarios that follow.
- **Memory checkpoints**: live Lua heap after two forced collections, at the first
  screen (`post_init_idle`), after the library render and after all scenarios.

Spawn → library ready leaves out the harness's own stop after the first screen.

| Variable | Default |
|---|---|
| `ZEN_UI_BENCH_CORPORA` | `flat_50,flat_2000,hierarchical_50,hierarchical_2000` |
| `ZEN_UI_BENCH_STARTUP_CORPUS` | last corpus |
| `ZEN_UI_BENCH_RESTARTS` | `3` |
| `ZEN_UI_BENCH_WARMUP` / `ZEN_UI_BENCH_MEASURE` | `2` / `10` |
| `ZEN_UI_BENCH_VARIANTS` | `zenos,stock` (stock disables ZenOS; adds a ZenOS vs stock section) |
| `ZEN_UI_BENCH_SAVE` | baseline name: a passing run is added to it |
| `ZEN_UI_BENCH_BASELINE` | baseline name or a `results.json`; adds Δ columns, prints the comparison and fails on a regression |
| `ZEN_UI_BENCH_JITP` | scenario name or `startup`; writes `raw/<variant>/<profile>/*.json.folded` sampled stacks |

Profiled runs are for attribution, not timing: the 1 ms sampling signal can disturb
CoverBrowser's forked extractor and the sample table counts as heap. They write to
`spec/.artifacts/benchmark/profile-<name>/` and are never saved as a baseline.
`python spec/python/zen_bench.py <file>.folded` prints inclusive/self time per frame;
the folded files also feed standard flame graph tools.

Per-process results and logs land in `raw/<variant>/<profile>/` and
`logs/<variant>/<profile>/` (e.g. `logs/stock/startup/restart_1.log`); each run clears both.

### Comparing runs

```sh
ZEN_UI_BENCH_SAVE=phase0 ./spec/run bench        # repeat: each run is added to the baseline
ZEN_UI_BENCH_BASELINE=phase0 ./spec/run bench    # later: deltas, flags, exit status
python spec/python/zen_bench.py --compare phase0 # the same table for the last run
python spec/python/zen_bench.py --save phase0 [--reset] [results.json]
```

Baselines live in `spec/.artifacts/benchmark/baselines/<name>.json`. A baseline holds every
run saved to it; the comparison uses the median of each number and the range across the
runs as that number's measured noise. A number is flagged when it moves by more than the
larger of:

- 25% or 5 ms for a timing, 10% or 0.5 MiB for a heap, any change for a refresh count;
- three times the range that number showed across the baseline's runs.

The fixed tolerances are only a floor for a quiet machine. In ten repeat sessions on a busy
one (load 3 to 18), scenario medians ranged about 50% from run to run, restart heap after init
stayed within 0.2 MiB and refresh counts never changed. Held-out runs compared with
three-run baselines were flagged on 15% of timing rows by the fixed tolerances alone, on
3 to 5% at two ranges and on 1 to 4% at three. Per run that still left a false regression
in 2 to 6 of 20 comparisons (13 to 16 of 20 with the fixed tolerances alone), so treat a flag
as a candidate: rerun, and count only what repeats. Save at least three runs to a baseline,
on an idle machine (`load_average` is in the report header), and look at the limit column:
limits near the size of the values mean the baseline is too noisy to gate on.

The stock variant is the control: its timings should not move with a ZenOS change, so the
comparison prints their median change and warns when it exceeds 10%.

The comparison also lines up the boot load cost per module. Baseline module names taken before
the layout move are renamed through `spec/python/zen_bench_moves.py` (a name the current run still
loads under its old path keeps it), and modules found on one side only are listed with their
own time. These rows are for attribution and never flag a regression.

Set `KOREADER_DIR` to an emulator runtime directory containing `luajit`,
`frontend`, `spec/rocks`, and bundled plugins such as CoverBrowser. Emulator
runs stage those bundled plugins alongside the test driver and ZenOS, copied by
`build.sh`'s `stage_plugin` so tests run the files that ship. The
runner never uses a system Lua interpreter for behavior tests and creates a
temporary `KO_HOME` for every invocation.

Tests keep the emulator in the background without taking desktop focus. Its
windows still render normally, including framebuffer screenshots. Launching
KOReader manually is unchanged.
Pass `--fg` before or after the command to run in the foreground, for example
`./spec/run smoke --fg` or `./spec/run --fg full`.

LuaCheck caches analysis of unchanged files under `spec/.cache/luacheck`.
The emulator test driver polls for commands every 20 ms; each scenario still
starts with its own emulator and temporary settings.
Commands wait for deferred UI work and repaint before replying.
Shutdown goes through the test driver to flush settings and close KOReader
without waiting on SDL input handling; signal and kill fallbacks remain for hung instances.

Runtime versions live in `koreader-lock.json`. Update a pin deliberately, then
regenerate the affected goldens and review every PNG diff. Test artifacts belong
under `spec/.artifacts/` and are ignored by Git.

CI runs the migration contract through the `Zen UI to ZenOS Migration` workflow, weekly
on `dev` and by hand, against the pinned minimum and current stable runtimes. Release and
regular test workflows do not run it. To run it locally:

```sh
KOREADER_DIR="$(./spec/provision-koreader.sh compat)" ./spec/run legacy-upgrade
KOREADER_DIR="$(./spec/provision-koreader.sh stable)" ./spec/run legacy-upgrade
```

Both commands stage symlinks to the KOReader runtime and copy ZenOS into a temporary
plugin directory. The migration renames only that disposable copy and a temporary
`KO_HOME`; provisioned source and runtime trees are not mutated.

`runtime-modules.txt` is the explicit production-module inventory. Add every
new runtime Lua file there with its intended test layer before merging it.
The runtime manifest guards against silently omitting unloaded UI and
integration modules from the test plan.

Set `ZEN_UI_PYTEST_TARGET` to one Python test file when debugging a single
emulator scenario; normal smoke and CI runs still execute the complete suite.

Stable CI distributes Python tests across four isolated runners using
`ZEN_UI_PYTEST_SHARD=INDEX/COUNT` (1-based). Each runner keeps its own emulator
display, settings, and artifacts; the Lua specs, lint and package check run once,
in a separate job. Local runs execute all tests unless this variable is set. For example,
`ZEN_UI_PYTEST_SHARD=1/4 ./spec/run full` runs the first shard locally.
Python runs print the 20 slowest test durations, and CI uploads each shard's
JUnit reports and screenshots for timing and failure analysis.

## Screenshot net

With `ZEN_UI_GOLDEN_DIR` set, every screenshot an emulator test takes is compared exactly
with `<dir>/<test file>/<test>/<file name>` when the test ends, and the website screenshot
catalog runs on fixture books as further screens. The emulator clock (2026-06-18 10:09 UTC)
and battery (82%) are pinned and Reading Wrapped stays closed. A missing or different
baseline fails the test; the frame and a diff image land in `spec/.artifacts/goldens/net/`.

```sh
# Capture: two smoke runs (--runs N for more); only screens identical in all of them are
# admitted, the rest are listed as rejected in MANIFEST.json and skipped by later comparisons.
KOREADER_DIR=... python3 spec/python/golden_admit.py spec/.cache/goldens-pre-refactor
# Compare (also works with `full`):
ZEN_UI_GOLDEN_DIR="$PWD/spec/.cache/goldens-pre-refactor" ./spec/run smoke
```

A cover is scaled from the nearest larger copy the cover cache already holds, so its pixels
depend on which screens drew it before. A test that shows covers has to reach each screen
through the same steps in the same order: the catalog waits for the startup Home's covers
(`pending_covers` in `home_state`) and holds Home's idle Library warm until its first reset.

## Linux goldens

The committed framebuffer baselines are generated only on Linux/Xvfb at
800×600. Run the `Generate Linux Goldens` workflow manually, download its
`linux-goldens` artifact, review the PNGs, and commit the approved files under
`spec/goldens/v2026.07/linux-800x600/`. Normal CI only compares committed
baselines; it never writes or pushes goldens. A missing Linux baseline is a
test failure, so the initial artifact must be reviewed and committed before
the regular CI job can pass.
