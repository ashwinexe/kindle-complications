# Build a tile

Modular has two interchangeable slots under the reading stack. The clock, reading stack and the other faces have fixed layouts. Use the local config to set a default tile, then hold the slot and select **Use configured default** if you previously picked a tile on the device.

Save this as `complications.koplugin/kc_tile_count.lua`.

```lua
return function(home, c, x, y, w, h)
    c:box(x, y, w, h)
    c:text("Unread", x+18, y+16, {size=15, weight=800})
    c:text(tostring(#home.stack), x+18, y+h/2-20, {size=36, weight=800})
    c:zone(x, y, w, h, function() home:show("stack") end)
end
```

Put `tiles = { "count", "year" },` inside the table in `config.lua`. Restart KOReader. Modules are trusted Lua code. Keep the name after `kc_tile_` to letters, digits and underscores and avoid built-in names.

## Drawing and data

- [kc_tiles.lua](../complications.koplugin/kc_tiles.lua) dispatches tiles and catches module errors. [kc_tile_year.lua](../complications.koplugin/kc_tile_year.lua) is a working example. Two slots can show the same module.
- [kc_canvas.lua](../complications.koplugin/kc_canvas.lua) scales from 618 portrait or 824 landscape units. Use the supplied rectangle, leave margins and set `max_w` on variable text. Tiles have variable height. Keep drawing within the bounds.
- `c:zone(x, y, w, h, tap, hold)` registers callbacks. The last matching callback wins. Leave hold free for the picker.
- [kc_home.lua](../complications.koplugin/kc_home.lua) owns the faces. Read `home.stack`, `home.continue`, `home.weather`, `home.feed` and `home.cfg`. All network data is optional. Render from cached values and avoid blocking calls during paint.
- A companion document is a JSON object with `v`, Unix timestamp `generated` and optional `weather`, `usage` and `rex`. See [the fixture](../scripts/samples.py) for examples. New collectors can add keys to `parts` in [feed.py](../scripts/feed.py) behind opt-in flags.

## Preview without hardware

Use Python 3, Bash, Docker and the [KOReader Linux tar.xz archive](https://github.com/koreader/koreader/releases) matching the Docker host architecture. Tested with the arm64 v2026.07.1 archive. The script creates a temporary profile under your home directory, mounts only that directory and runs the reader without networking. It ignores local config and uses fictional books, a mock battery and synthetic feed data.

```sh
export KO_ARCHIVE="$HOME/Downloads/koreader-linux-arm64-v2026.07.1.tar.xz"
scripts/preview.sh modular
scripts/preview.sh offline 'hold:300,1340'
scripts/preview.sh modular 'tap:550,820;wait:5;tap:45,50;wait:3'
```

Inspect `dist/<face>.png`. Other names are `date`, `dock`, `desk` (offline Dock), `empty`, `stack`, `rex` and `sleep`. For custom defaults, edit the temporary config line in scripts/preview.sh, never copy live credentials. To refresh the gallery, inspect each render before replacing files under docs/images.

## Checks

```sh
python3 -m unittest discover -s tests -v
for file in complications.koplugin/*.lua scripts/preview/*.koplugin/*.lua; do luac -p "$file" || exit 1; done
```

Use Lua 5.3 or newer for the syntax check. The importer test needs the optional dependencies listed in scripts/articles.py and otherwise skips. Test gestures, rotation, wake, sleep and the file browser exit on hardware before relying on a new layout.
