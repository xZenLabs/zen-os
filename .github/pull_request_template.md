<!-- Branch from `dev` and open the pull request against `dev`. PRs to `main` will be asked to retarget. -->

## What and why

<!-- One feature or fix per PR. Link the issue if there is one (#123). -->

## Testing

<!-- Device model and KOReader version, or the KOReader emulator. -->

## Checklist

- [ ] Based on `dev` and targeting `dev`
- [ ] One feature or fix
- [ ] Tested on a device or the emulator
- [ ] New strings wrapped in `_()` and added to `locales/en.po`
- [ ] Lint passes: `./luacheck.sh`
- [ ] Tests pass: `./spec/run smoke`
- [ ] Type check passes: `./spec/run types`, with new exported functions annotated ([rules](https://github.com/xZenLabs/zen-os/blob/dev/CONTRIBUTING.md#type-annotations))
- [ ] `./build.sh` works
- [ ] Commit messages say what changed and why
- [ ] No leftover debug logs or commented-out code
- [ ] If you used AI, you reviewed and tested everything
