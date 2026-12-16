---
name: kindle-complications
description: Configure, preview, install or extend Complications for Kindle on a device already running KOReader. Use for custom tiles, optional companion feeds and local EPUB stacks.
---

# Complications for Kindle

Work from this checkout. Read README.md and AGENTS.md. If only a URL was supplied, clone the public project locally. A GitHub account is optional.

- Establish whether KOReader is installed and which device and host OS are in use. If KOReader is absent, explain that prerequisite. Do not modify firmware.
- Start with the offline plugin. Resolve only preferences relevant to the request. A local note, automatic dock, reader shortcut and calendar can be set via scripts/setup.py. Run it with flags for selected options, or skip it entirely for stock defaults. Preserve any existing config.lua and KOReader settings.
- For weather, usage or Rex, follow docs/companion.md. Collect only requested data. Use a city-level location for weather. Keep terminal text off unless requested. Never put a token into a prompt, log, commit or screenshot.
- For a new tile, follow docs/development.md. Check it with sample data and check the offline fallback. Never test with the user's reading history or sessions unless needed and authorised.
- For USB installation, verify the mounted volume contains koreader/plugins and that KOReader has exited. Copy only the plugin folder. Preserve local configuration and custom modules on updates. If the device is absent, prepare the folder and give the exact remaining steps. Do not claim hardware verification from an emulator run.
- Confirm the user can reach Menu → KOReader file browser. Report enabled features, data flows, tests, and how to undo the changes.
