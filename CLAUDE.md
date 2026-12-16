# Working on Complications for Kindle

Read SKILL.md for setup and docs/development.md for the drawing API and emulator.

- The installable directory is complications.koplugin. Lua runs inside KOReader. Keep drawing offline, bounded and usable with no companion or books. A broken tile must leave the file browser accessible.
- Use scripts/setup.py for local settings. Config, tokens, cached JSON, sidecars, user-generated articles and real device captures are private. Keep them out of version control, logs and example data. Use scripts/samples.py in a disposable directory for screenshots.
- The companion is optional. Keep collectors and terminal text opt-in. Preserve read-only Rex behaviour. Do not push reading activity to this repository.
- Run python3 -m unittest discover -s tests -v and check each Lua file individually with luac -p. For UI changes, test the affected faces and the offline state with scripts/preview.sh. Inspect the actual PNGs for clipping, setup dialogs and overlapping zones.
- Installation, publishing, enabling a service or modifying a connected device are separate actions. Follow the user's requested scope.
