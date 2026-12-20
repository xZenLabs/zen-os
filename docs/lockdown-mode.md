---
title: Lockdown Mode
category: Extras
summary: Restrict library, Controls, and reader interactions for a controlled reading setup.
settingsPath: Zen Settings > Extras > Lockdown mode
order: 65
---

<!-- Documentation current through ZenOS v5.0.0. -->

![Lockdown Mode](/images/zen_os/lockdown_mode.webp)

Lockdown Mode locks things down so you (or a kid, or a guest) can just read. It turns on Zen Mode and keeps it on until Lockdown is off. KOReader asks to restart when you toggle it.

Toggle it with the **Lockdown** button in Controls or the `ZenOS: Toggle Lockdown Mode` action.

## Screen lock PIN

Open **Zen Settings > Extras > Screen lock PIN**. Turn on the startup and sleep option, the Lockdown option, or both. Choose **4 digits** or **6 digits** and enter the shared PIN twice. To switch lengths later, use **Change PIN**. You can position the keypad in the center, along an edge, or in a corner and scale it from 50% to 150%.

Without a touchscreen, move around the keypad with the arrow keys and choose with the center button. Number keys work too.

KOReader asks for the PIN when it starts and when the device wakes. Under **Background image**, choose what shows behind the keypad: **Sleep screen image** is the book cover or picture KOReader sleeps with, and **Custom image** is a JPG or PNG of your own. With a sleep screen that has no image, such as a message, the background is plain. If you also configured a KOReader unlock gesture, use it after entering the PIN.

The Lockdown option asks for the PIN when you turn off Lockdown through Controls or an action. Changing or removing a PIN requires the current one. Removing it turns off both prompts.

This is a convenience lock for shared readers. It only covers KOReader: files stay accessible over USB and from the device’s own software. If you forget the PIN, quit KOReader, remove the entire `["pin"]` table from `settings/ZenOS/config.lua`, and restart KOReader. Your other settings and Lockdown mode stay in place.

## What you can lock

- **Magnify UI**: switches the Library to a 2×2 grid and 3-item list for bigger targets, then puts your old layout back when Lockdown turns off.
- **Disable library context menu**: no holding books to edit, delete, or move.
- **Require hold to toggle Controls buttons**: stops accidental taps.
- **Disable Zen Settings**: hides the Zen Settings tab and disables its Controls button. While Controls is off, the tab stays as the way back.
- **Disable bottom menu swipe**: no page browser or reader menu.
- **Disable multi-word selection**
- **Disable word search on hold**

**Where:** Zen Settings > Extras > Lockdown mode
