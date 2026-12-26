# Roadmap

## v0.1 — delivered

- Flutter 3.50 project skeleton, Riverpod + go_router.
- Monochrome Obsidian/Pearl themes with system option.
- Adaptive TV/mobile shell.
- TheSportsDB metadata plus the keyless DamiTV, SportzX and AK47 sources — no API keys required.
- Event dedupe + stream ranking.
- Generic M3U parser and deterministic event→channel matching.
- Native player with source changer, automatic failover and custom controls.
- Four-pane Multiview with six layouts.
- Schedule, channels, search, settings, spoiler-free mode, favorites.

## v0.2 — next

1. ~~`flutter create` platform folders, run `flutter analyze`, fix any analyzer findings.~~ ✅ done
2. ~~Add a real 320×180 Android TV banner and leanback manifest entries.~~ ✅ done
3. ✅ Built debug APK successfully (`app-debug.apk`, cold 3-ABI build in ~35 min). Next: install on a real Android TV / phone and verify live feeds; tune `ChannelMatcherService` thresholds against real playlists.
4. Replace timed-out `http://` playlists with HTTPS mirrors or mark them clearly in Settings.
5. Add a cached "last known good" event list so the home screen is never blank offline.

## v0.3 — player upgrades

- `media_kit` backend for DASH/ClearKey, referer headers, and more reliable 4-way multiview.
- Per-pane audio routing and drag-to-resize panes.
- Picture-in-picture on Android TV / iOS where supported.

## v0.4 — data upgrades

- EPG/XMLTV import so matched channels show *what is actually on now*.
- Self-hosted `rebeliptv`-style bridge for users who want a single proxied M3U + XMLTV endpoint.
- No keyed or paid APIs — keyless public feeds only.
- Local favorites sync export/import.

## Explicitly out of scope

- Movies, TV series, VOD catalogues. Sports only (including award shows and draw events).
- Ads, analytics, accounts, telemetry.
- Stremio addon support.
- Bundling or redistributing any stream. The app is a player; you supply the sources.
