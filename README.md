# Progress

> [!IMPORTANT]
> **Progress needs macOS 13 or later.**

## What is this app?

A small Mac menu bar app that shows what your builds, tests and Claude Code sessions are doing.

<img src="docs/popup.png" alt="The Progress pop-up" width="388">

## How do I download it?

Open Terminal, paste this line and press Return:

```sh
git clone https://github.com/dannydubinko/claude-progress.git && cd claude-progress && ./install.sh
```

Your Mac builds the app itself, so there is nothing to approve in System Settings. You need Apple's free developer tools: if they are missing, run `xcode-select --install` first.

Then click the icon in the menu bar and choose **Connect Claude Code**. It tells you what it will change and asks first.

## What it shows

- **Claude Code sessions**: Needs you, Working and Done. A blue dot marks a finished one you have not opened. Click a session to open it. (Dot and click: Claude desktop app only.)
- **Builds and tests**: any running `xcodebuild`, `swift build` or `swift test`, found by itself. It cannot show a percent or pass/fail for these.
- **Simulators** that are switched on.
- **Anything else** you report with the `progress` command (release, deploy, lint and more).

Pick from 12 menu bar styles and 8 colour themes in Settings.

## Start at login and update

To have it start by itself, turn on **Open Progress when I log in** under Settings, General.

To update, run this in the `claude-progress` folder:

```sh
git pull && ./install.sh
```

## What it reads and changes

Everything stays on your Mac. Progress sends nothing anywhere.

It **reads**:
- the list of running programs, to find builds, tests and Claude sessions
- Claude Code's session files in `~/.claude/projects`, only for the session's name
- the Claude desktop app's session files, to know when you last opened a session and to open it when you click
- the list of switched-on simulators

It **changes**:
- `~/.progress`, its own folder
- `~/.claude/settings.json`, only when you press Connect or Disconnect. It adds or removes its own five hooks and saves a copy of the old file first.

The session names, the blue dot and click-to-open rely on things Claude keeps for itself, so an update to Claude can break them.

## Report your own jobs

The command is at `~/.progress/bin/progress` once Claude Code is connected.

```sh
progress run --kind deploy --title "Deploy site" -- ./deploy.sh
```

## Remove it

1. Settings, General: press **Disconnect**, and turn off **Open Progress when I log in**.
2. Quit Progress and drag it from Applications to the Trash.
3. Delete the `~/.progress` folder if you do not want its history.

## Licence

MIT. See [LICENSE](LICENSE). Progress is not made or endorsed by Anthropic.
