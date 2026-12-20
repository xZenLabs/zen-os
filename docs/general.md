---
title: General
category: General
summary: Manage connectivity, power, language, time, maintenance, and updates.
settingsPath: Zen Settings > General
order: 70
---

<!-- Documentation current through ZenOS v5.0.0. -->

Device and system stuff: wireless, lighting, sleep, battery, language, and updates.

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

Ask for a PIN before KOReader can be used. Turn on the startup and sleep option, the Lockdown option, or both. Enter a shared PIN of 4 to 6 digits, tap **Done** if it has fewer than 6, then enter it again to confirm. You can position the keypad in the center, along an edge, or in a corner and scale it from 50% to 150%.

Without a touchscreen, move around the keypad with the arrow keys and choose with the center button. Number keys work too.

After 4 wrong PINs the keypad locks for 10 seconds, then 30 seconds, then a minute after every 4 more. The right PIN clears this, and so do 5 quiet minutes.

KOReader asks for the PIN when it starts and when the device wakes. Under **Background image**, choose what shows behind the keypad: **Sleep screen image** is the book cover or picture KOReader sleeps with, and **Custom image** is a JPG or PNG of your own. With a sleep screen that has no image, such as a message, the background is plain. If you also configured a KOReader unlock gesture, use it after entering the PIN.

The Lockdown option asks for the PIN when you turn off [Lockdown Mode](/zen-os/docs/lockdown-mode) through Controls or an action. Changing or removing a PIN requires the current one. Removing it turns off both prompts.

This is a convenience lock for shared readers. It only covers KOReader: files stay accessible over USB and from the device’s own software. If you forget the PIN, quit KOReader, remove the entire `["pin"]` table from `settings/ZenOS/config.lua`, and restart KOReader. Your other settings and Lockdown mode stay in place.

**Where:** Zen Settings > General > Screen lock PIN

## Battery

A page with your charge level, time remaining, a level curve (1 day, 7 days, 30 days, or since the last charge), and drain per hour awake, asleep, and with Bluetooth or Wi-Fi on. Hold a tile to change what it shows. The ⋮ menu has health, capacity, charging history, and the page options.

ZenOS logs your battery every 30 minutes and on sleep, wake, and charging changes. Time KOReader was closed or charging doesn't count toward drain. Some numbers show `-` until there's about an hour of data. Capacity and health only show if your device reports them.

History is saved to `koreader/settings/ZenOS/battery_history` (one JSON line per window) if you want to dig in. **Reset battery log** starts fresh without losing charging history or health.

**Where:** Zen Settings > General > Battery, the Battery quick settings button, or the "ZenOS: Battery Stats" gesture action

## Language and time

Change the KOReader and ZenOS language, and open KOReader's date and time settings.

**Where:** Zen Settings > General > Language / Time and date

## Advanced and Updates

See [Advanced](/zen-os/docs/advanced) and [Updates](/zen-os/docs/updates).
