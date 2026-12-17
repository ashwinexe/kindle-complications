<div align="center">

# Complications for Kindle

**Your Kindle, at a glance.**

A home screen for [KOReader](https://github.com/koreader/koreader). Pick up your last book, check the weather or see which coding session needs you. Long-press a tile to change it.

[Use this template](https://github.com/ashwinexe/kindle-complications/generate) · [Install](#install) · [Set up with an agent](#set-up-with-an-agent) · [Build a tile](docs/development.md)

<img src="docs/images/modular-demo.jpg" alt="A Kindle on a wooden stand displaying the Modular face with the forecast, reading stack and developer tiles" width="48%"> &nbsp; <img src="docs/images/date-demo.jpg" alt="The same Kindle displaying the Date face with a monthly calendar and three tiles" width="48%">

*Modular and Date on a Kindle Paperwhite. Both photos were edited with AI to show sample data.*

</div>

## Install

You need a Kindle that already runs KOReader. The offline plugin works without a computer running in the background, a GitHub account or Wi-Fi.

1. [Download the ZIP](https://github.com/ashwinexe/kindle-complications/archive/refs/heads/main.zip) and unzip it. To keep your own changes on GitHub, use the template above and choose **Private**.
2. Exit KOReader, connect the Kindle over USB and copy the **whole** `complications.koplugin` folder into `koreader/plugins/`. Check that `koreader/plugins/complications.koplugin/main.lua` exists.
3. Optionally put a few EPUBs directly in `documents/Complications/Stack/`. Create the folders if needed.
4. Eject the Kindle, unplug it and start KOReader. Close the current book if it opens directly. You can also open **Tools → Complications**.

The plugin was tested in KOReader's Linux emulator at 1236 × 1648, the Paperwhite 5 resolution. Other aspect ratios, physical charging events and sleep behaviour still need device testing. This project does not install KOReader or change firmware.

## Set up with an agent

Paste this into Codex, Claude Code or another coding agent.

> Help me install https://github.com/ashwinexe/kindle-complications on my Kindle. Read SKILL.md, ask which tiles I want, and prepare the plugin for my device. Start offline. Show me how to check the installation.

For guided local setup, run `python3 scripts/setup.py --interactive` **before** copying the plugin. You can also copy [config.sample.lua](complications.koplugin/config.sample.lua) to `config.lua` beside it and edit that file. Restart KOReader after changes. Treat this file as private executable code.

## Make it yours

<div align="center">

<img src="docs/images/modular.png" alt="Modular face with a clock, weather, reading stack and two developer tiles" width="31%"> &nbsp; <img src="docs/images/date.png" alt="Date face with a monthly calendar over a large day number" width="31%"> &nbsp; <img src="docs/images/offline.png" alt="Offline Modular face showing this week, a personal note and year progress" width="31%">

*Modular · Date · Modular offline*

</div>

| Gesture | What happens |
| --- | --- |
| Swipe sideways | Switch between Modular and Date |
| Hold either bottom tile on Modular | Choose a note, year progress, battery, usage or Rex. Pick **Use configured default** to reset |
| Tap the stack, then a title | Open an EPUB. Tap the dark Continue row to jump straight back in |
| Hold a title in the stack | Mark it finished in KOReader. The file stays on the device |
| Tap Menu | Refresh, enter Dock or return to the KOReader file browser |

**Dock** turns the screen sideways. Enable automatic docking from the menu to keep the Kindle awake while charging. Swipe sideways to leave Dock.

<p align="center"><img src="docs/images/desk.png" alt="Landscape desk clock with an offline monthly calendar" width="48%"> &nbsp; <img src="docs/images/dock.png" alt="Landscape Dock with a four-day forecast, Rex sessions and usage meters" width="48%"></p>

**Reading stack** uses local EPUBs and KOReader progress. [Import links or Safari Reading List](docs/companion.md#reading-list) for article titles, sources and reading times. Enable `home_tap` to replace the top-left page-flipping shortcut with a return to Home.

**Sleep calendar** is optional. Enable `sleep_calendar`, restart KOReader and select `documents/Complications/.sleep/` as the image folder in KOReader's sleep screen settings. Show hidden folders if necessary. The image updates on launch or wake and stays static while asleep.

<p align="center"><img src="docs/images/stack.png" alt="Reading stack with minutes and progress" width="31%"> &nbsp; <img src="docs/images/picker.png" alt="Long press menu for changing tiles" width="31%"> &nbsp; <img src="docs/images/sleep.png" alt="Sleep calendar showing the current day" width="31%"></p>

**Live tiles** are optional. The [Python companion](docs/companion.md) can fetch a forecast from [Open-Meteo](https://open-meteo.com/), read CodexBar usage or show read-only Rex sessions. Each source is opt-in. Terminal text has its own switch. The emulator screenshots use sample data.

## Build a complication

Add a Lua file under `complications.koplugin/` and select it in your local configuration. The [year progress example](complications.koplugin/kc_tile_year.lua) is a complete tile. See the [drawing API and emulator guide](docs/development.md).

## Update or remove

Exit KOReader before USB changes. Back up the installed folder, then copy updated plugin files over it, keeping your local `config.lua` and custom tiles. A template copy has independent history, so updates are manual. To uninstall, leave Dock, restore your previous sleep screen if needed, remove only `complications.koplugin` and restart KOReader. Your books remain in `documents/Complications/`.

## Credits and licence

Inspired by [Kaiwalya Koparkar’s Kindle Daily](https://github.com/kaiwalyakoparkar/kindle-daily-skill). Built for [KOReader](https://github.com/koreader/koreader). Independent of Amazon.

Code is licensed under [AGPL-3.0-only](LICENSE). The bundled Inter font subsets are by the Inter Project Authors and distributed under the [SIL Open Font License](complications.koplugin/fonts/OFL.txt). Weather icons use KOReader's installed symbol font.
