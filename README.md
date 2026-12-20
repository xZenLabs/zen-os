<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./icons/zen_ui_light.svg" />
    <img width="300" src="./icons/zen_ui.svg" alt="ZenOS logo" />
  </picture>

  <h1>ZenOS</h1>
  <p>A clean, minimal reading experience for KOReader.</p>
  <p>by <a href="https://zen-labs.org">ZenLabs</a></p>
  <p>
    <a href="https://github.com/xZenLabs/zen-os/releases"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2FxZenLabs%2Fzen-os%2Fbadges%2Fdownloads.json" alt="Downloads" /></a>
    <a href="#built-to-be-dependable"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2FxZenLabs%2Fzen-os%2Fbadges%2Ftests-main.json" alt="Tests" /></a>
    <a href="#compatibility"><img src="https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2FxZenLabs%2Fzen-os%2Fmain%2Fspec%2Fkoreader-lock.json&query=%24.stable.tag&label=tested%20on%20KOReader" alt="Tested KOReader version" /></a>
    <a href="#translations"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2FxZenLabs%2Fzen-os%2Fbadges%2Flanguages-main.json" alt="Languages" /></a>
    <a href="https://github.com/xZenLabs/zen-os/blob/main/LICENSE.md"><img src="https://img.shields.io/github/license/xZenLabs/zen-os" alt="License" /></a>
    <a href="https://discord.zen-labs.org"><img src="https://img.shields.io/badge/Discord-join-5865F2?logo=discord&logoColor=white" alt="Discord" /></a>
    <a href="https://ko-fi.com/xzenlabs"><img src="https://img.shields.io/badge/Ko--fi-donate-FF5E5B?logo=ko-fi&logoColor=white" alt="Ko-fi" /></a>
  </p>
  <p>
    <a href="https://zen-labs.org/zen-os">Website</a> ·
    <a href="https://github.com/xZenLabs/zen-os/releases">Releases</a> ·
    <a href="https://zen-labs.org/zen-os/docs/installation">Installation guide</a> ·
    <a href="https://discord.zen-labs.org">Discord</a> ·
    <a href="https://ko-fi.com/xzenlabs">Donate</a>
  </p>
</div>

<p align="center">
  <img src="./images/readme/zen_home.webp" width="400" alt="ZenOS Home with a featured book, reading stats, a book strip, and a quote">
</p>

ZenOS is a clean, minimal interface for KOReader. It gives you a Home page, a redesigned Library, a Controls panel, a Launcher, a page browser and reader controls, and one searchable place for all your settings. Less is more: every feature either removes clutter or adds real value.

KOReader is still there underneath. Your books, reading progress, and KOReader settings stay where they are, and KOReader's full menu is one switch away.

## Zen mode: a cleaner top menu

KOReader's top menu has a tab for every corner of the app. **Zen mode** trims it to four: **Controls**, **Launcher**, **Zen Settings**, and **Home**. KOReader's settings and tools are still under **Zen Settings > KOReader**, and search there finds KOReader's own settings too. Zen mode is on when you first install ZenOS, and it keeps the Library inside your home folder so you don't wander into the device's system folders by accident.

<table align="center">
  <tr>
    <th>Before: KOReader without ZenOS</th>
    <th>After: ZenOS with Zen mode on</th>
  </tr>
  <tr>
    <td><img src="./images/readme/koreader_stock_menu.webp" width="300" alt="Before: KOReader's own top menu, without ZenOS installed"></td>
    <td><img src="./images/readme/quicksettings.webp" width="300" alt="After: the ZenOS top menu with Controls, Launcher, Zen Settings, and Home"></td>
  </tr>
</table>

You can take it further:

- **Hide the tabs you don't use.** Turn off Controls or the Launcher with the **Enable** switch at the top of their settings, and their tab is gone.
- **Move tabs into Controls.** Home, Launcher, and Zen Settings can each become a button in Controls instead of a tab: add them with **Add > Control**, then turn on **Show … in Controls**. With all three moved, Controls is the only tab left, so the tab row disappears and swiping down opens straight to your buttons, in the Library and in books.
- **Get KOReader's menu back** any time by turning Zen mode off, from Zen Settings, a Controls button, or a gesture. No restart needed.

