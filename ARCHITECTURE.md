# ZenOS architecture

ZenOS is a KOReader plugin. It does most of its work at start-up, by wrapping methods of KOReader's own classes (the file browser, the menus, the reader). This page says where code lives, how it is loaded, and which things must not change. Read it before you add a file or move one.

## What ships

The release zip holds exactly these, and nothing else in the repository reaches a device:

```
_meta.lua  main.lua  LICENSE.md  LICENSES/
config/      defaults, the config manager and its migrations, changelog, presets
common/      code that two or more areas use
modules/     the features, by area
icons/  fonts/  locales/  images/ornate-cover-frame.svg     assets
kindle-launcher/                                            added by release CI
```

`build.sh` copies by name, so a new top-level folder does not ship until it is added there, and `./spec/run package-check` fails on any top-level entry it does not know. `spec/`, `tools/`, `docs/` and the Markdown files at the root are repository only.

## Layout

```
main.lua                 the plugin class and what must load first; modules/lifecycle.lua holds the rest
config/                  defaults.lua (schema and defaults), manager.lua (load, save), migrations.lua and its migrations/ parts
common/
  core/                  start-up and plumbing, no UI: boot, loader, features, on_require, zen_logger,
                         paths, plugin_root, i18n, dispatch, shared_state, restart, brand_migration
                         (its migrator, in brand_migration/, loads only when a migration is pending)
  data/                  SQLite access and caches; returns rows, holds no rules
  books/                 book rules built on data/: sources, status, sorting, covers
  device/                hardware and OS helpers
  reader/                reader logic that several areas share
  ui/                    shared widgets (zen_*), with icons/ and fonts/ for icon and font code
modules/
  lifecycle.lua          the plugin's start order and KOReader event handlers, for main.lua
  manifest.lua           every feature, in load order
  providers.lua          the modules/ code common/ calls, by name
  library/               Home and the Library
  reader/                the reading screen
  interface/             Controls, Launcher, Navbar and what every screen shares
  system/                device and background behaviour
  settings/              Zen Settings and the updater
  onboarding/            the setup guide and tours, first-run defaults, and what a start shows first
```

### The three kinds of thing in an area

`library`, `reader`, `interface` and `system` hold features. Everything in them is one of three kinds, and the `layout` lint rule rejects anything else.

| Kind | Shape | Row in the manifest |
|---|---|---|
| Feature | `modules/<area>/<name>.lua`. A feature with parts also has a folder of the same name, `modules/<area>/<name>/`, for files only that feature uses | One |
| Group | A folder of independent features of one kind, with no entry file. Each member is a feature like any other, parts folder included | One per member |
| Library | A folder of support code (helpers, screens, widgets, data) that two or more features require. Nothing in it is applied | None |

A file that fits no group is a one-file feature at the area root: a single Kobo fix is `system/kobo_bluetooth_fix.lua`, not a `kobo/` folder with one member.

The one exception is a support file: an area-root file that `main.lua` runs itself, outside the manifest, listed in the table below. It has no manifest row and must not get one.

`settings` and `onboarding` are not loaded from the manifest: `main.lua` and the menus open them. Their root files are free; a folder there is still either the parts of the file with its name or a library.

### Groups, libraries and support files

Every group, library and support file is named here. The lint reads this table and compares it with its own lists (`LAYOUT` and `SUPPORT` in `tools/lint/conventions.lua`), so adding one means editing both, in the same commit as the folder or file. Any other folder in an area must be the parts of the feature with its name.

