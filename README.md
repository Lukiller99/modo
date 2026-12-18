# Modo

**English** · [Español](README.es.md)

Switch your Mac between **modes** (work, games, study…): close what you don't need, open what you do, and free up memory. It lives in the menu bar, with a system monitor, temperatures, fan control, disk cleaning and an optional AI assistant that helps you create modes.

Free and open source. If it's useful and you'd like to buy me a coffee, the link is at the bottom ☕

![Dashboard](docs/screenshots/en/dashboard.png)

> **Language:** the app shows itself in English or Spanish automatically, following your Mac's language (any language other than Spanish gets English). Pull requests for more translations are welcome.

## What it does

- **Modes:** a mode is a list of apps to keep, apps and web pages to open, optional commands to run when you enter or leave, and whether the Mac stays awake or mutes its sound. Before applying one, Modo shows what it is about to close and only acts if you confirm.
- **Stop and reopen:** one button puts the Mac back the way it was and reopens the apps that were closed.
- **Menu bar widgets:** CPU, RAM, GPU, disk, network speed, temperatures and power draw, each with its own panel. Turn them on, reorder them or remove them. You can change the layout, spacing, numbers' color (one for all, or one per widget), font and size.
- **Fan:** *Automatic*, or your own *Curve*: drag five points on a graph to choose how fast the fan spins at each temperature (with quick presets; for safety, the fan goes to maximum if the hottest point of the chip reaches 100°).
- **Disk cleaning:** caches, Trash and leftovers of deleted apps; anything that isn't a cache is only reported. The Disk panel shows where the space goes, using the same categories as Settings → Storage (approximate: macOS uses its own index and Modo adds up folders).
- **Quit heavy processes:** in the RAM panel, tap a process to get **Quit** and **Force**. It closes the app that owns the process, not a fragment; it won't let you close macOS processes, other users' processes, Finder, Modo or Claude. The CPU list is read-only.
- **AI assistant (optional):** describe a mode and it prepares a draft, or edit and get suggestions for one you already have. See below.
- **Control panel:** dashboard with live cards and the details of your Mac, modes, appearance and permissions. ⌘1…⌘7 switch sections and ⌘N creates a mode.

| | |
|---|---|
| ![Widgets](docs/screenshots/en/widgets.png) | ![Appearance](docs/screenshots/en/appearance.png) |

The menu bar with different styles (color, font and size):

![Menu bar styles](docs/screenshots/en/menubar-styles.png)

## Modes: what are they for?

Your Mac needs different things at different times: for video calls you want almost everything closed, to code you want your editor and Docker, to play you want all the memory free. A **mode** is that setup saved with a name. Switch from the menu bar and Modo closes what you don't need, opens what you do and, when you're done, **Stop and reopen** puts everything back.

In the editor you choose what **stays open** (everything else is closed), what **gets opened**, web pages to open, and options such as keeping the Mac awake or muting the sound:

![Mode editor](docs/screenshots/en/mode-editor.png)

Before applying a mode, Modo shows what it is about to close and only acts if you confirm.

## Install

1. Download `Modo-x.y.dmg` from [Releases](../../releases).
2. Open the `.dmg` and drag **Modo** to **Applications**.
3. Open it: a bolt appears in the menu bar. The first time, it walks you through the permissions.

Requires **macOS 15 or later** and an **Apple Silicon** Mac.

> **Status:** made and tested by one person, on an M-series Mac mini. Temperatures and the fan use internal macOS interfaces that Apple doesn't document: on other machines, or after a macOS update, some readings may not show up or stop working. Use it with that in mind, and open an *issue* if something fails.

## Permissions (all optional, depending on what you use)

| Permission | What for |
|---|---|
| Automation | Closing and opening apps when you switch modes |
| Full Disk Access | Emptying the Trash and cleaning leftovers of deleted apps |
| Fan control | Changing the fan speed (asks for your password **once**) |

### What fan control installs (and how to remove it)

Changing the fan speed requires administrator rights. If you press **Activate** in Permissions (it asks for your password **once**), Modo installs:

- `/usr/local/libexec/modo-fan`: a copy of its own program, owned by root, so nobody without permission can change what runs as administrator.
- `/etc/sudoers.d/modo-fan`: a rule that lets **your user** run **only that command** without a password. The file is validated with `visudo` before it is installed.

That command can only do two things: go back to *Automatic*, or set a speed **within the range the fan itself reports** (if you ask for another, it refuses). If you don't activate it, Modo asks for your password every time you change the speed. It is removed with the **Deactivate** button in the Permissions panel, which deletes both files. You can read the code in `Sources/Modo/Fans.swift`.

