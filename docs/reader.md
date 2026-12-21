---
title: Reader
category: Reader
summary: Configure reader appearance, controls, lookup tools, and page navigation.
settingsPath: Zen Settings > Reader
order: 50
---

<!-- Documentation current through ZenOS v5.0.0. -->

![Reader](/images/zen_os/reader.webp)

Everything for the reading screen: status bars, themes, the page browser, reader controls, lookup, pins, and the end-of-book screen.

## Page browser

![Page browser grid](/images/zen_os/page_browser_grid.webp)

Swipe up while reading. You get page previews, a scrubber, search, table of contents, bookmarks, and font settings (**Aa**) all in one place. Switch between single page, carousel, and grid views.

- Hold a page preview to bookmark or pin it.
- Turn on **Edit hidden flows** (Zen Settings > Reader > Navigation > Page Browser) to also start a hidden flow or restart the regular flow from that hold menu (off by default). It needs KOReader's **Custom hidden flows** and its **Edit mode** on for the book. Hidden pages stay visible, hatched, while editing.
- Turn on **Edit custom TOC chapters** (off by default) and enable KOReader's **Custom table of contents** and its **Edit mode** for the book. Hold a page preview, then tap the chapter button to add, edit or remove a chapter. Hold the button to start an untitled chapter.
- Books with a page map show their real page numbers everywhere.
- Chapters with subchapters fold like KOReader's table of contents: only top-level chapters show, except the one you are reading. Tap the arrow (or press Right/Left) to unfold or fold.
- Turn on **Show chapter page counts** (Zen Settings > Reader > Navigation) to show each chapter's length in parentheses after its title (off by default).
- Turn on the **Book details** tab if you want it (off by default).
- In **Aa**, open the three-dot menu and enable **Show full page** to see changes at actual size.

**Where:** Zen Settings > Reader > Navigation > Page Browser

## Swipe up gesture

Choose what swiping up from the bottom does: Zen page browser, Reader controls, KOReader's reader menu, nothing, or any action/Control/plugin/menu you pick.

**Where:** Zen Settings > Reader > Navigation > Bottom swipe gesture

## Brightness and warmth gestures

Slide a finger up or down the left edge for brightness, or the right edge for warmth on devices that have it. The light follows your finger, and about 70% of the screen height covers the full range. This works in the Library too.

The edges come from KOReader's gesture manager. Any edge set to only **Increase/Decrease frontlight brightness** or **warmth**, with the amount left to the gesture, follows your finger. Edges with other actions or a fixed amount work as before.

A slider at the top shows the level. Turn it off while reading with **Show brightness and warmth slider**.

**Where:** Zen Settings > Reader > Appearance > Show brightness and warmth slider

## Reader controls

![Reader menu](/images/zen_os/reader_menu.webp)

A bottom panel with tabs for Book info, Font, Contrast, Page, Document, Themes, and Book switcher, plus optional buttons such as Profiles and Vocabulary builder. **Book info** opens first, with the cover, progress, today's reading, and buttons for search, bookmarks, and chapters; **Book switcher** hops between recent books. Settings show three rows at a time; swipe or use the arrows to page.

- Sliders snap to KOReader's steps. A notch marks your default.
- Use the three-dot menu on a setting to **Set as default** or **Reset**. A default applies to every book, replacing the value each book had saved; changing the setting in a book afterwards affects only that book.
- **Profiles** saves and applies sets of reader settings (uses KOReader's Profiles plugin).
- **Themes** switches reader themes for light/dark mode.
- PDF/CBZ get a **Contrast** tab instead of Font.

The **Reader controls** row in settings opens the button list: reorder, hide, rename, or add buttons (actions, Controls, plugin menus, KOReader menus). Optional buttons include **Page Browser** and **KOReader reader menu**.

**Where:** Zen Settings > Reader > Navigation > Reader controls

## Status bars

The reader has a top and bottom bar, each with left, center, and right slots. Fill them with time, battery, Wi-Fi, brightness, RAM, disk, custom text, title, author, chapter, progress, or pages.

**Top bar** extras: font, separator, bottom border, use the border as a progress bar with chapter marks, colored icons, and hide in CBZ/PDF.

**Bottom bar** extras: Zen presets (built-in or save your own), font, hide in CBZ/PDF, and KOReader's own footer options. You can also pick how **time left in chapter** reads (`5 min left in chapter`, `5 min left`, `5m`, or `hh:mm`).

**Align status bars with book margins** is on by default.

**Where:** Zen Settings > Reader > Appearance > Top status bar / Bottom status bar

## Reader themes

Set one theme for light mode and one for dark mode. Make your own with a name, background color, text color, and font.

**Where:** Zen Settings > Reader > Appearance > Reader themes

## Lookup and highlight menus

![Dictionary lookup menu](/images/zen_os/reader_dict.webp)

![Highlight menu](/images/zen_os/reader_highlight.webp)

Hold a word for **Zen quick lookup**: definition plus action buttons. Hold and drag to highlight for the **Zen highlight menu**: highlight, note, lookup, and more in one place.

Wikipedia, X-Ray, KOAssistant, and AI Assistant show up as buttons when installed, turned on or off for each menu. Turn on **Show labels** to see names next to icons. **Show other items** keeps the remaining KOReader and plugin options: in the highlight menu they sit behind the three-dot **More** button.

**Where:** Zen Settings > Reader > Highlight, and Zen Settings > Reader > Lookup

## Footnotes and pinned pages

Footnotes open in a popup at the bottom (or side in landscape) using your book's font and theme. Tap to expand into the reader, swipe down or tap outside to close.

**Pins** save a page you want to come back to. Tap **Pin** in the highlight or lookup menu, or hold a page in the page browser. Pinned pages show a pin counter in the bottom bar: tap to open them, hold to pin/unpin the current page.

The pin popup shows a scrollable preview. Swipe sideways to switch pins, tap the content to jump there. Images can zoom and pan. Position, font, and size are in the popup's three-dot **Settings**.

After any jump (footnote, pin, TOC, page browser) a **Return to page** tab shows in the bottom bar for 30 seconds.

**Where:** Zen Settings > Reader > Footnotes and pinned pages

## End of book

When you finish a book you get a summary screen with highlights, stats for that book, and what to read next (same author, next in series). Reorder or hide widgets and tap **Preview** to see it on the current book. An optional **Delete** button is under **Widgets > Featured book > Buttons**.

**Where:** Zen Settings > Reader > End of book

## Annotation viewer

Your bookmarks, highlights, notes, and pinned pages in one list, for this book or all books. Open it from the **Bookmarks** button in Reader controls or the bookmarks tab of the page browser.

- **Details**: what each entry shows. **Book title** and **Author** can be **Auto** (shown only when listing all books), **Show**, or **Hide**. **Chapter**, **Page**, **Date**, and **Label** turn on or off.
- **Preview length**: **Short**, **Standard**, or **Long** text previews.
- **Text size**: 10 to 40 (default 18).

**Where:** Zen Settings > Reader > Annotation viewer

## Book details

![Book details](/images/zen_os/reader_book_details.webp)

Full-screen cover, details, description, and progress. Open it from the Book info card in Reader controls, or turn on the page browser's **Book details** tab.

## Other settings

- **Restore library location on exit** (under **Navigation**) puts you back where you were in the Library.
- **Flash on every CBZ page turn** (under **Appearance**) does a full refresh for cleaner comics (on by default).