| Path | Kind | Holds |
|---|---|---|
| `modules/library/browser/` | group | File-browser behaviour: folder sorting, hidden files, list layout, display mode per folder, the item-table cache |
| `modules/library/covers/` | group | Cover loading: the decode cache and preloading |
| `modules/library/integrations/` | group | Other plugins and book sources: CoverBrowser, Rakuyomi, the Kindle library, the incompatible-plugin check |
| `modules/library/cover_art/` | library | Cover drawing shared by Home, folders and book lists |
| `modules/library/metadata/` | library | Metadata lookup: EPUB reading, the online providers, HTTP, vendored code |
| `modules/library/pages/` | library | The full-screen page that Favorites, History and similar views are built on |
| `modules/library/sorting/` | library | Sort indexes |
| `modules/reader/footer/` | group | The bottom status bar: layout, time format, hiding in comics |
| `modules/reader/highlights/` | group | Highlight menu, highlight names and colours, highlights in night mode |
| `modules/reader/annotations/` | library | Annotation storage, the book note and the annotation viewer |
| `modules/reader/book_details/` | library | The book details screen and its info widget |
| `modules/reader/selection/` | library | Menu items and geometry for text selection |
| `modules/reader/toc/` | library | The table-of-contents tree and its widget |
| `modules/reader/widgets/` | library | Reader widgets used by more than one feature |
| `modules/interface/bluetooth/` | library | Bluetooth: device adapters, key mapping, the switcher |
| `modules/interface/network/` | library | Wi-Fi: device adapters and the switcher |
| `modules/interface/touch_menu/` | library | Pieces of the top menu shared by Controls and Launcher |
| `modules/interface/menu_tabs.lua` | support | The Zen Settings and Library tabs in the top menu, placed by `main.lua` |
| `modules/system/kindle/` | group | Kindle-only fixes, loaded on a Kindle only |
| `modules/system/schedules/` | group | Night mode, warmth and brightness schedules, and their suspend and resume hooks |
| `modules/system/style/` | group | App-wide look: menu font, title style, button feedback, rounded shapes, glyph fallback |
| `modules/system/wifi/` | group | Connection alerts and non-blocking Wi-Fi |
| `modules/settings/sections/` | library | One builder per Zen Settings section |
| `modules/onboarding/tours/` | library | The menu and reader tours |

## Layering

- `common/` and `config/` sit below `modules/` and never name a `modules/` path. Shared code moves down into `common/`. Where `common/` has to call into a feature (dispatcher actions, the settings page, Bluetooth), it asks `common/core/optional_provider` by name: `OptionalProvider.get(name)` requires the module, `OptionalProvider.call(name, method, …)` calls it and logs a failure instead of raising. The names live in `modules/providers.lua`, which `main.lua` registers before anything else loads.
- `common/core/` has no UI and knows nothing about books. The loader there is handed the manifest by `main.lua`; it does not require it.
- A feature may require `common/`, `config/`, its own parts, and libraries. A library may be required from another area; one that three or more areas use is a candidate for `common/`, once it no longer requires anything from `modules/` itself.
- What two features share belongs in a library. A few features still call another feature's `apply` directly (Controls applies the reader themes, the page browser applies Controls); use a library for new code.
- Code is in `common/` because two or more areas use it. A file only one area uses lives in that area.

## Features

A feature's entry file returns a table with one function:

```lua
local function apply_my_feature(plugin)
    -- wrap KOReader methods here
end

return { apply = apply_my_feature }
```

The loader calls `apply(plugin)` once per process. `plugin` is the ZenOS plugin instance: `plugin.config` is the loaded configuration and `plugin:saveConfig()` writes it. It is the instance KOReader built first, or the settings page's when a switch applies the feature on the spot. The argument is the only way to it: a feature keeps it for its later callbacks, and code that runs outside `apply` gets it passed in or reads the configuration from `config/manager` (the same table as `plugin.config`). A feature may return more fields beside `apply` for its parts or for settings to call.

Feature switches live in `plugin.config.features`. Read them through `common/core/features`: `enabled(plugin, key)` is true only when the flag is `true`; `not_disabled(plugin, key)` is true unless it is `false`, for the few features that are on when the flag is missing (keyboard, OPDS, series grouping).

To add a feature: create the file, add its row to `modules/manifest.lua` at the position it must load, add the file to `spec/runtime-modules.txt`, and record its place in `spec/lua/unit/feature_order_spec.lua`.

## Load order

