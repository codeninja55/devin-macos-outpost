# devin-macos-outpost

A macOS menu bar app that starts a Devin Outpost worker and checks whether its Outpost queue is reachable. **Connected** means the app's worker is running and the authenticated queue returned a successful response.

## Install

Use macOS 13 or later, Apple command-line developer tools with Swift 6, and the [Devin CLI](https://docs.devin.ai/get-started/devin-intro) installed at `~/.local/bin/devin`. The app uses the production Devin API at `api.devin.ai`.

```sh
./install.sh
```

The installer builds and signs the app locally, installs it in `~/Applications`, and installs the launcher in `~/.local/bin`.

## Start the worker

```sh
~/.local/bin/devin-outpost start
```

You can also open **Devin Outpost** from your Applications folder. If `~/.local/bin` is on your shell's `PATH`, run `devin-outpost start` from any directory.

If the menu shows **Outpost setup required**, select **Log In to Devin…**. Follow Devin's prompts in Terminal to sign in and set up the Outpost. The app uses the worker credentials saved by the Devin CLI in your home directory.

Use **Stop Worker…** to stop the worker that the app started. Select **Open at Login** to start the app when you sign in to macOS.

## Session capacity

The app starts the worker with `--concurrency 8`. The menu bar shows how many of this Mac's eight slots have claimed sessions. The count refreshes every 10 seconds. A question mark means the app could not verify the count.