**Zen Settings > Interface > Zen mode** · **Zen Settings > Interface > Controls > Buttons** · [Zen mode guide](https://zen-labs.org/zen-os/docs/zen-mode)

## What you get

### Home

Your own start page. Stack the widgets you want: date and time, a featured book, reading stats, reading goals, a strip of book covers, and quotes from built-in lists, your own files, or your highlights.

- The featured book shows a cover, description, and progress for your current book, your To Be Read list, or a book you pick.
- The book strip can show recent books, favorites, To Be Read, authors, series, tags, collections, a folder, or hand-picked books, with up to seven tabs above it to switch between them.
- Reading stats and goals track pages and time per day, week, month, or year, and your day streak.
- Tap a widget to jump to its settings, and save the whole layout as a preset. Bookshelf and the other built-in presets are a tap away.

**Zen Settings > Home** · [Home guide](https://zen-labs.org/zen-os/docs/home)

<p align="center">
  <img src="./images/readme/home_bookshelf.webp" width="300" alt="Bookshelf Home preset">
  <img src="./images/readme/home_simple.webp" width="300" alt="A simple Home with the date, a featured book, stats, and a book strip">
</p>

### Library

Mosaic, detailed list, or basic list, set per folder, each with its own sort order and status filter.

- Covers carry badges for progress, page count, series, favorites, and new books, and can be uniform, rounded, or dimmed when finished.
- Series can group themselves into folders without moving anything on disk, and folders can have custom covers.
- Hold a book to see its details, change its read status, add it to a collection, or edit its metadata. The metadata editor fills in details and covers from Hardcover, Google Books, or Open Library, and writes them back into EPUB files.

**Zen Settings > Library** · [Library guide](https://zen-labs.org/zen-os/docs/library)

<p align="center">
  <img src="./images/readme/library_covers_full.webp" width="300" alt="Library in mosaic view">
  <img src="./images/readme/library_list_full.webp" width="300" alt="Library in detailed list view">
</p>
<p align="center">
  <img src="./images/readme/context_menu.webp" width="300" alt="Hold menu for a book">
  <img src="./images/readme/metadata_editor.webp" width="300" alt="Metadata editor">
</p>

### Navbar

Tabs along the bottom of the Library: your folders, favorites, history, authors, series, tags, languages, To Be Read, reading stats, book statuses, or your own actions. Authors, series, languages, and tags group your books by their metadata instead of by folder. The default tab is where ZenOS opens and what the physical Home button does.

Show icons, labels, or both, and mark the active tab with an underline or a fill. On color screens the fill and underline take your accent color.

**Zen Settings > Interface > Navbar** · [Navbar guide](https://zen-labs.org/zen-os/docs/navbar)

<p align="center">
  <img src="./images/readme/navbar_crop_labels.webp" width="300" alt="Navbar with icons and labels">
  <img src="./images/readme/navbar_crop_icons.webp" width="300" alt="Navbar with icons only">
</p>
<p align="center">
  <img src="./images/readme/navbar_crop_text.webp" width="300" alt="Navbar with labels only">
  <img src="./images/readme/navbar_crop_text_filled.webp" width="300" alt="Navbar with labels only and an accent-filled active tab">
</p>
<p align="center">
  <img src="./images/readme/navbar_crop_filled.webp" width="300" alt="Navbar with icons, labels, and an accent-filled active tab">
  <img src="./images/readme/navbar_crop_underline.webp" width="300" alt="Navbar with icons only and an accent underline under the active tab">
</p>

### Stats

A reading dashboard on its own Navbar tab: books read and finished this year, reading time and speed, pages and time by day and month, your books, and a reading calendar.

**Zen Settings > Extras > Stats** · [Extras guide](https://zen-labs.org/zen-os/docs/extras)

<p align="center">
  <img src="./images/readme/stats.webp" width="300" alt="The Stats overview with reading time, speed, and pages">
</p>

### Reader

**Page browser.** Swipe up in a book for page previews in single page, carousel, or grid view, with a scrubber, search, table of contents, bookmarks, highlights, and font settings (**Aa**) in one place. Hold a page to bookmark or pin it, and turn on **Show full page** in the **Aa** menu to see font changes at actual size.

<p align="center">
  <img src="./images/readme/page_browser_grid.webp" width="300" alt="Page browser in grid view">
  <img src="./images/readme/reader_font_settings.webp" width="300" alt="Font settings in the page browser">
</p>

**Reader controls.** A bottom panel for the book you're reading: book info with progress and today's reading, font, layout, and contrast settings, reader themes, and a book switcher for hopping between recent books. Sliders snap to KOReader's steps, and any setting can become the default for every book. Open it from the page browser's menu, or set swipe up to open it directly.

<p align="center">
  <img src="./images/readme/reader_controls.webp" width="300" alt="Reader controls with the book info card">
  <img src="./images/readme/reader_book_switcher.webp" width="300" alt="Book switcher in Reader controls">
</p>

**Lookup and highlights.** Hold a word and its definition opens in a sheet along the bottom, with action buttons underneath. Drag to select and get highlight, note, lookup, and pin in one menu. Turn on **Choose color when highlighting** to pick a color each time, and give the colors your own names. Tap a saved highlight to change its style, color, or note. Wikipedia, X-Ray, KOAssistant, and AI Assistant show up as buttons when they're installed.

<p align="center">
  <img src="./images/readme/reader_dict.webp" width="300" alt="Dictionary docked at the bottom of the page">
  <img src="./images/readme/reader_highlight.webp" width="300" alt="Highlight menu for a new selection">
</p>
<p align="center">
  <img src="./images/readme/reader_highlight_colors.webp" width="300" alt="Highlight colors with custom names such as Key idea, Quote, and Revisit">
  <img src="./images/readme/reader_highlight_saved.webp" width="300" alt="Menu for a saved highlight with style, color, note, and delete">
</p>

**Footnotes and pins.** Footnotes open in a drawer at the bottom, in your book's font. Pin a page, like a map, and the pin counter in the status bar opens it over the page you're reading, where images zoom and pan.

<p align="center">
  <img src="./images/readme/reader_pin_map.webp" width="300" alt="A pinned map open over the page being read">
  <img src="./images/readme/reader_footnote.webp" width="300" alt="A footnote open in a drawer at the bottom of the page">
</p>

**Status bars, themes, and the end of a book.** Top and bottom status bars with left, center, and right slots for time, battery, chapter, progress, pages, time left, and more, aligned with the book's margins. Pick a reader theme for light mode and one for dark mode, or make your own. Book details shows the cover, description, and progress on one screen, and finishing a book shows a summary and what to read next.

<p align="center">
  <img src="./images/readme/reader.webp" width="300" alt="Reading a book with top and bottom status bars">
  <img src="./images/readme/end_book.webp" width="300" alt="End of book summary">
</p>

**Zen Settings > Reader** · [Reader guide](https://zen-labs.org/zen-os/docs/reader)

### Controls

Swipe down from anywhere for up to nine buttons and brightness and warmth sliders. Built-in buttons cover Wi-Fi, Bluetooth, night mode, rotation, Zen mode, Lockdown, Incognito, USB, screenshots, sleep, restart, and more, and you can add buttons that run any action, plugin, or KOReader menu.

Keep it full or pare it down to a few buttons. Brightness and warmth can share one slider with a switch between them, or each get their own.

**Zen Settings > Interface > Controls** · [Controls guide](https://zen-labs.org/zen-os/docs/controls)

<p align="center">
  <img src="./images/readme/quicksettings_minimal.webp" width="260" alt="Minimal Controls: six buttons, with Zen Settings, Launcher, and Home as buttons and one light slider">
  <img src="./images/readme/quicksettings.webp" width="260" alt="Full Controls with one slider that switches between brightness and warmth">
  <img src="./images/readme/quicksettings_sliders.webp" width="260" alt="Full Controls with separate brightness and warmth sliders">
</p>

### Launcher

Pages of shortcut buttons, plus an optional page of recent books. Buttons can open a folder, a tag, a plugin, a Controls button, or a KOReader menu, and you can sort them into folders and rows with titles. Plugins you install with ZenPM get a button on their own.

**Zen Settings > Interface > Launcher** · [Launcher guide](https://zen-labs.org/zen-os/docs/launcher)

<p align="center">
  <img src="./images/readme/launcher.webp" width="300" alt="Launcher with shortcut buttons">
</p>

### Zen Settings

ZenOS and the KOReader settings you actually use, in one searchable place: Home, Library, Reader, Interface, General, Extras, KOReader, and About. It remembers where you left off, and search finds KOReader's own settings too.

New installs get a short setup guide and tours. Run it again any time from **Zen Settings > About > Setup Guide**.

Wi-Fi and Bluetooth sit under **Zen Settings > General**: switch them on or off, pick a network, or pair a device. Holding the Wi-Fi or Bluetooth button in Controls opens the same lists.

<p align="center">
  <img src="./images/readme/zen_settings.webp" width="260" alt="Zen Settings">
  <img src="./images/readme/network_switcher.webp" width="260" alt="Wi-Fi network picker">
  <img src="./images/readme/bluetooth_switcher.webp" width="260" alt="Bluetooth device picker">
</p>

### Schedules

Brightness, warmth, and night mode can each run on a clock schedule, or brightness and warmth can follow light and dark mode. All of it is optional.

**Zen Settings > General > Schedules** · [General guide](https://github.com/xZenLabs/zen-os/blob/main/docs/general.md)

### Integrations

Themed OPDS catalogs, [Rakuyomi](https://github.com/tachibana-shin/rakuyomi), [kindle.koplugin](https://github.com/kaikozlov/kindle.koplugin), [ZenFM](https://github.com/xZenLabs/zen-fm), and one-tap [ZenPM](https://github.com/xZenLabs/zen-pm) install. Custom icon packs can replace ZenOS and KOReader icons (**Zen Settings > Interface > Appearance > Custom icons**), and Reading Wrapped sums up your year in books.

**Zen Settings > Extras** · [Extras guide](https://zen-labs.org/zen-os/docs/extras) · [Icon packs](https://zen-labs.org/zen-os/docs/icon-packs) · [Actions](https://zen-labs.org/zen-os/docs/actions)

## Compatibility

| Platform | Support |
| --- | --- |
| **KOReader** | 2026.03 or newer. Tested on 2026.07, and checked against KOReader's nightly builds. |
| **Kobo** | Supported, including Bluetooth on supported models. |
| **Kindle** | Supported on Kindles that run KOReader. Newer models pair remotes and keyboards over Bluetooth. |
| **PocketBook** | Supported, including Bluetooth. |
| **Android** | Supported. Map buttons on remotes, keyboards, and controllers paired in Android. |
| **Linux and macOS** | Supported, for desktop KOReader and the KOReader emulator. |

Color screens get an accent color, and some a Vivid colors mode, under **Zen Settings > Interface > Appearance**.

## Installation

Remove **Project: Title** first. ZenOS turns off other conflicting plugins for you.

1. Download `zenos.koplugin.zip` from [Releases](https://github.com/xZenLabs/zen-os/releases).
2. Unzip it and copy the `zenos.koplugin` **folder** (not the zip) into your plugins directory.
3. Restart KOReader. The setup guide walks you through the rest.

| Device | Plugins directory |
| --- | --- |
| **Kobo** | `/mnt/onboard/.adds/koreader/plugins/` |
| **Kindle** | `/mnt/base-us/koreader/plugins/` |
| **PocketBook** | `/mnt/ext1/applications/koreader/plugins/` |
| **Android** | `/sdcard/koreader/plugins/` |
| **Desktop (Linux/macOS)** | `/koreader/plugins/` |

> The final path should look like `.../plugins/zenos.koplugin/main.lua`

The [Installation guide](https://zen-labs.org/zen-os/docs/installation) has more detail, and the [FAQ](https://zen-labs.org/zen-os/docs/faq) covers what to do when ZenOS doesn't show up.

### Updating

ZenOS updates itself on the device. When a new version is out, a dot shows on the Zen icon and **Update ZenOS** offers to install it. Pick the Stable or Beta channel in the same menu.

**Zen Settings > General > Updates** · [Updates guide](https://zen-labs.org/zen-os/docs/updates)

### Coming from Zen UI?

Install the move to ZenOS by hand, once:

1. Download `zen_ui.koplugin.zip` from the [latest release](https://github.com/xZenLabs/zen-os/releases/latest).
2. Unzip it and replace the `zen_ui.koplugin` folder in your plugins directory with the new one. Don't install `zenos.koplugin` next to it.
3. Restart KOReader. It moves your settings over to ZenOS and restarts on its own along the way.

Your old settings stay in `koreader/settings/Zen UI` as a backup. After that, ZenOS updates itself. Stuck? Come by the [Zen Discord](https://discord.zen-labs.org) and we'll help.

## Built to be dependable

Performance, stability, and ease of use come first, and everything is tuned to be easy on your battery. Background work is kept to a minimum, and automatic update checks can be turned off.

Every push to `dev` and `main` runs the full test suite before a release is built, and the tests badge above shows the count from the latest run:

- **Lua specs** run ZenOS's code against KOReader's own LuaJIT and frontend.
- **Emulator tests** start a real KOReader emulator, drive it through Home, the Library, the reader, and Zen Settings, and check what ends up on screen. Pull requests also run them against KOReader's nightly build.
- **Package checks** build the release zips and make sure only plugin files ship and every module the plugin loads is inside.
- **LuaCheck** and a convention lint run in CI and in the repository's commit hooks.

Separate upgrade checks move a Zen UI install over to ZenOS on both the tested and the oldest supported KOReader, and let past releases update themselves to a build of the current code.

If a feature fails to start, ZenOS tells you which one, writes where it broke to the log, and keeps the rest running. If KOReader keeps crashing while it starts, ZenOS starts in safe mode with only the basics on.

## For developers

Read [CONTRIBUTING.md](CONTRIBUTING.md) before your first change, and [ARCHITECTURE.md](ARCHITECTURE.md) before you add or move a file.

### Build and test

```sh
./build.sh                  # build dist/zenos.koplugin.zip and the zen_ui.koplugin compatibility zip
./build.sh --dev            # install into $KOREADER_DIR/plugins (set in .env) and restart it
./luacheck.sh               # LuaCheck and the convention lint
./spec/run lua              # Lua specs
./spec/run smoke            # Lua specs and the emulator tests, in hidden parallel shards
./spec/run full             # smoke plus the package check
```

The tests run on a KOReader emulator build: set `KOREADER_DIR`, or keep a built `koreader/` checkout next to this one. With neither, `./spec/run` builds the pinned KOReader version first. Enable the repository's hooks once with `git config core.hooksPath .githooks`. [spec/README.md](https://github.com/xZenLabs/zen-os/blob/main/spec/README.md) lists every test command.

### Project layout

| Path | What it holds |
| --- | --- |
| `main.lua`, `_meta.lua` | The plugin entry point and its version |
| `modules/` | The features, by area: `library`, `reader`, `interface`, `system`, `settings`, `onboarding` |
| `common/` | Code that several areas share |
| `config/` | Defaults, saved settings, migrations, and the in-app changelog |
| `icons/`, `fonts/`, `locales/` | Assets and translations |
| `spec/` | Lua specs, emulator tests, and fixtures |
| `tools/` | Lint, type check, and translation scripts |
| `docs/` | The guides on the website |

### Home widget API

Plugins can add Home widgets:

```lua
local register = rawget(_G, "__ZENOS_REGISTER_HOME_ITEM")
if register then
    register("my_plugin.summary", function(ctx)
        -- Return a KOReader widget sized to ctx.width and ctx.height.
    end, {
        label = "My summary",
        size = "s",
    })
end
```

- The builder gets `width`, `height`, `is_first_row`, and `module_cfg`.
- Sizes use a height grid: `xs=1`, `s=2`, `m=3`, `l=4`, `xl=10`. A 4:3 screen has 10 units; taller screens get up to 20.
- New widgets start disabled. Users turn them on under **Zen Settings > Home > Widgets**.
- If your plugin loads before ZenOS, register on `ZenOSReady`. Unregister with `_G.__ZENOS_UNREGISTER_HOME_ITEM(id)`.
- Returns `false` for bad arguments or a built-in ID clash. Re-registering an ID replaces it.
- Legacy `__ZEN_UI_*` aliases and `ZenUIReady` still work.
- The builder context and options are typed as `ZenHomeItemContext` and `ZenHomeItemOptions` in `modules/library/home/components/registry.lua`, and status items (`__ZENOS_REGISTER_STATUS_ITEM`) as `ZenStatusItemOptions` in `common/ui/status_bar_registry.lua`.

### Pull requests

- One feature per PR.
- PR to `dev`.
- If you use AI, review and test everything before submitting.
- Match the existing style and feel.

## Translations

Spot a mistake or want to add a language? See [locales/README.md](locales/README.md) and the [Translations guide](https://zen-labs.org/zen-os/docs/translations).

## Credits

ZenOS is original work, but it wouldn't exist without the broader KOReader community. Several open source projects provided components, inspiration, reference implementations, or code that was adapted and built upon:

- **[joshuacant/ProjectTitle](https://github.com/joshuacant/ProjectTitle)** — The plugin that started it all for me. This was my first experience with KOReader plugins and an alternative UI.
- **[qewer33/koreader-patches](https://github.com/qewer33/koreader-patches)** — The bottom navbar and quick settings components. Additional patch approaches and ideas, particularly around UI customization.
- **[sebdelsol/KOReader.patches](https://github.com/sebdelsol/KOReader.patches)** — Patches and UI techniques that informed several of ZenOS's features.
- **[doctorhetfield-cmd/simpleui.koplugin](https://github.com/doctorhetfield-cmd/simpleui.koplugin)** — A fellow KOReader UI plugin that served as an inspiration as well as a model for how to apply language translations throughout the plugin.
- **[Euphoriyy/appearance.koplugin](https://github.com/Euphoriyy/appearance.koplugin)** — ZenOS's modified color picker is adapted from Appearance's color wheel under the GPL-3.0 License.
- **[AndyHazz/bookshelf.koplugin](https://github.com/AndyHazz/bookshelf.koplugin)** — Inspiration for the Bookshelf home preset.
- **[bookorbit/bookorbit](https://github.com/bookorbit/bookorbit)** — Inspiration for the layout of the Dashboard home preset.
- **[kristianpennacchia/zzz-readermenuredesign.koplugin](https://github.com/kristianpennacchia/zzz-readermenuredesign.koplugin)** — Inspiration for the reader search menu redesign
- **[OGKevin/kobo.koplugin](https://github.com/OGKevin/kobo.koplugin)** — Reference for Kobo Bluetooth control, including MediaTek D-Bus and Libra 2 BlueZ behavior.
- **[sabrina553/bluetooth.koplugin](https://github.com/sabrina553/bluetooth.koplugin)** — Reference for PocketBook `netagent` and BlueZ Bluetooth management (GPL-3.0).
- **[Tharavol/bluetooth.koplugin](https://github.com/Tharavol/bluetooth.koplugin)** — Reference for Kobo Sage Realtek Bluetooth bring-up.
- **[rameezk/rebind.koplugin](https://github.com/rameezk/rebind.koplugin)** — The EPUB metadata mutation code is adapted from Rebind under the MIT License.
- **[Phrogz/SLAXML](https://github.com/Phrogz/SLAXML)** — ZenOS vendors SLAXML's parser and DOM serializer under the MIT License.
- **[certifi](https://github.com/certifi/python-certifi)** — The bundled Mozilla CA certificate data is distributed under the Mozilla Public License 2.0.

The complete copyright and license texts for these embedded metadata components are in [modules/library/metadata/LICENSES.md](https://github.com/xZenLabs/zen-os/blob/main/modules/library/metadata/LICENSES.md).

Thank you to everyone who published their KOReader work openly.

## Community

Come hang out on the [Zen Discord](https://discord.zen-labs.org) for help or to chat. Bugs and ideas go to [GitHub Issues](https://github.com/xZenLabs/zen-os/issues), or use **Zen Settings > About > Report a Bug** on your device.

## Security

See [SECURITY.md](SECURITY.md).

## License

ZenOS is licensed under the [GNU AGPL-3.0](https://github.com/xZenLabs/zen-os/blob/main/LICENSE.md), like KOReader, from version 5.0.0. Earlier releases remain under the GPL-3.0.

Code that other contributors wrote before the change stays under the [GPL-3.0](https://github.com/xZenLabs/zen-os/blob/main/LICENSES/GPL-3.0-only.txt); section 13 of both licenses allows combining the two. The `SPDX-License-Identifier` line at the top of each source file names the licenses that apply to it.

If you reuse ZenOS code, with or without an AI agent, keep the license and copyright lines, state your changes, and release your project's source under a compatible license.

## Support

ZenOS is free. If it makes your reading better and you'd like to support its development, you can donate through [ZenLabs on Ko-fi](https://ko-fi.com/xzenlabs). Donations are appreciated but never expected. **Zen Settings > About > Support ZenOS** shows the same link as a QR code.
