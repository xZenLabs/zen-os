---
title: Home
category: Home
summary: Create your own e-reader home page
settingsPath: Zen Settings > Home
order: 10
---

<!-- Documentation current through ZenOS v5.0.0. -->

![ZenOS bookshelf home](/images/zen_os/home_bookshelf.webp)

![ZenOS home](/images/zen_os/zen_home.webp)

![ZenOS home page](/images/zen_os/home_simple.webp)

Home is your start page. Pick the widgets you want, stack them how you like, and save the layout as a preset.

## Widgets

Six built-in widgets: **Date and time**, **Featured book**, **Reading stats**, **Reading goals**, **Book strip**, and **Quotes**. Each one takes up a bit of the screen, so you can only enable what fits. At least one stays on.

With **Edit mode** on (default), hold a widget or blank room to edit the layout (for a book, hold it and choose **Edit layout**). Then:

- **Swipe** a widget to move it a step that way, or swipe it onto another place. Holding first is optional.
- **Drag** it slowly to see an outline of where it will go.
- **Drag its corner** to resize it.
- **Tap** a widget to select it. Its **X** (top left) removes it, its **gear** (top right) opens its settings.

Swipes don't change Home pages until you tap **Done**.

**Where:** Zen Settings > Home > Widgets

## Presets

Apply one of the built-in layouts or save your own. Editing a built-in preset makes you a copy, so the original is never lost.

**Where:** Zen Settings > Home > Presets

## Featured book

Shows one big book with cover, details, and progress. Choose **Recently read**, **To Be Read**, or pick a specific book. You can show the description, wrap it under the cover, style the text, and pick what the left and right progress labels show (percent, time left, pages).

Set one or two steps high in **Edit layout**, it becomes a banner: cover, title, progress and a play button. Turn **Dark banner** on to draw it white on black.

**Where:** Zen Settings > Home > Widgets > Featured book

## Book strip

A row (or two) of covers. Sources include Recent, Favorites, To Be Read, Authors, Series, Languages, Tags, Collections, a folder, Kindle Library (with [kindle.koplugin](https://github.com/kaikozlov/kindle.koplugin)), or up to 40 hand-picked books.

Turn on **Controls** to add up to seven tabs above the strip. Tabs can switch the source (including Unread, Reading, On hold, Finished) or run an action, Control, plugin menu, or KOReader menu.

**Where:** Zen Settings > Home > Widgets > Book strip

## Reading stats and goals

**Reading stats** shows three numbers of your choice: pages today, time today, day streak, pages this week, or time this week.

**Reading goals** tracks daily and weekly pages or time, plus monthly and yearly pages, time, or books.

**Where:** Zen Settings > Home > Widgets > Reading stats / Reading goals

## Book lists

Book lists show a set of books as a **Mosaic** of covers or a **List** with titles:

- **Continue reading**: your other books in progress.
- **To be read** and **Up next in series**.
- **Discover**: books you have not started, in a new shuffle each day. Tap the arrows in its title for another.
- **Recently added**: the newest files in your library.
- **Finished this year**.
- **Pick back up**: books in progress you have not opened for two weeks.

Discover and Recently added show the books the cover view has indexed.

**Where:** Home > Edit layout > Add widget

## Tiles

**Stat** is one number in its own box: time or pages read over a period, books finished, or a count of your books, authors, series, collections or to-be-read list. A library count, and the **Search** tile, open their view on a tap.

**Streak** shows the days you have read in a row, with a dot for each of the last seven days.

**Where:** Home > Edit layout > Add widget

## Quotes

Mix built-in quotes, your own quote files, and your highlights. Swipe sideways to flip through them. Tap a highlight to jump to it in the book. Every quote shows once before the deck reshuffles.

**Style** picks **Centered** or **Card**: a card has a label, the quote from the left and its book and author at the bottom, and suits a tile a third or half the page wide.

**Where:** Zen Settings > Home > Widgets > Quotes > Quote sources

### Adding your own quotes

Put quotes in `koreader/settings/ZenOS/quotes.lua`, or drop extra `.lua` files in `koreader/settings/ZenOS/quotes/`. Turn each file on under **Quote sources > Custom quotes**.

```text
koreader/settings/ZenOS/
├── quotes.lua
└── quotes/
    ├── philosophy.lua
    └── favorites.lua
```

```lua
return {
    { text = "Quote text", author = "Author", title = "Book title" },
    { text = "Quote text", author = "Author" },
    "Plain quote without author",
}
```

## Other bits

- **Show top status bar** toggles the status bar on Home.
- Date/time, stats, and quotes can auto-size their text to fit, or use a fixed size.
- Books with a page map show the same stable page numbers here as in the reader.