Reading CPU, RAM, GPU, disk, network and temperatures needs no permission.

## AI assistant (optional)

In the control panel → **Assistant** you describe what you want («a mode to record video») and Modo prepares a **draft** that you review in the editor. You can also pick an existing mode and ask for a change or **Suggest improvements**, or press **Ideas** to have it propose new modes based on your installed apps. **Nothing is saved or applied until you press Save.**

**1. Describe it** in your own words, or press **Ideas** to get suggestions based on the apps you have:

![Assistant: request and ideas](docs/screenshots/en/assistant-ideas.png)

**2. Review the draft.** The assistant fills in the editor and tells you what it decided. Change whatever you like; nothing is saved until you press **Save**:

![Draft prepared by the assistant](docs/screenshots/en/assistant-draft.png)

Choose what it thinks with:

| Option | How it connects |
|---|---|
| Claude (subscription) | Uses the `claude` command from Claude Code, which already has your session. It is called **without tools**: it only returns text. |
| ChatGPT (subscription) | Uses the `codex` command (Codex CLI) in read-only mode. |
| Claude (API) / GPT (API) | With your API key, stored in the **macOS Keychain** (never in a file). Pay per use. |
| Local model | Uses your Ollama at `127.0.0.1`. Nothing leaves your Mac. |

**What is sent:** your request, the names of installed apps, the names of the launchd services Modo can see (so it can write `launchctl start …` correctly) and the names of your modes. Nothing else: no files, no content of your apps, no username. With the local option nothing leaves the Mac.

**What it can and can't do:** the assistant only proposes. Apps that don't exist are discarded. It can fill in the optional Terminal commands of «On enter / On leave» (for example `launchctl start …` to bring a service up), but **they only run if you press Save**, and they appear in the editor for you to read. As a basic safety net, Modo discards commands that use `sudo`, `rm -r`/`-f`, download from the internet, touch disks, shut down or restart the Mac, or start a service that doesn't exist. That filter is not a guarantee: it is a language model and can be wrong or too bold, so always read the draft (and its note) before saving.

> Tested with Claude via subscription. Codex, the Claude and OpenAI APIs and Ollama are implemented but barely used in practice; if one fails, the error is shown on screen and you can open an *issue*.

## Privacy

- **No telemetry, no accounts, no automatic updates.** The only thing Modo sends to the internet is what the assistant uses, if you turn it on (above), and only when you press its buttons.
- Everything else (monitor, modes, cleaning, disk) happens on your Mac.
- Its data lives in `~/Library/Application Support/Modo`.

## Your modes

Create and edit modes from the app (control panel → Modes). They are saved in:

```
~/Library/Application Support/Modo/profiles/custom/
```

Apps that are **never** closed (besides Finder and Modo, which always stay) go in `~/Library/Application Support/Modo/keep.txt`, one per line.

The editor has an **Advanced** section with two fields, *On enter* and *On leave*, to run your own Terminal commands. Each command goes on its own row: add one with **Add command** and remove it with the **x** (for example `xcrun simctl shutdown all`, then `ollama stop llama3.2` on the next row).

A mode can also be written by hand:

```zsh
DESC="Study: only what's needed"
OPEN=("Notes" "Safari")
KEEP=("Spotify")          # apps this mode doesn't close
SERVICES_OFF=()           # launchd services to switch off
KEEP_AWAKE=1
```

From the terminal: `Modo.app/Contents/Resources/engine/modo list`, `modo <mode> --dry-run`, `modo stop`.

> ⚠️ Closing apps can lose unsaved work. Modo asks apps to quit normally and only forces them if you ask (`--hard`). Always check the list it shows before confirming.

## Uninstall

1. In Modo: Permissions → **Deactivate** (removes the fan helper) and General → turn off start at login.
2. Drag `Modo.app` to the Trash.
3. Optional: delete `~/Library/Application Support/Modo`.

## Build from source

```bash
./build-app.sh     # Modo.app
./make-dmg.sh      # Modo-x.y.dmg
```

You need Xcode (or the Command Line Tools) with Swift 6. To publish a `.dmg` that anyone can open without warnings you need a *Developer ID Application* certificate and notarization; the steps are at the top of `make-dmg.sh`.

## Disclaimers

- Modo is **not affiliated** with Apple, Anthropic or OpenAI. The names are used only to describe what it can connect to.
- The software is provided **as is**, without warranty (see [LICENSE](LICENSE)). Closing apps, forcing processes and moving the fan are real actions on your Mac.

## Support the project

Modo is free. If it saves you time and you'd like to buy me a coffee: **[ko-fi.com/andersonlucero](https://ko-fi.com/andersonlucero)**

## License

[MIT](LICENSE)
