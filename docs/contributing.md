---
title: Contributing
category: Contributing
summary: Report bugs, request features, or open a pull request against the dev branch.
settingsPath: ''
order: 90
---

<!-- Documentation current through ZenOS v5.0.0. -->

Contributions that keep ZenOS clean, minimal, and fast are always welcome. The full guide, with setup, tests, lint rules and code style, is [CONTRIBUTING.md](https://github.com/xZenLabs/zen-os/blob/dev/CONTRIBUTING.md).

> **Open all [pull requests](https://github.com/xZenLabs/zen-os/pulls) against `dev`.** PRs to `main` will get asked to retarget.

## Bugs and ideas

Open an [issue](https://github.com/xZenLabs/zen-os/issues). For bugs, include:

- What happened and what you expected.
- KOReader version and device (**Zen Settings > About**).
- Steps to reproduce.
- `crash.log` from the KOReader folder if it crashed.

For features, tell me what and why. Keep the philosophy in mind: less clutter or real value. Mockups help.

For translations, see [Translations](/zen-os/docs/translations).

## Code

ZenOS is a plain Lua KOReader plugin. No build step to run it.

1. [Fork](https://github.com/xZenLabs/zen-os/fork) and branch: `git checkout -b fix/my-bug`.
2. Copy `zenos.koplugin` into `plugins/` on your device or the [KOReader emulator](https://github.com/koreader/koreader/blob/master/doc/Building.md), and restart.
3. Run `./luacheck.sh`, `./spec/run types` and `./spec/run smoke`, then open the pull request and work through the checklist in its [template](https://github.com/xZenLabs/zen-os/blob/dev/.github/pull_request_template.md).

Shared code in `common/` and `config/` carries LuaLS type annotations, which `./spec/run types` checks.
The rules, with an example, are in [CONTRIBUTING.md > Type annotations](https://github.com/xZenLabs/zen-os/blob/dev/CONTRIBUTING.md#type-annotations).
