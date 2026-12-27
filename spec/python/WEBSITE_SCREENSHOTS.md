# Website screenshots

`images/docs/` is the only copy of the README's and the website's ZenOS images. The website
serves it as `/images/zen_os/`, and every push to `main` deploys it with the docs.

`./spec/run website-screenshots` creates review artifacts only, unless you add `--update-docs`
to replace the captured images in `images/docs/`. It never writes to the website repository
or to the Calibre library.

Create the ignored local profile before capturing:

```sh
cp spec/python/website_screenshot_books.example.json .website-screenshot-books.json
```

Set the optional top-level `quote` to the exact text of a built-in Home quote. The capture
fails if the quote is not present in `modules/library/home/quote_list.lua`.

Each book record has four required fields and optional metadata overrides:

- `calibre_id`: the record verified against `metadata.db`, or `null` for a direct-only book.
- `expected_title`: the title that must agree with the Calibre record.
- `direct_path`: an optional absolute path or path relative to `calibre_root`. When supplied,
  it overrides a stale Calibre directory while ID/title verification still runs.
- `role`: `featured`, `reader`, or `library`. Exactly one featured and one reader book are
  required. Two optional extra roles sit outside the twelve and are staged apart from the
  Library: `map`, a book with a map image for `reader_pin_map`, and `footnotes`, a book with
  `epub:type="noteref"` links in a chapter for `reader_footnote`.
- `keywords`: a string or list of the book's actual tags. These override embedded metadata and
  are shown in Library list screenshots.
- `authors`: the author text to show when a direct filename does not contain display-ready
  metadata.

The profile contains exactly twelve Library books in newest-to-oldest recent order. That order drives
the Home recent widgets; a scenario may pin a specific Library list showcase order.

Use `--list` to inspect the tracked 59-screen catalog, `--audit` to check documentation and
carousel references, or capture with `--screen ID`, `--group GROUP`, or `--all`. OPDS and
`update_available.png` are intentionally outside the automated catalog.

`icons_solar`, `icons_mono`, `icons_gradient`, and `icons_fluent` capture the same Controls
screen with Solar Colour, Solar Mono, Streamline Flex Gradient, and Fluent Color icons.
Each uses a separate emulator session. Install `zen-solar-colour`, `zen-solar-mono`,
`zen-streamline-flex-gradient`, and `zen-fluent-color` under
`KOREADER_DIR/icons/zen/` before capturing these screens; the fixture copies their assets into
the temporary `KO_HOME` and enables only the selected pack. A missing pack fails the capture.
The fixtures use full-opacity pastel sage (`#A8D5BA`), cobalt (`#2456D6`), violet (`#7638C8`),
and pastel blue (`#AACDE8`) accents respectively. Sage and pastel blue use dark badge
text; cobalt and violet use white text, each with at least 4.5:1 contrast against its fill.
Their Navbar shows Library, Authors, Tags, History, Favorites, Series, and Home as icons.
Controls include **Zen Settings** using `appbar.settings` and a themed Home tab at the top right.
Gradient omits the unthemed Zen control.
`launcher_solar`, `launcher_mono`, `launcher_gradient`, and `launcher_fluent` show the
Launcher with the same packs, accents, and Navbar tabs over the Library.
All icon-pack captures, including the Navbar styles, disable background hatching and custom
icon inversion with dark mode.

The Library screenshots `navbar_underline_above`, `navbar_underline_below`, `navbar_filled`,
and `navbar_outlined` compare accent-colored active tabs using Solar Colour in a separate
session with teal (`#007F73`) to keep underline labels readable. Underline-above and outlined
use icons only; underline-below and filled include labels.
Each fixture explicitly sets the style flags so a saved or previously captured style cannot
add another highlight.

`koreader_stock_menu` runs in its own session with ZenOS and every other plugin KOReader's
checkout does not track disabled, for a plain KOReader "before" image. The `navbar_crop_*`
screens keep the bottom half of the Library (`crop_bottom`); the filled and underline ones use
a separate session with a teal (`#007F73`) accent on the default icons.

The `plugin_*` screens run the plugin API guide's example plugin in its own session, with its
timer started.

Reader highlight screens select real words on the page (`span`), and `reader_dict` holds a
word for the docked dictionary. Captures dock the dictionary and turn on color choice with a
few custom color names, whatever the baseline settings say.

Every capture clears and replaces `spec/.artifacts/screenshots/`. Website-ready PNGs are written
directly into that folder; raw frames are temporary. To also copy the screenshots to another
folder, pass a new or empty path:

```sh
./spec/run website-screenshots --all --output ~/Desktop/zenos-website-images
```

Review `report.json` and the images, then capture again with `--update-docs`. Images nothing
uses are left out. The workflow rejects an output path inside the website repository.

Each isolated session uses `settings.reader.lua`, `settings/ZenOS/config.lua`, and
`settings/ZenOS/reader.lua` from `KOREADER_DIR` as a read-only baseline when those files
exist. It copies the ZenOS stores and only the reader-layout keys from the global settings
into the temporary `KO_HOME`; device, account, startup, and unrelated plugin settings are
not inherited. Deterministic capture values then override paths, locale, light mode, and
library status content. The library uses the custom time / empty / Wi-Fi+battery status row
with the stock KOReader titlebar hidden; the Zen reader preset is applied and screenshots
open at page 10.