Load order is behaviour. Features wrap the same KOReader methods, so the order they are applied in decides which wrapper runs first. `modules/manifest.lua` is the one list, and `common/core/loader.lua` applies it top to bottom: it requires a row's file, applies it, then moves to the next row.

A row has these fields:

| Field | Meaning |
|---|---|
| `id` | Unique name. For a feature with a switch it is also the key in `config.features` |
| `file` | The feature's entry module |
| `run` | In place of `file`: a function of the plugin, for a setup step that is not a feature but must happen at that position (installing a shared hook, a device adapter) |
| `when` | Absent: always. `"feature"`: only while `config.features[id]` is `true`. A function of the plugin: only when it returns true. `"on_demand"`: the loader never applies it; its caller does |
| `after_require` | A KOReader module to wait for. The row is applied when KOReader first loads that module |
| `track` | Record the id in the applied set after a successful apply. `"once"` also skips the row when the id is already there |
| `toggle` | Zen Settings may apply the feature on the spot when its switch is turned on |
| `safe` | Also applied in safe mode (see Recovery) |

What follows from that, and is pinned by tests:

- **Once per process.** KOReader builds one plugin instance for the file manager and another for each reader. The loader runs for the first instance only, and features keep that instance.
- **Rows that wait for the reader.** Reader-only features carry `after_require = "apps/reader/readerui"`. Started in the library, they are applied when KOReader first loads ReaderUI, normally as the first book opens and so after every other row. Started in a book, ReaderUI is already loaded and they are applied at their own position, ahead of the system rows. Neighbouring rows that wait for the same module are queued together, at the position of the first.
- **Conditions are read when the row is applied.** For a waiting row that is when ReaderUI loads, not start-up, so a switch changed in between counts.
- **The applied set.** `track` records which optional features are live, so a settings switch does not apply one twice. When a switch turns on a `toggle` feature that is not in the set, settings apply it at once through `Loader.ensure`; a feature without `toggle` asks for a restart instead.
- **A failure is contained.** A row whose file fails to load, or whose `apply` or condition throws, is logged with its traceback and left out of the applied set, and the rows after it still run. `main.lua` then names the failed rows in one notice: those of the boot as the first instance starts, those of a deferred batch as the reader it loaded for starts.
- **Two entries are `on_demand`.** They have a row so that every file at an area root or in a group is accounted for, and the loader passes over them. `main.lua` runs the incompatible-plugin check itself, before the other ZenOS modules load. The stats page is opened by the navbar and by its settings section, and has no `apply`.

Rakuyomi, when installed, loads ReaderUI's module while plugins load. The loader then holds every ReaderUI patch (the rows and the callbacks features register for it) and runs them in the same order as the first book opens: at the start of the first `showReader`, or as the reader's plugin instance starts when KOReader opens a book without it (Android "open with", a dropped file).

ZenOS finds its own modules through `common/core/module_searcher`, which `main.lua` installs as the second `package.loaders` entry: a `require` of a `common/`, `config/` or `modules/` path opens that file directly. After start-up KOReader appends every plugin folder to `package.path`, and without the searcher each later require would try all of them first (about 6 ms a module on a Kindle).

`spec/lua/unit/feature_order_spec.lua` records the resulting timeline for 31 situations (default and all-on configs, started in a book, switches turned on at runtime, Kobo, colour Kindle, Rakuyomi installed, and more). Moving a row changes behaviour: do it on purpose, and update the recorded timeline in the same commit.

## Zen Settings sections

Each file in `modules/settings/sections/` builds exactly the menu it shows, in the order shown: no section moves rows into another after building. A part file under a section's folder builds one of its rows. A new setting goes in the section that holds its kind:

| Section | Holds |
|---|---|
| Home, Library, Reader | Settings for that screen only |
| Interface | What every screen shares: Controls, Launcher, Navbar, status bar, appearance, search, keyboard, modes |
| General | Device and system: connectivity, schedules, sleep, battery, language, time, updates, Advanced |
| Extras | Optional add-ons and integrations |
| About | Information, help, credit and support |

