# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

import hashlib
import os
import re
import shutil
import tempfile
import time
from pathlib import Path

import pytest
from PIL import Image, ImageChops

from zen_driver import ZenDriver, launch, stop, wait_for_socket


def same(first, second, mask=None):
    """Whether two screenshots match, outside mask (bounds such as the clock's)."""
    with Image.open(first) as a, Image.open(second) as b:
        a, b = a.convert("RGB"), b.convert("RGB")
        if mask:
            box = (0, mask["y"], a.width, mask["y"] + mask["h"])  # the whole row: its width follows the time
            a.paste("white", box)
            b.paste("white", box)
        return ImageChops.difference(a, b).getbbox() is None


@pytest.mark.skipif(os.environ.get("ZEN_UI_RUN_EMULATOR") != "1", reason="requires emulator")
@pytest.mark.parametrize("pin", ["0123", "012345"])
def test_pin_enrollment_wake_and_lockdown(pin):
    with tempfile.TemporaryDirectory(prefix="zen-pin-") as tmp:
        root = Path(tmp)
        home, socket = root / "home", root / "driver.sock"
        library = root / "library"
        library.mkdir()
        process = launch(Path(os.environ["KOREADER_DIR"]), home, socket, library,
                         zen_config_source="return { features = { lockdown_mode = true, zen_mode = true }, "
                                           "updater = { update_auto_check = false } }")
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)

            def enter(digits):
                for digit in digits:
                    driver.tap_id("pin_" + digit)

            def switch():  # the checkbox on the Screen lock PIN row in General
                assert driver.command("settings_page_select", id="pin", control=True)["ok"]

            def back(times=1):
                for _i in range(times):
                    assert driver.command("settings_page_back")["ok"]

            assert driver.command("open_settings_page", direct=True)["ok"]
            driver.select("general")
            switch()
            enter("012")
            driver.tap_id("pin_done")  # too short yet
            assert not driver.wait_ids("pin_done")["pin_done"]["enabled"]
            enter("3")
            driver.screenshot(Path(__file__).resolve().parents[2] / ".artifacts" / f"pin-setup-{len(pin)}.png", golden=False)
            driver.tap_id("pin_done")
            assert "pin_done" not in driver.ids()
            enter("1111")
            assert not driver.command("pin_event")["wake"]
            driver.tap_id("pin_cancel")
            switch()
            enter("0123")
            driver.tap_id("pin_done")
            enter("0123")
            driver.wait_ids(gone=("pin_pad",))
            assert driver.command("pin_event")["wake"]
            driver.select("pin", "when", "lockdown")
            enter("0123")
            assert driver.command("pin_event")["guard"]
            back()
            driver.select("change_pin")
            enter("0123")
            enter("987654")
            driver.tap_id("pin_cancel")
            driver.select("change_pin")
            enter("0123")
            enter("987654")
            driver.tap_id("pin_done")
            enter("987654")
            driver.wait_ids(gone=("pin_pad",))
            driver.select("remove_pin")
            enter("012345")
            driver.wait_ids("pin_pad")
            enter("987654")
            cleared = driver.command("pin_event", event="resume")
            assert not cleared["wake"] and not cleared["guard"]
            assert "pin_pad" not in driver.ids()
            driver.select("when", "lockdown")
            enter(pin)
            driver.tap_id("pin_done")
            enter(pin)
            assert not driver.command("pin_event", event="resume")["wake"]
            assert "pin_pad" not in driver.ids()
            back(2)
            switch()  # a PIN is set: turning on needs none
            assert driver.command("pin_event")["wake"]
            driver.select("pin", "when", "on_boot")
            enter(pin)
            back()
            driver.select("options", "position")
            driver.command("slider_preview_dialog", field="pos_x", value=0)
            state = driver.command("slider_preview_dialog", field="pos_y", value=0)
            assert state["values"] == state["preview"] == {"pos_x": 0, "pos_y": 0}
            driver.screenshot(Path(__file__).resolve().parents[2] / ".artifacts" / "pin-position-dialog.png", golden=False)
            assert driver.command("slider_preview_dialog", button="accept")["ok"]
            assert driver.command("close_settings_page")["ok"]
            stop(process)
            config = home / "settings" / "ZenOS" / "config.lua"
            if len(pin) == 4:
                # PINs created before the length selector had no length field.
                saved, count = re.subn(r'\["length"\] = 4,', '', config.read_text())
                assert count == 1
                config.write_text(saved)
            spec = Path(__file__).resolve().parents[2]
            delay = "disable" if len(pin) == 4 else "0.1"
            image = str(spec / "fixtures" / "mountain_gray.jpg")
            if len(pin) == 6:
                settings = home / "settings.reader.lua"
                sleep = f'["screensaver_type"] = "document_cover", ["screensaver_document_cover"] = "{image}", '
                kept = re.sub(r'\["screensaver_(type|document_cover)"\] = [^\n]*\n', '', settings.read_text())
                settings.write_text(kept.replace("return {", "return { " + sleep, 1))
            process = launch(Path(os.environ["KOREADER_DIR"]), home, socket, library, initialize_settings=False)
            wait_for_socket(socket)
            # KOReader asks at startup too, over the sleep image when there is one.
            assert "pin_cancel" not in driver.wait_ids("pin_pad", "pin_1")
            startup = spec / ".artifacts" / f"pin-pad-startup-{len(pin)}.png"
            driver.screenshot(startup, golden=False)
            clock = driver.wait_ids("pin_status")["pin_status"]["bounds"]
            assert driver.command("pin_event", event="sleep", delay=delay, image=image)["screensaver"]
            driver.wait_ids(gone=("pin_pad",))
            before = root / "asleep.png"
            driver.screenshot(before, golden=False)
            assert driver.command("pin_event", event="wake")["screensaver"]
            keys = driver.wait_ids("pin_pad", "pin_1", "pin_0")
            assert "pin_cancel" not in keys
            assert keys["pin_1"]["bounds"]["x"] < keys["pin_pad"]["bounds"]["w"] // 10
            assert keys["pin_0"]["bounds"]["y"] > keys["pin_pad"]["bounds"]["h"] * 2 // 3
            overlay = spec / ".artifacts" / f"pin-pad-{len(pin)}.png"
            driver.screenshot(overlay, golden=False)
            with Image.open(before) as asleep, Image.open(overlay) as awake:
                bounds = ImageChops.difference(asleep.convert("RGB"), awake.convert("RGB")).getbbox()
                assert bounds and bounds[0] > 0 and bounds[1] > 0
                assert bounds[2] < asleep.width and bounds[3] < asleep.height
            assert same(startup, overlay, clock) == (len(pin) == 6)
            assert driver.command("screen_tap", x=10, y=10)["ok"]
            enter("1" * len(pin))
            driver.wait_ids("pin_pad")
            enter("01")
            assert driver.command("pin_event", event="suspend")["screensaver"]
            driver.wait_ids(gone=("pin_pad",))
            assert driver.command("pin_event", event="wake")["screensaver"]
            enter("09")
            driver.tap_id("pin_erase")
            enter(pin[1:])
            driver.wait_ids(gone=("pin_pad",))
            assert not driver.command("pin_event")["screensaver"]
            if len(pin) == 4:
                # The existing KOReader gesture lock remains a separate step.
                assert driver.command("pin_event", event="sleep", delay="gesture", image=image)["screensaver"]
                driver.command("pin_event", event="wake")
                driver.wait_ids("pin_pad")
                shot = root / "gesture.png"
                driver.screenshot(shot, golden=False)
                # KOReader's gesture hint stays hidden until the PIN is accepted.
                assert same(shot, overlay, clock)
                enter(pin)
                driver.wait_ids(gone=("pin_pad",))
                assert driver.command("pin_event")["screensaver"]
                driver.screenshot(shot, golden=False)
                assert not same(shot, before)
                assert driver.command("screen_tap", x=10, y=10)["ok"]
                assert not driver.command("pin_event")["screensaver"]
            else:
                driver.command("pin_event", event="resume")
                driver.wait_ids("pin_pad")
                again = root / "again.png"
                driver.screenshot(again, golden=False)
                assert same(again, startup, clock)
                enter(pin)
                driver.wait_ids(gone=("pin_pad",))
            assert driver.command("pin_event", event="lockdown")["lockdown"]
            enter("1" * len(pin))
            driver.tap_id("pin_cancel")
            assert driver.command("pin_event", event="lockdown")["lockdown"]
            enter(pin)
            assert not driver.command("pin_event")["lockdown"]
        finally:
            stop(process)
        saved = (home / "settings" / "ZenOS" / "config.lua").read_text()
        assert f'"{pin}"' not in saved
        reset, count = re.subn(r'\["pin"\] = \{[^}]*\},?', '', saved)
        assert count == 1
        (home / "settings" / "ZenOS" / "config.lua").write_text(reset)
        process = launch(Path(os.environ["KOREADER_DIR"]), home, socket, library, initialize_settings=False)
        try:
            wait_for_socket(socket)
            assert not driver.command("pin_event", event="resume")["wake"]
            assert "pin_pad" not in driver.ids()
        finally:
            stop(process)


