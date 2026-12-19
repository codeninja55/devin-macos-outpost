# Working on devin-macos-outpost

This repository builds **Devin Outpost**, a macOS menu bar app that starts and monitors a Devin worker. The Terminal launcher is `devin-outpost`.

## Project layout

- [DevinOutpost.swift](DevinOutpost.swift) contains the AppKit menu, worker lifecycle, and queue check.
- [Devin Login.command](Devin%20Login.command) hands off sign-in and first-time setup to the Devin CLI in Terminal.
- [devin-outpost](devin-outpost) opens the installed app through macOS Launch Services.
- [install.sh](install.sh) builds, signs, and installs the app. [Info.plist](Info.plist) defines its bundle metadata.

## Worker behavior

- Check for an existing worker before launching a worker. Leave workers started by other processes under their original owner's control.
- Show **Connected** when the app's worker is running and the authenticated queue returns HTTP 200 with JSON. Treat session execution as a separate check.
- Keep Devin credentials out of the repository, command output, logs, and test fixtures. Use test doubles for sign-in tests.
- Keep worker arguments explicit and pass them through Foundation's `Process` API.

## Verification

Build on macOS with the Apple command-line developer tools and Swift 6. Keep the deployment target in `install.sh` aligned with `LSMinimumSystemVersion` in `Info.plist`.

Run these checks from the repository root.

```sh
bash -n install.sh
bash -n 'Devin Login.command'
sh -n devin-outpost
plutil -lint Info.plist
git diff --check
git diff --cached --check
```

For app changes, run `./install.sh`. It updates the bundle in `~/Applications` and the launcher in `~/.local/bin`. With a configured Outpost, run `~/.local/bin/devin-outpost start` and verify that the menu reports **Connected**. Repeat the command and confirm that the app keeps one worker. Check for active sessions before stopping or restarting a worker.
