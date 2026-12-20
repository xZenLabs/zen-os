---
---
# Contributing to ZenOS

Thank you for your interest in contributing. ZenOS is a small, focused plugin — contributions that keep it clean, minimal, and well-behaved are most welcome.

## Ways to contribute

| | |
|---|---|
| 🐛 **Bug report** | Open an Issue describing what went wrong |
| 💡 **Feature request** | Open an Issue with your idea |
| 🌍 **Translation** | Add or improve a `.po` file in `locales/` |
| 🔧 **Code** | Fork, branch, change, and open a Pull Request |
| 📝 **Documentation** | Improve the README or add inline comments |

---

## Reporting a bug

Open an Issue and include:

- A clear description of what happened and what you expected
- Your KOReader version and device model (both in **Zen Settings > About**)
- Steps to reproduce the problem, if you can

If the bug causes a crash, the KOReader log (`crash.log` or `reader.log` in the KOReader folder) is very helpful.

---

## Suggesting a feature

Open an Issue describing the feature and why it would be useful. Keep ZenOS's philosophy in mind — features should reduce clutter or add something genuinely useful. Screenshots or mockups are welcome.

---

## Contributing a translation

Translations live in the `locales/` folder as standard `.po` files. No programming knowledge is needed.

### Adding a new language

1. Copy `locales/en.po` to `locales/<lang>.po` using the standard locale code — for example `de.po`, `ja.po`, `ko.po`.
2. Open the file in any text editor or a dedicated PO editor such as [Poedit](https://poedit.net/).
3. Update the header fields at the top of the file:
   ```
   "Language: de\n"
   ```
4. For each entry, fill in the `msgstr` field with your translation:
   ```
   msgid "Quick settings"
   msgstr "Schnelleinstellungen"
   ```
5. Submit your file as a Pull Request (see below).

### Improving an existing translation

Open the existing `.po` file for your language, correct or complete the `msgstr` values, and submit a Pull Request.

### Translation guidelines

- Never modify the `msgid` — only edit `msgstr`
- Keep placeholders intact: `%d`, `%s`, `%%`, and `\n` must appear in `msgstr` exactly as they do in `msgid`
- Leave `msgstr ""` empty for any string you are unsure about — the English original will be shown as a fallback
- If your language has different plural forms, set `Plural-Forms` in the header accordingly

---

## Contributing code

### License

ZenOS is licensed under the [AGPL-3.0](LICENSE.md). By opening a pull request you agree to license your contribution under it. Start every new Lua, Python and shell file with these lines (`#` instead of `--` in Python and shell, below any `#!` line); `./luacheck.sh` fails without the first:

```lua
-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>
```

If you adapt code from another project, keep its copyright notice and add its license, e.g. `AGPL-3.0-only AND MIT`. Don't change the license line of an existing file unless you add such code.

### Setup

ZenOS is a standard KOReader plugin written in Lua. No build system or compilation step is required. The plugin runs directly from source.

To test changes:

1. Copy the `zenos.koplugin` folder to the `plugins/` directory on your device or the KOReader emulator.
2. Restart KOReader to reload the plugin.

The [KOReader emulator](https://github.com/koreader/koreader/blob/master/doc/Building.md) is the fastest way to iterate without a physical device.

For the local KOReader development build, set `KOREADER_DIR` in `.env`, then run:

```sh
./build.sh --dev
```

This builds the plugin, replaces its copy in `$KOREADER_DIR/plugins/`, and
restarts the KOReader process launched by the previous `--dev` build. Plain
`./build.sh` writes `dist/zenos.koplugin.zip` and the `zen_ui.koplugin.zip`
updater bridge.

### Automated tests

ZenOS's tests live under `spec/` and run against KOReader's bundled LuaJIT.
Set `KOREADER_DIR` to a built KOReader emulator when it is not discoverable next
to this checkout. The first Python smoke run creates an ignored virtualenv.

```sh
./spec/run lua             # Lua unit and KOReader patch integration specs
./spec/run smoke           # Lua plus deterministic Python checks
./spec/run package-check   # Verify both release ZIPs and exclude test assets
```

`ZEN_UI_RUN_EMULATOR=1 ./spec/run smoke` starts a disposable emulator overlay
with the current plugin source and test-only driver plugin; it never changes the
emulator or plugin installation you use for development. See `spec/README.md`
for pinned KOReader versions and golden-image workflow.

Emulator tests find things by id, not by the text they show: text changes with
wording and language.

- A widget: give it a `zen_id` where it is built
  (`TextWidget:new{ ..., zen_id = "featured_status" }`).
- A settings or arrange row: `zen_id` on its item table. `Items.toggle`, `radio`
  and `radios` set it from `key` (`key:value` for a radio) when you give none.
  Ids only need to be unique within their page.
- A dialog button: KOReader's own `id` in the button's table
  (`{ text = _("Remove"), id = "remove", callback = ... }`).

In a test, `driver.select("reader", "end_book")` opens settings rows,
`driver.wait_ids(...)`, `driver.ids()` and `driver.tap_id(...)` cover widgets
and buttons, and `settings_page_state` / `arrange_page_state` list `ids` beside
`labels`. To check what something shows, compare with the value the app itself
produces (a formatter, a label function) or with the test's own data (a book
title from the fixture, text it typed), not with UI wording copied into the test.
Text is fine where the text is the thing under test, and for rows and dialogs
KOReader owns, which carry no id.

### Linting

`./luacheck.sh` is the one lint command. It runs [LuaCheck](https://github.com/lunarmodules/luacheck) with the project's `.luacheckrc`, then the convention lint (`tools/lint/conventions.lua`) for the rules LuaCheck cannot express, and checks that every source file has its [license line](#license). CI runs the same script.

Install LuaCheck once, into the project's `.luarocks` tree (ignored by git), where the lint and its spec look for it. The version is pinned because the convention lint is built on its parser; the lint also needs `luajit` or `lua5.1` on your `PATH`:

```sh
luarocks --tree=.luarocks install luacheck 1.2.0-1
```

To run the lint automatically before every commit and push (macOS, Linux and Git for Windows), enable the repo's hooks once per clone:

```sh
git config core.hooksPath .githooks
```

To have `git blame` look through the commits that only moved or mechanically rewrote code, also run `git config blame.ignoreRevsFile .git-blame-ignore-revs` once per clone.

`.luacheckrc` is aligned with KOReader's baseline (for globals like `G_reader_settings` and `G_defaults`). It also caps line length and cyclomatic complexity at the current maximums, so neither grows.

### Conventions

The convention lint reports each problem as `path:line: [rule] message`.

| Rule | What it asks for |
|---|---|
| `gettext-shadow` | `_` is gettext: never a loop variable, local, parameter or assignment target. Use `_i`, `_k` or a real name |
| `gettext-import` | Bind gettext only as `local _ = require("gettext")`: no alias, no inline `require("gettext")("…")` |
| `gettext-literal` | `_()` takes one plain string literal, `_("…")`, or string extraction cannot see it |
| `no-print` | No `print()` in runtime code |
| `logger` | Log through `require("common/core/zen_logger").new("<feature>")`, not KOReader's `logger` |
| `shell-out` | Every `os.execute` and `io.popen` has an allow line saying why it needs a shell: each call spawns a process, which costs time and battery |
| `changelog` | Entries in `config/changelog.lua` from the current version on start with a capital letter, have no trailing full stop, write fixes as `Fix: …` and put them last |
| `whitespace` | No tabs and no trailing whitespace (`.editorconfig` sets most editors up for this) |
| `layout` | In `modules/`, every feature file has a row in `modules/manifest.lua`, and every folder is a feature's parts, or a group or library listed in [ARCHITECTURE.md](ARCHITECTURE.md) |
| `globals` | No `__ZEN…` global besides the public ones and the cross-version guards: state shared across the process is a field of `common/core/state` ([ARCHITECTURE.md](ARCHITECTURE.md) > State) |
| `layering` | `common/` and `config/` name no `modules/` path: move the shared code down, or call it through a name in `modules/providers.lua` ([ARCHITECTURE.md](ARCHITECTURE.md) > Layering) |
| `pcall-require` | ZenOS's own modules are required plainly. `pcall(require, …)` stays only in the handlers [ARCHITECTURE.md](ARCHITECTURE.md) rule 7 names, and where an allow line gives the reason |
| `patches-path` | No module path through a `patches/` folder: the code lives in `common/`, `config/` and `modules/` |
| `old-brand` | Translated text (`_()`, `C_()`, `N_()`) never says "Zen UI": the app is ZenOS and its settings are Zen Settings. Ids such as `zen_ui_*` and `ZenUIReady` are public surface and stay |
| `annotation-export` | In `common/` and `config/`, the table a module returns has `---@class Zen<Name>`, and every `function M.name` / `function M:name` on that table has a `---@param` per parameter and a `---@return` when it returns a value; `return f()` of a function in the same file that returns nothing is no value ([Type annotations](#type-annotations)) |
| `annotation-style` | Annotations are written `---@tag`: no `--- @`, `-- @`, or LDoc `@tparam` / `@treturn`; a `---@diagnostic disable` gives its reason after the codes |

Runtime code (`_meta.lua`, `main.lua`, `common/`, `config/`, `modules/`) and the test driver plugin get every rule. `spec/lua` and `tools/` get only the loop-variable part of `gettext-shadow`, and `annotation-style`. Vendored files are skipped.

When a line has a real reason to break a rule, say so on that line, or alone on the line above it:

```lua
os.execute("sleep 1 && reboot &") -- lint: allow shell-out reboot must outlive KOReader
```

The reason is required, and an allow line that silences nothing is reported.

A rule that cannot reach zero yet keeps one number in `tools/lint/totals.txt` (`<rule> <count>` per line). The lint fails when the count rises above it, and asks you to lower the number when the count falls. No rule needs one today.

### Type annotations

Shared code carries [LuaLS](https://luals.github.io/) type annotations (`---@class`, `---@param`, `---@return`), and a type checker holds the code to them. They are comments: nothing changes at runtime, and neither `.luarc.json` nor `tools/` ships in the package.

In your editor, install the Lua extension (LuaLS; in VS Code, "Lua" by sumneko). It reads `.luarc.json`, and with a KOReader checkout beside this repo (`../koreader`) it also knows KOReader's own modules. It may show a few warnings the check does not; the check is the authority.

```sh
./spec/run types                         # fails when a warning total rises above the stored one
./spec/run types --update                # store lower totals once you fixed warnings
./spec/run types --update --allow-rise   # also store higher ones (rule 10)
./spec/run types --self-test             # the checker must catch each planted file in spec/fixtures/typecheck
```

The first run downloads the pinned checker and KOReader sources into `spec/.cache/luals/`. `./spec/run full`, the pre-push hook and CI run it too. On Windows the check skips itself (the checker is pinned for macOS and Linux only) and CI runs it on your pull request.

`tools/lint/type_baseline.json` keeps one total per warning code, with no file paths. Nine codes may stay above zero while their totals come down: `need-check-nil`, `undefined-field`, `cast-local-type`, `param-type-mismatch`, `assign-type-mismatch`, `return-type-mismatch`, `redundant-parameter`, `unbalanced-assignments` and `inject-field`. Any other code, a broken annotation included, fails at one. A total that falls must be stored with `--update`, so the stored numbers follow the count down.

1. Write `---@tag`: three dashes, no space.
2. Types, not prose. Add a description only when it says why.
3. In `common/` and `config/`: every module table has `---@class Zen<Name>`; every exported function (one on the table the module returns) has `---@param` for each parameter and `---@return` when it returns a value. The `annotation-export` lint checks this.
4. In `modules/`: annotate an exported function when you add or change it. A feature's `apply` always takes `---@param plugin ZenPlugin`.
5. File-local functions and variables: only where the checker infers the wrong type.
6. Use the shared types (`ZenPlugin`, `ZenConfig`, `ZenFeature`, `ZenLogger`, `ZenSettingsItem`, ...) instead of `table`. A new config section gets its own `ZenConfig.<Section>` name in `config/defaults.lua`; a key with no default is an optional field there (`---@field name? type`).
7. All class names start with `Zen`. Declare a type where its value is built, not in a separate file.
8. KOReader types: add a stub under `tools/types/` only for what ZenOS uses and the checker gets wrong. A subclass of a KOReader widget names `ZenWidget` (`tools/types/zen_widget.lua`) as its parent: `---@class ZenActionButton: ZenWidget`.
9. Never annotate to hide a warning. A `---@diagnostic disable-next-line: <code> -- <reason>` needs its reason.
10. Totals go down with `./spec/run types --update`. If your annotations surface old warnings you cannot fix in the same change, say so in the pull request and use `--allow-rise`.

```lua
---@class ZenBookStatus
local M = {}

---@param path string
---@param fallback? string
---@return string
function M.get(path, fallback)
```

### Making a change

1. Fork this repository (click the Fork button at the top right of the GitHub page).
2. Create a new branch for your change:
   ```sh
   git checkout -b fix/my-bug-description
   ```
3. Make your changes.
4. If you added any new visible text (strings shown in the UI), wrap them with `_()`:
   ```lua
   -- correct
   text = _("Something went wrong.")

   -- incorrect — not translatable
   text = "Something went wrong."
   ```
5. If your change introduces new strings, add entries to `locales/en.po`:
   ```
   msgid "Your new string"
   msgstr ""
   ```
6. Commit with a clear message that describes what changed and why:
   ```sh
   git commit -m "Fix progress bar not updating after resume"
   ```
7. Push your branch and open a Pull Request against `dev` (PRs to `main` are asked to retarget), then work through the [checklist](#pull-request-checklist).

### Extracting translatable strings

Use the repository translation tool to find strings missing from the catalogs:

```sh
python3 tools/translation_utils.py --list-missing
python3 tools/translation_utils.py --update-po --locale en
```

Rewording a label orphans its translations. Before you change the string, carry
them over with `python3 tools/translation_utils.py --rename "Old label" "New label"`;
it never overwrites an existing translation of the new label and lists any conflict.

Use `--locale <locale>` for a scoped catalog update, or see
`python3 tools/translation_utils.py --help` for synchronization and maintenance
commands.

### Code style

- Follow the style of the surrounding code — indentation, spacing, and naming conventions are consistent throughout
- Keep logic focused; avoid adding behaviour to build/render functions that belongs in helpers
- Prefer `local` variables; avoid polluting the module-level scope
- All strings shown to the user must be wrapped in `_()`
- The lint enforces the rules under [Conventions](#conventions)
- Add a short comment when the reason for a decision is not obvious from the code

### File structure

[ARCHITECTURE.md](ARCHITECTURE.md) describes the layout: what lives in `common/`, `config/` and each area of `modules/`, the three kinds of folder an area may hold, how features are loaded and in what order, and the paths and names that must not change. Read it before adding or moving a file.

---

## Pull Request checklist

The checklist is in the [pull request template](https://github.com/xZenLabs/zen-os/blob/dev/.github/pull_request_template.md): GitHub puts it in the description of every new pull request. Tick each box before you ask for a review.

Thank you for helping make ZenOS better.
