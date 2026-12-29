import os
import tempfile
import time
from datetime import timedelta
from pathlib import Path

import pytest

from website_screenshots import FIXED_LOCAL_TIME, StagedBook, _seed_statistics
from zen_driver import ZenDriver, launch, stop, wait_for_socket


pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1",
    reason="set ZEN_UI_RUN_EMULATOR=1 to run a real KOReader emulator",
)


def _state(driver):
    return driver.command("stats_overview_state", title="Birch")


@pytest.fixture(params=[(600, 800), (800, 600)], ids=["portrait", "landscape"])
def stats(request):
    width, height = request.param
    with tempfile.TemporaryDirectory(prefix="zen-books-") as temporary:
        root = Path(temporary)
        home, library, socket = root / "home", root / "library", root / "driver.sock"
        (home / "settings").mkdir(parents=True)
        library.mkdir()
        books = []
        for title in ("Maple", "Birch"):
            book = library / f"{title}.txt"
            book.write_text("Sample text\n")
            books.append(StagedBook(None, title, "Author", None, book, book, "sample", "txt"))
        _seed_statistics(home, books)
        process = launch(
            Path(os.environ["KOREADER_DIR"]), home, socket, library, language="en",
            zen_config_source=FIXED_LOCAL_TIME.strftime(
                'return { _meta = { wrapped_shown_for = "%Y" }, updater = { update_auto_check = false } }'
            ),
            env_overrides={
                "EMULATE_READER_W": str(width),
                "EMULATE_READER_H": str(height),
                "ZEN_UI_SHOWCASE_TIMESTAMP": str(int(FIXED_LOCAL_TIME.timestamp())),
            },
        )
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)
            assert driver.command("showcase_navbar", mode="few_items")["ok"]
            assert driver.command("activate_navbar_tab", id="stats")["ok"]
            deadline = time.monotonic() + 10
            while not _state(driver)["ok"] and time.monotonic() < deadline:
                time.sleep(0.1)
            assert _state(driver)["today_pages"] == 24
            yield driver
        finally:
            stop(process)


def _tap(driver, action, index=None):
    state = _state(driver)
    if action == "popup_title":
        target = state.get("popup_title")
    else:
        target = next((t for t in state["targets"]
                       if t["action"] == action and t.get("index") == index), None)
    assert target, (action, index, state)
    if action == "pick":
        # Select the date by tapping the cover, on the right of the day cell.
        x = target["x"] + target["w"] * 3 // 4
    else:
        x = target["x"] + (20 if action in ("book", "popup_title") else target["w"] // 2)
    y = target["y"] + target["h"] // 2
    assert driver.command("screen_tap", x=x, y=y)["ok"]
    return _state(driver)


def _next_day(driver):
    tomorrow = FIXED_LOCAL_TIME + timedelta(days=1)
    assert driver.command("configure_showcase", timestamp=int(tomorrow.timestamp()), wifi=True)["ok"]
    assert driver.command("refresh_clock")["ok"]
    state = _state(driver)
    assert state["day"] == tomorrow.day
    return state


@pytest.mark.parametrize("via_popup", [False, True], ids=["calendar-row", "day-details"])
def test_calendar_book_keeps_its_date_and_back_route(stats, via_popup):
    yesterday = FIXED_LOCAL_TIME - timedelta(days=1)
    _tap(stats, "tab", 3)
    assert _tap(stats, "pick", yesterday.day)["calendar_day"] == yesterday.day
    if via_popup:
        assert _tap(stats, "details")["popup_title"]
        book = _tap(stats, "popup_title")
    else:
        book = _tap(stats, "book")
    assert book["page"] == 3 and book.get("book_id") == 2
    assert book["book_date"] == {"y": yesterday.year, "m": yesterday.month, "d": yesterday.day}
    assert (book["book_pages"], book["book_seconds"]) == (9, 9 * 71)
    assert not book.get("popup_title")

    activity = _tap(stats, "book_activity")
    assert activity["book_id"] == book["book_id"]
    assert any(target["action"] == "book_summary" for target in activity["targets"])

    # Only the Overview's Read today detail follows the current day.
    after = _next_day(stats)
    assert any(target["action"] == "book_summary" for target in after["targets"])
    for field in ("page", "book_id", "book_date", "book_pages", "book_seconds"):
        assert after[field] == book[field]
    back = _tap(stats, "back")
    assert back["page"] == 3 and back["calendar_day"] == yesterday.day
    assert back.get("book_id") is None
    assert bool(back.get("popup_title")) == via_popup


def test_book_activity_switches_in_place(stats):
    book = _tap(stats, "book")
    activity = _tap(stats, "book_activity")
    summary = _tap(stats, "book_summary")
    for state in (activity, summary):
        assert state["book_id"] == book["book_id"]
        assert state["snapshot_id"] == book["snapshot_id"]
    assert any(t["action"] == "book_activity" for t in summary["targets"])
    assert _tap(stats, "back").get("book_id") is None


def test_overview_book_follows_today(stats):
    book = _tap(stats, "book")
    assert book["book_id"] == 1 and book.get("book_date") is None
    assert (book["book_pages"], book["book_seconds"]) == (24, 38 * 60)
    next_day = _next_day(stats)
    assert next_day["book_id"] == 1 and next_day.get("book_date") is None
    assert (next_day["book_pages"], next_day["book_seconds"]) == (0, 0)
