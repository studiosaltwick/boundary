<p align="center"><img src="support/AppIcon-1024.png" width="128" alt="Boundary icon"></p>

# Boundary

**Website:** [boundary.studiosaltwick.com](https://boundary.studiosaltwick.com/)

A small macOS app that keeps work out of your time off. Outside your working hours it quits work apps, locks work folders and blocks work websites, and getting round it takes a deliberate, slightly annoying effort. Everything runs offline on your Mac.

I made it to help me keep work out of my time off while I build [Saltwick](https://github.com/studiosaltwick), a combat optional game. Some background on me is at [jamesdodd.com/about](https://jamesdodd.com/about/).

## What it does

Outside your working hours it quits work apps as soon as they open, locks work folders and blocks work websites in every browser.

- **Warns you** 10 minutes before blocking starts, so you can save your work. If you need longer, type the phrase and add 15, 30 or 60 minutes.
- **Shows what you tried.** Open something blocked and you get an alert, with a reminder of what you'd rather be doing. Insights notes which app tried a blocked site, and an open tab refreshing itself doesn't count as a slip.
- **Focus on demand.** Block your distractions (YouTube, Reddit and so on) for 25 minutes, 1 hour or 2 hours at any time of day. Ending early needs its own phrase and a countdown.
- **Tracks your progress** with streaks, slips and wins on the Insights page.
- **Swaps your Dock.** Give a boundary its own Dock and, during its hours, the Dock shows just those apps. Your own Dock comes back afterwards.
- **Has an MCP server** so other tools can change what's blocked or start a Focus session. It has no unlock tool.

Getting round it is deliberately a bit annoying. Unlocking means typing a phrase, then sitting through a 10-second "Are you sure?" countdown. Changes that loosen things, made outside working hours, wait until you unlock or your next work period starts.

## Screenshots

These use demo data.

<p align="center">
  <img src="docs/screenshots/menu.png" width="290" alt="Menu bar">
  <img src="docs/screenshots/blocked-alert.png" width="420" alt="Blocked app alert">
</p>

<p align="center">
  <img src="docs/screenshots/focus-alert.png" width="420" alt="Focus alert">
  <img src="docs/screenshots/end-of-day.png" width="420" alt="End-of-day warning">
</p>

| Insights | You |
|---|---|
| ![Insights](docs/screenshots/insights.png) | ![Profile](docs/screenshots/profile.png) |
| **A boundary's hours** | **A boundary's Dock** |
| ![A boundary's hours](docs/screenshots/working-hours.png) | ![A boundary's Dock](docs/screenshots/dock.png) |
| **Distracting sites** | |
| ![Distracting sites](docs/screenshots/distracting-sites.png) | |

## What you can change

- **Boundaries.** Work comes built in, and you can add more (Home, say), each with its own hours, blocklist and on/off switch.
- **Working hours** for each day of the week, plus time off and one-off work days.
- **A Dock for each boundary**, if you want one. Pick its apps, or copy your current Dock.
- **Apps, folders and websites** to block. Folders can be patterns, like `~/Projects/client-*`. It starts off with Teams and Outlook, so remove whatever you don't want.
- **Distracting apps and sites** for Focus sessions, and which of them a session blocks.
- **The unlock phrase** and how long an unlock lasts (60 minutes to begin with).
- **Forgive one accident a day**, so a single slip doesn't break your streak.
- **The You page:** why this matters to you, and things you'd rather be doing.

> **Work in progress.** I'm building this for my own game and sharing it as I go, so things may change or break between versions. It's supplied as-is with no support promised, though I'll look at issues when I can.

## Requirements

- macOS 14 or later
- Apple's command-line tools
- An admin account, for the install

## Install

Boundary isn't signed or notarised. Both routes build it on your Mac, so there's no downloaded binary to trust.

With [Homebrew](https://brew.sh):

```sh
brew install studiosaltwick/tap/boundary
sudo boundary install
```

Or from source:

```sh
git clone https://github.com/studiosaltwick/boundary.git
cd boundary
scripts/install.sh         # or --app-only to set up your hours before anything is blocked
```

## Step by step, from nothing

1. Open **Terminal** (it's in Applications → Utilities).
2. Run `xcode-select --install` and click through the installer. If it says the tools are already installed, carry on.
3. Install Homebrew using the command on [brew.sh](https://brew.sh), including any "next steps" it prints at the end.
4. Run `brew install studiosaltwick/tap/boundary`.
5. Run `sudo boundary install` and type your Mac password. Nothing shows while you type, that's normal. macOS then asks you to approve Boundary's local certificate, which lets it show a blocked page over https.
6. Click the shield in the menu bar and open **Settings…**.
7. Set your working hours.
8. Add the apps, folders and websites you want kept out of your time off.
9. Fill in the You page if you like.
10. Run `boundary status` to check it's running.

## Notes

- **Updating:** `brew upgrade boundary && sudo boundary install`, or from source `git pull && scripts/install.sh`.
- **Removing:** `sudo boundary uninstall` (or `scripts/uninstall.sh`) unlocks every folder and website and removes the app and background service. Your settings stay in `/Users/Shared/Boundary` until you delete that folder.
- **It isn't tamper proof.** Anyone with `sudo` can uninstall it or stop the service.
- **Blocked websites** are done through `/etc/hosts`. You'll see a "blocked" page over http, and over https too once you've approved the local certificate. It's trusted for this Mac only, its key stays root-only, and uninstalling removes it. Without it, https pages just fail to load and every connection to a blocked site counts as a visit.
- **Log:** `/Library/Logs/Boundary.log`
- **Parts:** `Boundary.app` is the menu bar app. `boundaryd` runs as root, checks every 2 seconds and keeps its settings in `/Library/Application Support/Boundary`. `boundary-mcp` is bundled inside the app.
- **Developing:** `BOUNDARY_ROOT` moves all paths into a sandbox folder.

```sh
swift build
swift test
BOUNDARY_ROOT=/tmp/sb .build/debug/boundaryd --user "$USER" --once --dry-run
```

## License

The code is CC0 (public domain), so use it however you like, commercial use included, with no credit needed. See [LICENSE](LICENSE). Please don't repackage and sell it on its own. If it's missing something you need, open an issue or a feature request instead and I'll happily take a look.

The app icon is the exception. The glyph is "boundary" by **M. Oki Orlando** from [Noun Project](https://thenounproject.com/icon/boundary-4605265/), [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), recoloured and put on a tile by me. Keep that credit if you reuse it.
