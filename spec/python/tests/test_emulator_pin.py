import os
import re
import tempfile
from pathlib import Path

import pytest

from zen_driver import ZenDriver, launch, stop, wait_for_socket


@pytest.mark.skipif(os.environ.get("ZEN_UI_RUN_EMULATOR") != "1", reason="requires emulator")
def test_pin_enrollment_wake_and_lockdown():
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

            assert driver.command("open_settings_page", direct=True)["ok"]
            driver.select("extras", "pin", "wake")
            enter("0123")
            enter("1111")
            assert not driver.command("pin_event")["wake"]
            driver.tap_id("pin_cancel")
            driver.select("wake")
            enter("01230123")
            driver.wait_ids(gone=("pin_pad",))
            assert driver.command("pin_event")["wake"]
            driver.select("lockdown")
            enter("0123")
            assert driver.command("pin_event")["guard"]
            driver.select("change_pin")
            enter("01239876")
            driver.tap_id("pin_cancel")
            driver.select("change_pin")
            enter("012398769876")
            driver.wait_ids(gone=("pin_pad",))
            driver.select("remove_pin")
            enter("0123")
            driver.wait_ids("pin_pad")
            enter("9876")
            cleared = driver.command("pin_event", event="resume")
            assert not cleared["wake"] and not cleared["guard"]
            assert "pin_pad" not in driver.ids()
            driver.select("lockdown")
            enter("01230123")
            assert not driver.command("pin_event", event="resume")["wake"]
            assert "pin_pad" not in driver.ids()
            driver.select("wake")
            enter("0123")
            driver.select("position", "position:7")
            assert driver.command("close_settings_page")["ok"]
            stop(process)
            process = launch(Path(os.environ["KOREADER_DIR"]), home, socket, library, initialize_settings=False)
            wait_for_socket(socket)
            driver.command("pin_event", event="resume")
            keys = driver.wait_ids("pin_pad", "pin_1", "pin_0")
            assert "pin_cancel" not in keys
            assert keys["pin_1"]["bounds"]["x"] < keys["pin_pad"]["bounds"]["w"] // 10
            assert keys["pin_0"]["bounds"]["y"] > keys["pin_pad"]["bounds"]["h"] * 2 // 3
            driver.screenshot(Path(__file__).parents[2] / ".artifacts" / "pin-pad.png", golden=False)
            enter("1234")
            driver.wait_ids("pin_pad")
            enter("01")
            driver.command("pin_event", event="suspend")
            driver.command("pin_event", event="resume")
            enter("09")
            driver.tap_id("pin_erase")
            enter("123")
            driver.wait_ids(gone=("pin_pad",))
            assert driver.command("pin_event", event="lockdown")["lockdown"]
            enter("1234")
            driver.tap_id("pin_cancel")
            assert driver.command("pin_event", event="lockdown")["lockdown"]
            enter("0123")
            assert not driver.command("pin_event")["lockdown"]
        finally:
            stop(process)
        saved = (home / "settings" / "ZenOS" / "config.lua").read_text()
        assert '"0123"' not in saved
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