@pytest.mark.skipif(os.environ.get("ZEN_UI_RUN_EMULATOR") != "1", reason="requires emulator")
def test_pin_startup_and_dpad():
    salt = "0123456789abcdef0123456789abcdef"
    digest = hashlib.sha256((salt + "1590").encode()).hexdigest()
    with tempfile.TemporaryDirectory(prefix="zen-pin-") as tmp:
        root = Path(tmp)
        socket, library = root / "driver.sock", root / "library"
        library.mkdir()
        image = root / "images" / "a.jpg"
        image.parent.mkdir()
        shutil.copy(Path(__file__).resolve().parents[2] / "fixtures" / "mountain_gray.jpg", image)
        process = launch(Path(os.environ["KOREADER_DIR"]), root / "home", socket, library,
                         zen_config_source=f'return {{ pin = {{ enabled = true, on_boot = true, salt = "{salt}", digest = "{digest}", '
                                           f'custom_image = true, image = "{image}" }}, '
                                           "updater = { update_auto_check = false } }")
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)
            keys = lambda *names, **kw: driver.command("pin_keys", keys=names, **kw)
            driver.wait_ids("pin_pad")
            artifacts = Path(__file__).resolve().parents[2] / ".artifacts"
            shot = artifacts / "pin-pad-image.png"
            driver.screenshot(shot, golden=False)
            with Image.open(shot) as pad:
                assert pad.convert("L").crop((0, 0, pad.width, 100)).getextrema() != (255, 255)
            # Every 4th wrong PIN makes the next try wait, right or not.
            keys(*"1111" * 4)
            assert "Try again" in driver.wait_ids("pin_title")["pin_title"]["text"]
            keys(*"1590")
            driver.wait_ids("pin_pad")
            time.sleep(11)
            # Back cannot dismiss it; number keys enter digits.
            keys("Back", "1", "5", "8", "Backspace", "9", "0")
            driver.wait_ids(gone=("pin_pad",))

            # Without the image file the keypad is on a plain page.
            image.rename(image.with_name("b.jpg"))
            keys(no_touch=True)
            driver.command("pin_event", event="resume")
            driver.wait_ids("pin_pad")
            shot = artifacts / "pin-pad-dpad.png"
            driver.screenshot(shot, golden=False)
            with Image.open(shot) as pad:
                assert pad.convert("L").crop((0, 0, pad.width, 100)).getextrema() == (255, 255)
                # The highlighted key is black up to its rounded corners.
                key = driver.ids()["pin_5"]["bounds"]
                assert pad.convert("L").getpixel((key["x"], key["y"])) == 255
                assert pad.convert("L").getpixel((key["x"] + key["w"] // 2, key["y"] + 4)) == 0
            # From 5: 1, 5, 9, then 0 past the missing Cancel key, wrapping both ways.
            keys("Up", "Left", "Press", "Down", "Right", "Press", "Right", "Down", "Press",
                 "Down", "Right", "Press")
            driver.wait_ids(gone=("pin_pad",))

            assert driver.command("open_settings_page", direct=True)["ok"]
            driver.select("general")
            driver.screenshot(artifacts / "pin-settings-general.png", golden=False)
            driver.select("pin")
            driver.screenshot(artifacts / "pin-settings.png", golden=False)
            driver.select("when")
            driver.screenshot(artifacts / "pin-settings-when.png", golden=False)
            assert driver.command("settings_page_back")["ok"]
            driver.select("options")
            driver.screenshot(artifacts / "pin-settings-options.png", golden=False)
            assert driver.command("settings_page_back")["ok"]
            driver.select("change_pin")
            keys(*"1590", *"12345")
            # Down from 5 to 8, 0 and Done; highlights are painted one key at a time.
            keys("Down", "Down", "Down")
            driver.screenshot(artifacts / "pin-setup-dpad.png", golden=False)
            keys("Press")
            assert driver.wait_ids("pin_title")["pin_title"]["text"] == "Confirm PIN"
            keys(*"12345")
            driver.wait_ids(gone=("pin_pad",))

            driver.select("options")
            # Turning the custom image off keeps the chosen file.
            for choice in (False, True):
                driver.select("custom_image")
                assert driver.command("pin_event")["pin_image"] == {"custom": choice, "path": str(image)}
            driver.select("choose_image")
            driver.screenshot(artifacts / "pin-image-chooser.png", golden=False)
        finally:
            stop(process)


@pytest.mark.skipif(os.environ.get("ZEN_UI_RUN_EMULATOR") != "1", reason="requires emulator")
@pytest.mark.parametrize("start", ["filemanager", "last"])
def test_pin_startup_shows_the_book_cover(start):
    salt, digest = "0" * 32, "0" * 64
    spec = Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory(prefix="zen-pin-") as tmp:
        root = Path(tmp)
        home, socket, library = root / "home", root / "driver.sock", root / "library"
        library.mkdir()
        book = library / "book.epub"
        shutil.copy(spec / "fixtures" / "library" / "wasteland123456789011.epub", book)
        config = home / "settings" / "ZenOS" / "config.lua"
        config.parent.mkdir(parents=True)
        config.write_text(f'return {{ pin = {{ enabled = true, on_boot = true, salt = "{salt}", digest = "{digest}" }}, '
                          "updater = { update_auto_check = false } }")
        (home / "settings.reader.lua").write_text(
            f'return {{ ["home_dir"] = "{library}", ["lastfile"] = "{book}", ["start_with"] = "{start}", '
            '["quickstart_shown_version"] = 999999999999, ["screensaver_type"] = "cover", '
            '["screensaver_img_background"] = "black" }')
        process = launch(Path(os.environ["KOREADER_DIR"]), home, socket, library, initialize_settings=False)
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)
            driver.wait_ids("pin_pad")
            shot = spec / ".artifacts" / f"pin-pad-cover-{start}.png"
            driver.screenshot(shot, golden=False)
            with Image.open(shot) as pad:
                assert pad.convert("L").crop((0, 0, pad.width, 100)).getextrema() != (255, 255)
        finally:
            stop(process)


@pytest.mark.skipif(os.environ.get("ZEN_UI_RUN_EMULATOR") != "1", reason="requires emulator")
def test_pin_lock_screen_options():
    salt = "0123456789abcdef0123456789abcdef"
    digest = hashlib.sha256((salt + "2468").encode()).hexdigest()
    with tempfile.TemporaryDirectory(prefix="zen-pin-") as tmp:
        root = Path(tmp)
        socket, library = root / "driver.sock", root / "library"
        library.mkdir()
        process = launch(Path(os.environ["KOREADER_DIR"]), root / "home", socket, library,
                         zen_config_source=f'return {{ pin = {{ enabled = true, on_boot = true, salt = "{salt}", digest = "{digest}", '
                                           'on_boot = true, message = true, message_text = "If found, call 555 0100", size = 100 }, '
                                           "updater = { update_auto_check = false } }")
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)
            pin = lambda **kw: driver.command("pin_event", **kw)
            enter = lambda digits: [driver.tap_id("pin_" + d) for d in digits]
            found = driver.wait_ids("pin_pad", "pin_note", "pin_status", "pin_9")
            assert found["pin_note"]["bounds"]["y"] > found["pin_9"]["bounds"]["y"]
            driver.screenshot(Path(__file__).resolve().parents[2] / ".artifacts" / "pin-lock-note.png", golden=False)
            # The note opens over the keypad, and a tap closes it.
            driver.tap_id("pin_note")
            driver.wait_ids("pin_note_view")
            assert driver.command("screen_tap", x=found["pin_5"]["bounds"]["x"] + 5, y=found["pin_5"]["bounds"]["y"] + 5)["ok"]
            driver.wait_ids(gone=("pin_note_view",))
            enter("2468")
            driver.wait_ids(gone=("pin_pad",))

            # As a button in the empty key; Ctrl+Alt+L locks. The clock follows KOReader's 12-hour setting.
            pin(event="config", pin={"message_mode": "button"}, twelve=True)
            assert pin(event="hotkey")["locked"]
            assert re.search(r"\d:\d\d [AP]M$", driver.wait_ids("pin_status")["pin_status"]["text"])
            driver.tap_id("pin_note")
            driver.wait_ids("pin_note_view")
            driver.command("pin_keys", keys=["Back"])
            driver.wait_ids("pin_pad", gone=("pin_note_view",))
            enter("2468")
            assert not pin()["locked"]

            # A short sleep does not ask; "PIN on next lock" turns the next one around.
            pin(event="config", pin={"grace": 30})
            pin(event="sleep", delay="disable", image=str(Path(__file__).resolve().parents[2] / "fixtures" / "mountain_gray.jpg"))
            pin(event="wake")
            time.sleep(1)
            assert "pin_pad" not in driver.ids() and not pin()["screensaver"]
            pin(event="config", pin={"grace": 0})
            assert driver.command("open_settings_page", direct=True)["ok"]
            driver.select("general", "pin", "when", "next_lock")
            assert not pin()["next"]
            assert driver.command("close_settings_page")["ok"]
            pin(event="suspend")
            pin(event="resume")
            time.sleep(1)
            assert "pin_pad" not in driver.ids()
            assert pin()["next"]
        finally:
            stop(process)
