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

To require a PIN to turn Lockdown off, set one under **Zen Settings > General > Screen lock PIN**. [General](/zen-os/docs/general) explains the PIN and what to do if you forget it.

## What you can lock

- **Magnify UI**: switches the Library to a 2×2 grid and 3-item list for bigger targets, then puts your old layout back when Lockdown turns off.
- **Disable library context menu**: no holding books to edit, delete, or move.
- **Require hold to toggle Controls buttons**: stops accidental taps.
- **Disable Zen Settings**: hides the Zen Settings tab and disables its Controls button. While Controls is off, the tab stays as the way back.
- **Disable bottom menu swipe**: no page browser or reader menu.
- **Disable multi-word selection**
- **Disable word search on hold**

**Where:** Zen Settings > Extras > Lockdown mode
