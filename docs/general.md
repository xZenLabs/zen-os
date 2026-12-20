---
title: General
category: General
summary: Manage connectivity, power, maintenance, and updates.
settingsPath: Zen Settings > General
order: 70
---

<!-- Documentation current through ZenOS v5.0.0. -->

Device and system stuff: wireless, lighting, sleep, battery, and updates.

## Wi-Fi and Bluetooth

Toggle them and open their settings. Bluetooth works on supported Kindle, Kobo, and PocketBook devices.

**Where:** Zen Settings > General > Wi-Fi / Bluetooth

On Android, pair remotes, keyboards, and controllers in the system settings, then give their buttons actions under **Zen Settings > General > Map buttons**. Mappings apply to every connected device. Media keys and controller sticks or d-pads that Android reports as axes are not seen by KOReader.

Some remotes, such as scroll rings made for phones, send swipes and taps instead of key presses. Their buttons map as **Swipe up**, **Swipe down**, **Swipe left**, **Swipe right**, and **Tap**, named for the gesture each one sends.

On Kindle, ZenOS pairs remotes, keyboards, and controllers itself on 11th generation and newer models (Paperwhite 5 and later). Older Kindles with Bluetooth (8th to 10th generation) need [Kindle HID Passthrough](https://github.com/zampierilucas/kindle-hid-passthrough) for those.

While Kindle HID Passthrough is installed, on any Kindle, pair your devices and map their buttons in it: button mapping in ZenOS is off, and mappings made earlier in ZenOS do nothing until the passthrough is uninstalled. Where ZenOS cannot pair remotes itself, the Bluetooth switch and page in ZenOS are off as well, since the passthrough holds the radio.

## Schedules

Automate brightness, warmth, and night mode. Brightness and warmth can follow a clock schedule or just switch with light/dark mode. Use whichever you want or none at all.

ZenOS turns off KOReader's Auto warmth plugin while schedules are on so they don't fight.

**Where:** Zen Settings > General > Schedules

## Sleep

Sleep screen, sleep presets, auto dim, and auto suspend.

**Where:** Zen Settings > General > Sleep

## Screen lock PIN

Ask for a PIN before KOReader can be used. Turn on **Screen lock PIN** with the switch on its row and enter a PIN of 4 to 12 digits, tap **Done**, then enter it again to confirm. Under **When to ask**, **Lock on wakeup** and **Lock on boot** choose when it asks. **Lock now** (also **Lock** in KOReader's exit menu, an action, or Ctrl+Alt+L on a keyboard) asks right away. **Restart KOReader (skip lock screen)** in the exit menu restarts without asking.

**PIN on next lock** (under **When to ask**) changes only the next sleep or restart: it asks once while the lock is off, or skips once while it is on. The **PIN lock** and **PIN next lock** buttons in Controls do the same.

Without a touchscreen, move around the keypad with the arrow keys and choose with the center button. Number keys work too.

After 4 wrong PINs the keypad locks for 10 seconds, then 30 seconds, then a minute after every 4 more. The right PIN clears this, and so do 5 quiet minutes. After 8 or more wrong PINs, unlocking tells you how many there were.

The PIN shows over the image KOReader sleeps with, such as the book cover. Turn on **Custom background image** under **Lock screen options** to show a JPG or PNG of your own behind the PIN instead; the sleep screen stays as it is. With a sleep screen that has no image, such as a message, the background is plain. If you also configured a KOReader unlock gesture, use it after entering the PIN.

**When to ask** also has **Skip PIN after a short sleep**: waking from a sleep up to this long does not ask, and changing it asks for the PIN.

**Lock screen options** has:

- **Vertical position**, **Horizontal position** and **Keypad size**, as presets or any percentage.
- **Brightness control** (off by default): tap beside the keypad, in the upper half for brighter and the lower half for dimmer; hold for full or off. **Hold only** steps on holds alone.
- **Allow screenshots** while locked, and **Flash buttons** when tapped.

**Message** shows a message such as how to reach you, below or above the keypad (with a **Short version** if you like) or behind a button in the empty key. Tapping it shows the whole message. Switch it on or off on its row.

The lock screen shows the light level, battery, and time under the keys.

**Require PIN to turn off Lockdown mode** (under **When to ask**) asks for the PIN when you turn off [Lockdown Mode](/zen-os/docs/lockdown-mode) through Controls or an action. Turning the lock off, changing or removing the PIN requires the current one. Removing it turns off both.

Other plugins that work with ScreenLockPin can lock and unlock through ZenOS the same way, unless ScreenLockPin itself is installed.

This is a convenience lock for shared readers. It only covers KOReader: files stay accessible over USB and from the device’s own software. If you forget the PIN, quit KOReader, remove the entire `["pin"]` table from `settings/ZenOS/config.lua`, and restart KOReader. Your other settings and Lockdown mode stay in place.

**Where:** Zen Settings > General > Screen lock PIN

## Battery

A page with your charge level, time remaining, a level curve (1 day, 7 days, 30 days, or since the last charge), and drain per hour awake, asleep, and with Bluetooth or Wi-Fi on. Hold a tile to change what it shows. The ⋮ menu has health, capacity, charging history, and the page options.

ZenOS logs your battery every 30 minutes and on sleep, wake, and charging changes. Time KOReader was closed or charging doesn't count toward drain. Some numbers show `-` until there's about an hour of data. Capacity and health only show if your device reports them.

History is saved to `koreader/settings/ZenOS/battery_history` (one JSON line per window) if you want to dig in. **Reset battery log** starts fresh without losing charging history or health.

**Where:** Zen Settings > General > Battery, the Battery quick settings button, or the "ZenOS: Battery Stats" gesture action

## Advanced and Updates

See [Advanced](/zen-os/docs/advanced) and [Updates](/zen-os/docs/updates).