A new row keeps to two rules: no label twice in one menu, and nothing deeper than four menus (the tree spec lists today's exceptions). Code outside Settings opens it at a row by label, so moving or renaming a row means updating every link to it; rewording a label carries its translations across with `tools/translation_utils.py --rename`.

## Settings migrations

`config/manager.lua` loads `config.lua`; `config/migrations.lua` holds the steps it runs on the way, in order. `stored` steps see the table as saved, before the defaults merge; the others see the merged config. A feature that owns a step (Home's store and presets, the launcher's book-info fields, the installed-plugin list, the page-browser tabs) exports it as `config_steps`, and `main.lua` registers it before the first load, since `config/` never requires `modules/`. Registered steps run after config's own.

- **The stamp** is `_meta.schema_version` as saved, read before the merge: missing or not a number counts as 0. The defaults do not carry it; only a completed chain writes it. The chain starts at 2, because every release before it saved 1 from the defaults.
- **One-time steps** carry a `version` and run while the stamp is below it. Gate a step only when its input can come from an older release alone (old key names, old file layouts). The defaults merge, fresh-install detection, creating missing stores, credential-file permissions, the device-dependent font fallback and anything current code can still produce run on every start, as do steps guarded by their own `_meta.*_migrated` flag. A new one-time step raises `VERSION` and takes that number.
- **Before a migration** `config.lua` is copied to `config.lua.pre-migration`. There is one copy, replaced by the next migration, so a restored backup gets its own; only a start that retries a failed step keeps it.
- **A newer stamp**, after a downgrade, skips every one-time step and is not lowered.
- **A release before 5.0 rewriting the file** after a downgrade is told by `localization`: their defaults merge it into every config they save and the `unread_keys` step drops it. Beside a stamp above 1 it makes the stamp count as 1, so the one-time steps run again, and the chain then stamps `VERSION`, lowering a newer stamp too. No 5.x release may write that key. The steps are safe to repeat: releases before 5.0 ran every one of them on every start.
- **A one-time step that throws** is logged with its traceback and skipped; the others still run, the config is saved with `_meta.migration_retry`, and the stamp stays put (or comes down to 1 for a rewritten file) so the next start tries again. No notice: settings load as before, only the old format is not converted yet. A throw in an every-start step takes the damaged-settings path below.

## Recovery

What ZenOS does when start-up goes wrong, so that one broken piece never costs the user KOReader or their settings. The notices are in `common/core/recovery.lua`, the crash count and what it turns off in `common/core/crash_marker.lua`.

- **A feature fails.** The loader logs it with a traceback and carries on (see Load order); one notice names the failed rows.
- **The settings file is damaged.** `config/manager.lua` tells a missing `config.lua` (a fresh install) from one that is unreadable, invalid, empty or not a table. It moves a damaged one aside as `config.lua.broken-<date>-<time>` (the oldest, most likely the user's own, and the newest are kept), then loads `config.lua.old`, the earlier copy KOReader's `LuaSettings` keeps when it saves. Without a usable `.old` it starts on defaults with every first-run step marked done (`FIRST_RUN_STEPS`), so setup does not replay and nothing overwrites the user's sort order, screensaver and status bar backups or other KOReader settings. It saves at once, and a notice says where the old file is. A new one-time step that writes outside `config.lua` belongs in `FIRST_RUN_STEPS`. A throw while loading takes the same path, so KOReader never skips the plugin for it.
- **Crash loop: safe mode.** A start that crashes before its first frame, natively or otherwise, is counted, and after three in a row ZenOS starts in safe mode: the loader applies only the manifest rows marked `safe`, one notice explains it, the Zen Settings tab shows even when Controls was set to replace it, and Reading Wrapped does not open by itself. Three, because one crash can be a fluke and a second a retry of the same book, while a third is a loop that costs a full restart each time. The safe start reaches its first frame and clears the count, so the next start is normal again: turn off what you changed in Zen Settings, then restart.
- **Crash loop: other plugins and patches.** Safe mode only limits ZenOS, so a loop caused by another plugin or a user patch is broken by turning that code off (`common/core/third_party.lua`), the way KOReader's Plugin management (`plugins_disabled`) and Patch management (a `.disabled` suffix) do. It stays off until the user turns it back on there, or in Zen Settings > General > Advanced. The third crashed start records the third-party code it died in (see The crash marker), and the next start turns that one off in place of safe mode. A crash that names nothing (a native one in the UI loop, say) gets safe mode first; when the safe start crashes too, the cause is outside ZenOS's features, so every third-party plugin and start-up patch is turned off, except ZenPM, which is off only when named, and that start runs normally. Either way the start that turns code off shows one notice, with an OK button, naming it and saying it stays off until turned back on.
  - Third party means any plugin outside KOReader's `BUILTIN_PLUGINS` (a copy of 2026.03's list stands in on older versions) other than ZenOS itself, and any patch file but the guard. `plugins_disable_external` and `.patches_disabled` are left alone, and ZenOS never turns itself off.
  - A Lua error is named by the innermost third-party frame on the stack, unless ZenOS's own code is nearer the error.

### The guard patch

Patches run before any plugin, so ZenOS keeps a patch of its own in KOReader's patches folder: `1-!zenos-crash-guard.lua`, and `0-!zenos-crash-guard.lua` for the patches KOReader runs once after an update. `!` sorts each first in its priority. ZenOS writes them while its `main.lua` loads, only when their text changed; they hold its folder and settings folder, and load `common/core/third_party.lua` and `common/core/crash_marker.lua` from it, which need nothing else of ZenOS's. A guard whose ZenOS is gone deletes itself, and a start where ZenOS is turned off deletes both and stops counting.

The guard counts the start and, on the start that would make the loop, has each patch and plugin file name itself while it loads (through the global `dofile` both are loaded with), so a patch that crashes while its own file runs is counted and named too. A named patch is turned off there, before it loads. When KOReader applies the late patches, with its settings and UIManager up and no plugin found yet, the guard turns off a named plugin, then sets up clearing the count, and after them wraps each plugin's init and the UI loop's tasks and paint (`_checkTasks`, `_repaint`, which the loop looks up on every pass, so a start in a book, which loads plugins inside one, is covered). So nothing it turns off has run, and no restart is needed.

Without the guard (patches turned off, F-Droid, or the first start after installing ZenOS) ZenOS does the same from its `main.lua`. The code it turns off has then already run, so its plugins do not start, and KOReader restarts without running the UI loop's tasks or painting, which a patch may hook; the next start shows the notice. Limits: without the guard a patch that crashes while it loads is not counted, nor a plugin whose `main.lua` crashes before ZenOS's; with it, a start-up patch whose name sorts before the guard's.

### The crash marker

`<KOReader settings>/ZenOS/unfinished_boots`, beside `config.lua`. A plain text file. Line 1 is one decimal number: how many starts in a row ended before their first frame. The guard, or ZenOS's `main.lua` without one, reads it and writes the number plus one, and the file is deleted on the UI tick after the first frame, or earlier on any `UIManager:quit` (exit, restart with code 85, reboot), so a clean exit or restart never counts. No file means 0; anything that is not a number counts as 0. A start that finds 3 starts in safe mode, so another tool (such as Zen Recovery) can force safe mode on the next start by writing `3`, and end it by deleting the file. One that finds more, with no line 2, turns off third-party code instead (see Recovery). A normal start costs one small write and one delete.

Line 2, when present, is `plugin <folder name>` or `patch <file name>`: the third-party code the start was in when it died. Only a start that would make the loop (one that found 2 or more) writes it: before and after each third-party patch or plugin file loads and each plugin's init, and from a Lua error thrown out of the UI loop's tasks or paint before the first frame. What a loop turned off is kept in `crash_turned_off` beside it (line 1 `likely` or `any`, then one item per line) until a start that shows the notice reaches its first frame.

### Safe rows

Safe means what a user needs to keep using KOReader, to keep their own settings intact and to reach Zen Settings to turn things off. It is not "small": the features most likely to crash natively (cover extraction and decoding, render caches, the page browser, anything drawing into blitbuffers or calling through FFI, background warm-ups) stay off, along with every reader patch and everything that only changes the look. By area:

- **Library**: only the sort orders ZenOS adds (`add_sort_title_natural`, `browser_folder_sort`). Without them KOReader finds the saved sort unknown and resets it for good. `coverbrowser_subprocess_compat` stays too: it keeps KOReader's own CoverBrowser, which still runs, from crashing on DrawContext API changes. Home, the navbar, cover drawing and caches are off; the stock file browser stands in.
- **Interface and reader**: nothing. Zen Settings is reached from its menu tab, which `interface/menu_tabs.lua` adds outside the manifest.
- **System**: device fixes for KOReader itself (the Kindle autosuspend, battery, wake-up and Wi-Fi scan guards, the Kobo MTK Bluetooth reboot), `night_mode_reconcile`, which repairs a screen left inverted by a crash, the glyph fallback that stops a stock font-chooser assert, and `incognito_mode`, so a privacy setting the user relies on does not lapse. The Kindle exit message draws into blitbuffers and stays off.

Safe mode limits the manifest only. `main.lua`'s own start-up (fonts, icons, the TBR audit, launcher entries) runs as usual.

## State

What features share for the whole process is a field of `common/core/state`, a plain table: `local State = require("common/core/state")`, then `State.library_state`. Any field may be nil, on a fresh start and for old code that runs against a new tree after an update (rule 7), so a reader checks. What belongs to one plugin instance stays in `common/core/shared_state` (rule 6).

ZenOS keeps no `__ZEN*` globals besides the public ones below and three that an older copy of ZenOS in the same process checks by name: `__ZENOS_PLUGIN_ROOT_GUARD`, `__ZENOS_BRAND_MIGRATION_NOTICE` and `__zen_ui_uimgr_guard`. The `globals` rule in `./luacheck.sh` holds this for runtime and test-driver code: it flags any other `__ZEN…` name used as a global, whether as `_G.x`, `_G["x"]`, through `rawget` or `rawset`, bare, or kept in a string. Its list, `public_globals` in `tools/lint/conventions.lua`, is this section's.

## Public surface

Other plugins and user patches rely on these. They keep their names and their meaning.

- Globals `__ZENOS_REGISTER_HOME_ITEM`, `__ZENOS_UNREGISTER_HOME_ITEM`, `__ZENOS_REGISTER_STATUS_ITEM` and `__ZENOS_UNREGISTER_STATUS_ITEM`, each with a `__ZEN_UI_*` alias, `__ZENOS_BUILD_STATUS_ROW` (no alias) and `__ZEN_UI_LIBRARY_FONT_CFG`. The registration functions are installed while `main.lua` loads, before any feature, so they exist even when the feature that draws the items loads later.
- The global `__ZENOS_API`, from `common/core/plugin_api.lua`: `version`, and `forPlugin(plugin)`, which returns the functions a plugin registers its items with. A change that would break a plugin written for version 1 raises `version`; new optional fields don't. Ids are saved in users' settings as `<kind>:<plugin name>.<local id>`, so that format stays. ZenOS holds registrations per FileManager or ReaderUI and lets go of them when it closes (`releaseUI`); placements stay in the config while a plugin is away. `common/core/plugin_actions` resolves the buttons for every surface and `common/ui/plugin_panel` hosts the panels; the surfaces only place and draw them. `docs/plugin-api.md` is the contract plugin authors read.
- The events `ZenOSReady` and `ZenUIReady`, sent to the window stack and to the FileManager or ReaderUI being built.
- Dispatcher action ids, which start with `zen_ui_`, and the menu tab id `zen_ui`.
- The keys in `config.features`, and the ids of Home widgets.
- `loaded_plugins.zen_ui` in KOReader's plugin loader, an alias of the plugin instance.
- Module names ZenPM reads from `package.loaded`: `common/icon_packs` (an alias set by `common/ui/icons/icon_packs.lua`), `common/ui/accent` and `common/ui/button_feedback`.

ZenOS has no other `__ZEN*` globals of its own (see State).

## Rules that must hold

1. **Five paths exist in every package.** `_meta.lua`, `main.lua`, `common/ui/zen_screen.lua` and `modules/settings/zen_updater.lua` are real files at those paths, and `common/restart.lua` is a one-line shim for `common/core/restart`. Every updater since v3.0.0 checks for the first four in a downloaded package and loads `common/restart` after swapping folders, so a package without them cannot be installed from an older version. `./spec/run package-check` asserts all five.
2. **The public surface above stays.**
3. **Load order is behaviour.** A file move never changes the order: only the manifest does.
4. **A file that needs its own location asks `common/core/plugin_root`** or sits beside the asset it loads. The asset folders at the root (`icons/`, `fonts/`, `locales/`, `images/`) do not move.
5. **The `require` namespace is shared with KOReader and every other plugin.** The Lua module roots of the shipped plugin are `common/`, `config/` and `modules/`, and no other top-level folder of Lua code is added. A new module name must not exist in another plugin.
6. **Shared state belongs to a plugin instance.** `common/core/shared_state` stores on the instance it is given, because KOReader builds several.
7. **Old code runs against a new tree between an update and the restart.** The updater swaps the plugin folder while the old code is still in memory. The ZenOS requires that `deletePluginSettings` and the suspend, resume and close handlers in `modules/lifecycle.lua` (installed by `main.lua`) wrap in `pcall` therefore stay wrapped, a new require in one of those handlers is wrapped too, and each handler carries on when a module is gone or has changed shape. Everywhere else ZenOS requires its own modules plainly: a `pcall` would hide a broken file. The few kept ones carry an allow line with their reason.

## What checks this

| Check | Guards |
|---|---|
| `globals` rule in `./luacheck.sh`, planted in `spec/lua/unit/static_policy_spec.lua` | No `__ZEN*` global outside the public list and the cross-version guards (State) |
| `layering` rule in `./luacheck.sh`, planted in `spec/lua/unit/static_policy_spec.lua` | No `modules/` path in `common/` or `config/` (Layering) |
| `spec/lua/unit/common/core/optional_provider_spec.lua` | Every provider name `common/` and `config/` use is registered, and names a file |
| `pcall-require` rule in `./luacheck.sh`, planted | No `pcall(require, …)` of ZenOS's own modules outside rule 7 and allow-lined exceptions |
| `patches-path` rule in `./luacheck.sh`, planted | No module path through a `patches/` folder, which the layout no longer has |
| `old-brand` rule in `./luacheck.sh`, planted | No translated string calls the app or its settings "Zen UI"; the `zen_ui` ids above stay (Public surface) |
| `layout` rule in `./luacheck.sh` | The three kinds: every feature has a manifest row, every folder is parts, a listed group or a listed library, support files have no row, and this page's table matches the lint's lists |
| `spec/lua/unit/feature_order_spec.lua` | The order features are required and applied in, and the applied set |
| `spec/lua/unit/common/core/loader_spec.lua` | What each manifest field means |
| `spec/lua/unit/load_everything_spec.lua` | Every runtime file loads, and every module path written in the code names a file |
| `spec/lua/unit/settings/settings_tree_spec.lua` | Every Zen Settings row builds, is labelled and is found by search; no label twice in a menu, nothing deeper than four menus, today's exceptions listed |
| `spec/lua/unit/settings/settings_deep_links_spec.lua` | Every link into Zen Settings by label resolves against the built tree, and every file that links is listed |
| `spec/lua/unit/common/core/recovery_spec.lua`, `spec/lua/unit/common/core/crash_marker_spec.lua`, `spec/lua/unit/common/core/third_party_spec.lua`, `spec/python/tests/test_emulator_recovery.py` | The crash marker, safe mode, turning off other plugins and patches, the damaged-settings path and the failure notice, in the emulator too |
| `./spec/run package-check` | The zip's contents, the five paths, and that every `require` resolves inside the package |
