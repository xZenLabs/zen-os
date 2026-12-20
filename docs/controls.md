---
title: Controls
category: Interface
summary: All your controls in one place
settingsPath: Zen Settings > Interface > Controls
order: 46
---

<!-- Documentation current through ZenOS v5.0.0. -->

![Controls panel](/images/zen_os/quicksettings.webp)

Swipe down from anywhere to open Controls. Up to nine buttons plus brightness and warmth sliders.

## Buttons

Pick and arrange up to nine. Built-ins cover Wi-Fi, Bluetooth, night mode, frontlight, rotation, Zen Mode, Lockdown, Incognito, USB, search, sleep, restart, screenshot, sync, and more. Plugin buttons (OPDS, Calibre, Tailscale, ZenFM, LocalSend, etc.) show up when installed.

Use **Add** to make your own:

- **Action**: runs any dispatcher action.
- **Plugin Menu**: opens a menu from an installed plugin.
- **KOReader menu**: opens a native menu like Network or Style tweaks.
- **Folder** / **Specific tag**: jumps to a folder or tag.

Each custom button gets a suggested icon, and you can change its icon and label.

**Home**, **Launcher**, and **Zen Settings** stand in for their top menu tabs. Add them with **Add > Control**, then turn each on or off with the **Show … in Controls** switch in its entry. Turning one on removes its tab from the top menu.

**Where:** Zen Settings > Interface > Controls > Buttons

## Button tricks

- **Bluetooth**: tap to toggle, hold to manage connections (Kindle, Kobo, PocketBook).
- **Screenshot**: hold to set a countdown timer (0–10s).
- **Incognito**: set a timeout so it turns itself off.
- **PIN lock**: turns the [screen lock PIN](/zen-os/docs/general) on or off. **PIN next lock** changes only the next sleep or restart: lit means it will ask.
- **Rotate**: cycle or jump to a fixed rotation.
- **Tailscale**: works with [koreader-tailscale](https://github.com/victoria-riley-barnett/koreader-tailscale). Lights up only while you're connected, and can toggle Wi-Fi along with it.
- **Sliders**: hold the minus button to jump to zero.

## Reader actions

Mark a button as a **Reader action** to show it only in the reader. The library always hides reader actions.

## Other settings

- **Show labels** under buttons.
- **Sliders**: show **Off**, **Brightness**, **Warmth**, **Both**, or one **Unified** slider for both. Warmth choices show only on devices with warmth.
- **Flip LH/RH icon** mirrors the Controls and Library/Home icons.
- **Reset to defaults** restores built-ins. Your custom buttons are kept, just turned off.
