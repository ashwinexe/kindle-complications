# Optional sources

The plugin works offline. Add only the sources you want. The companion uses Python 3.9+ and the standard library. The article importer is a separate command.

## Weather

On a computer on your trusted home network, replace the example host with its LAN address. Use a city location for the forecast. Run both commands in the same checkout.

```sh
python3 scripts/setup.py --feed-url http://companion.local:8377
KC_PLACE=Lisbon KC_LAT=38.72 KC_LON=-9.14 python3 scripts/feed.py serve --bind 0.0.0.0 --weather
```

The first command generates a random token locally in `.feed_token` and writes the matching plugin configuration. If you already have a config, run `python3 scripts/feed.py init` and set `feed_url` and `feed_token` locally using the [sample](../complications.koplugin/config.sample.lua). Keep both files private. Copy the plugin to the Kindle and restart KOReader.

The second command runs until you stop it. It sends your chosen coordinates to [Open-Meteo](https://open-meteo.com/) and uses Celsius and the forecast location's time zone. Set `KC_TZ` for a specific time zone. Open-Meteo provides the [forecast data](https://open-meteo.com/en/docs). Check their terms for your use.

The server defaults to loopback. Binding to 0.0.0.0 exposes the service on all IPv4 interfaces. Limit access to your trusted LAN. HTTP sends the bearer token and feed in clear text. Do not forward the port to the internet. For encrypted transport, use a trusted HTTPS endpoint. If the host name fails on the Kindle, use a reachable LAN IP instead. Live refresh needs curl on the device.

The Kindle requests `/home.json` on opening Home, waking or reconnecting, then every five minutes on Home or every minute in Dock. Tap **Menu → Refresh** to retry. The sync time reflects the feed request. A collector may still have older data. While offline the last response remains in `documents/Complications/.feed.json`. Remove the feed settings and that cache to disconnect and clear stored data.

## Usage and sessions

Add flags to the same server command or run without weather.

```sh
python3 scripts/feed.py serve --bind 0.0.0.0 --usage --rex
```

- `--usage` calls the installed, configured CodexBar CLI. Only provider labels, usage windows, percentages and resets are collected.
- `--rex` reads local Rex session names, host names and process information. It inspects pane contents on the host to infer state. No keystrokes are sent. Use `--rex-server LABEL` for additional configured Rex hosts.
- `--text` with `--rex` includes recent terminal lines and prompt details. These may contain sensitive text and are cached on the Kindle. Leave this off unless you intend to share that content.
- For another computer, add `--allow-push` to the server. Securely copy the same `.feed_token` to the second checkout and run `python3 scripts/feed.py push --to http://companion.local:8377 --usage --rex`. This sends data every 30 seconds. The server drops pushed terminal lines and prompt details by default. To share them, enable `--allow-push-text` alongside `--allow-push` on the server and `--text` on the sender. Only enable this if you trust every sender with the shared token. Entries expire after ten minutes without a push.

<p align="center"><img src="images/rex.png" width="45%" alt="Read-only Rex pane displaying fictional map project output with terminal text enabled"></p>

## Reading List

Use [uv](https://docs.astral.sh/uv/) for the optional article dependencies. Replace the URL below with an article you can access. The Safari option reads the local macOS bookmarks file and may require permission to read Safari data. It fetches links from the list, so use individual URLs if you prefer to choose each request.

```sh
uv run scripts/articles.py --url https://example.org/story
uv run scripts/articles.py --safari --limit 5
```

The importer extracts plain text from readable HTML and skips known URLs. It cannot sign into sites or transcribe videos. Keep `out/` private. It contains the source URLs and texts. Over USB, merge `out/Complications/Stack/` into `documents/Complications/Stack/` and copy `out/Complications/library.json` beside the Stack folder. Keep the same computer's index between runs. Back up any existing index from another source before replacing it.

This is a one-way import. Finished status and highlights stay on the Kindle. No GitHub token or automated book deletion is involved.
