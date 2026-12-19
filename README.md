# Modo

### Your Mac, ready for whatever comes next. In one click.

Working, gaming, studying, on a video call? **Modo** lives in your menu bar and sets your Mac up for it: it closes what you don't need, opens what you do and frees up memory. Then it watches your Mac's health in real time, and lets you **draw your own fan curve** so it's as quiet or as cool as you want.

**[⬇️ Download Modo](../../releases/latest)** · Free · Open source · No accounts, no tracking

![Dashboard](docs/screenshots/en/dashboard.png)

---

## ⚡ One click, one Mac set up for the moment

Your Mac needs different things at different times. For calls you want almost everything closed. To code, your editor and Docker. To play, all the memory free. A **mode** is that setup, saved with a name.

- **Switch from the menu bar** and Modo closes the apps you don't need and opens the ones you do, plus the web pages you want.
- **Nothing happens by surprise:** before applying a mode, Modo shows you what it is about to close and waits for your OK.
- **Back to normal in one tap:** *Stop and reopen* puts your Mac the way it was and reopens what was closed.
- **Keep it awake, mute it, run your own commands** when you enter or leave a mode.

![Mode editor](docs/screenshots/en/mode-editor.png)

## 🌀 Draw your own fan curve

Quiet while you work, cool while you play. Instead of a "cooler, louder" switch, **you decide how fast the fan spins at each temperature**:

- **Drag five points** on a graph and you're done. A marker shows where your Mac is right now.
- **One-tap presets:** *Quiet*, *Balanced* and *Cool*.
- **Automatic when it's cool:** below the first point, your Mac runs the fan by itself. The curve only steps in when things heat up.
- **Safety built in:** if the hottest point of the chip gets too hot, the fan goes to full speed no matter what the curve says.

<p align="center"><img src="docs/screenshots/en/fan-curve.png" alt="Fan curve" width="380"></p>

## 📊 Your Mac's pulse, always in the menu bar

CPU, memory, graphics, disk, network speed, temperature and power draw, each one a tiny widget with its own panel when you click it. There is one for **your Claude limits** too: how much of your 5-hour session and your week you have used, right in the menu bar as `5h 38%` / `7d 17%`. Its panel tells you if you are going fast ("limit in 1 h 17 min") or at a normal pace, marks on each bar how much of the period has already passed, draws how the session has climbed, and can notify you at 80% and 95%. You sign in to Claude in a window of Modo (you type the password, Modo never sees it), or you let it copy the numbers Claude Code already has. Turn on only what you want, put them in any order and **make them yours**: colors, fonts, sizes and spacing, one style for all or one per widget.

<p align="center"><img src="docs/screenshots/en/claude-widget.png" alt="The Claude limits panel" width="340"></p>

![Menu bar styles](docs/screenshots/en/menubar-styles.png)

| | |
|---|---|
| ![Widgets](docs/screenshots/en/widgets.png) | ![Appearance](docs/screenshots/en/appearance.png) |

The **dashboard** brings it all together: live cards, details about your Mac and your modes in one place. ⌘1…⌘7 jump between sections and ⌘N creates a mode.

## 🤖 An assistant that builds your modes (optional)

Don't feel like setting everything up by hand? Tell Modo what you need, *"a mode to record video"*, and it prepares a draft for you. Or press **Ideas** and let it suggest modes based on the apps you already have.

| 1. Describe it, or ask for ideas | 2. Review the draft |
|---|---|
| ![Assistant: request and ideas](docs/screenshots/en/assistant-ideas.png) | ![Draft prepared by the assistant](docs/screenshots/en/assistant-draft.png) |

The assistant only **proposes**: nothing is saved or applied until you press **Save**. It works with your **Claude** or **ChatGPT** subscription (you can sign in or out of them from Modo's settings), with your own API key, or with a **local model** where nothing leaves your Mac.

## 🧹 And a few more things you'll like

- **Free up disk space:** clean caches, the Trash and leftovers of deleted apps. Anything that isn't a cache is only reported, never touched. The Disk panel shows where your space goes.
- **Quit heavy apps in a tap:** open the RAM panel, tap what's eating your memory and choose **Quit** or **Force**.
- **In your language:** English or Spanish, automatically, following your Mac.

## Made to stay out of your way

- **Free and open source** (MIT).
- **Private:** no accounts, no telemetry, no automatic updates. Everything happens on your Mac. The only thing that goes online is what the assistant needs, if you turn it on, and only when you press its buttons.
- **Light:** a small menu bar app that waits quietly until you need it.

---

## Install

1. Download the latest `Modo-x.y.dmg` from [Releases](../../releases/latest).
2. Open it and drag **Modo** to **Applications**.
3. Open it: a bolt appears in the menu bar. The first time, it walks you through the permissions.

Requires **macOS 15 or later** and an **Apple Silicon** Mac.

## Permissions (all optional, depending on what you use)

| Permission | What for |
|---|---|
| Automation | Closing and opening apps when you switch modes |
| Full Disk Access | Emptying the Trash and cleaning leftovers of deleted apps |
| Fan control | Using the fan curve (asks for your password **once**) |

Fan control installs a tiny helper that can only do two things: hand the fan back to your Mac, or set a speed within the range the fan itself reports. You can remove it any time from the Permissions panel. Reading CPU, memory, graphics, disk, network and temperatures needs no permission.

## Good to know

- **Made by one person** and tested on an M-series Mac mini. Temperatures and the fan rely on parts of macOS that Apple doesn't document, so on other Macs, or after a macOS update, some readings may not show up. If something fails, open an *issue*.
- **Closing apps can lose unsaved work.** Modo asks apps to quit normally and only forces them if you ask. Always check the list it shows before confirming.
- **The assistant is an AI and can be wrong.** It sends only your request and the names of your apps, services and modes, never files or content. It filters risky commands (like `sudo` or deleting files) and nothing runs until you press Save, but read the draft before saving.
- Tested with Claude via subscription; the other options are implemented but barely used in practice.

## Uninstall

1. In Modo: Permissions → **Deactivate** (removes the fan helper) and General → turn off start at login.
2. Drag `Modo.app` to the Trash.
3. Optional: delete `~/Library/Application Support/Modo` (your modes and settings).

## For developers

```bash
./build-app.sh     # Modo.app
./make-dmg.sh      # Modo-x.y.dmg
```

You need Xcode (or the Command Line Tools) with Swift 6. The steps to sign and notarize a `.dmg` are at the top of `make-dmg.sh`. Pull requests are welcome, including translations. To report a security problem, see [SECURITY.md](SECURITY.md).

## Disclaimers

- Modo is **not affiliated** with Apple, Anthropic or OpenAI. The names are used only to describe what it can connect to.
- The software is provided **as is**, without warranty (see [LICENSE](LICENSE)). Closing apps, forcing processes and moving the fan are real actions on your Mac.

## Support the project ☕

Modo is free. If it saves you time and you'd like to buy me a coffee: **[ko-fi.com/andersonlucero](https://ko-fi.com/andersonlucero)**

## License

[MIT](LICENSE)
