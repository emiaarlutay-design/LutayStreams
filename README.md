# LutayStreams

> Every game. One calm place.

A **free, ad-free, monochrome sports aggregator** built with Flutter. One codebase targets Android TV, Android, iOS and (via community toolchains) tvOS and Tizen OS. It combines live fixtures, a multi-source player with source switching, IPTV-to-event channel matching, and up-to-four-way Multiview — with zero movie content and zero advertisements.

## What is implemented in v0.1

- **Two hand-built monochrome themes** — Obsidian (black) and Pearl (white), plus "follow system". Change in *Settings → Appearance*.
- **Adaptive shell** — left-hand D-pad navigation rail on TV, bottom navigation on phone.
- **Source-agnostic data layer** — every upstream is mapped into one `SportEvent` model through an `EventSource` contract, deduplicated and ranked centrally.
- **Player with source changer** — native HLS playback via `video_player`, custom controls, automatic failover to the next source, quality badges, fullscreen.
- **Built-in stream resolution** — **SportzX SXR/AES-GCM**, **AK47 AES**, CrexiFy/PlayZ/PLAYfy/GeeSports/AK47Sports/LivXow/SK Tech app codecs, and native DamiTV HLS handling, all ported to Dart — no resolver URLs or API keys to configure. See `docs/SOURCES.md` §7.
- **IPTV matching** — generic M3U parser (tvg-* attributes + Ⓢ/Ⓨ/Ⓖ markers) with deterministic team/league/broadcaster scoring, sports-only filtering and dedupe.
- **Multiview** — up to four independent feeds, six layouts, active-pane audio, add directly from an event.
- **FPL Mini-league** — optional Settings toggle + league code. When enabled, an **FPL** tab shows league standings (gameweek and total points) and each manager's 15-player squad with photos, club badges, positions, fixtures played and captain points — all from the public Fantasy Premier League API, no key required.
- **Fast cold start** — last-good events are cached to disk and shown instantly while sources refresh; TheSportsDB calls were reduced and large M3U playlists load lazily on the event detail screen. TheSportsDB is the metadata backbone and is always on (its Settings switch is read-only).
- **Sports only** — no 24/7 channels anywhere in the feed, and no Channels/Search navigation.
- **Favorite teams are managed in Settings** via a guided sport → league → team box grid (league badges shown when available, no typing — remote-friendly); their games are promoted to the top of Home automatically — no heart button. Soccer and American football are separate sports. Spoiler-free mode, schedule and settings use persisted preferences.
- **Legal / source controls** — every source is individually switchable and off-by-default unless it is a documented public feed.

## Verified on this machine

- Flutter **3.50.1** / Dart **3.14.0** (installed at `C:\Users\Lutay\flutter`, also added to your user PATH).
- `flutter analyze` → **No issues found**
- `flutter test` → **19/19 tests passed** (ciphers, cache, 24/7 filtering, TBD handling, cross-source merging, sport classification, channel-match false positives)
- `flutter build web` → **succeeded**
- `flutter build apk --debug` → **succeeded** in 2088 s (cold build, three ABIs). Output: `build/app/outputs/flutter-apk/app-debug.apk` (~170 MB).
  - For faster debug builds use `flutter build apk --debug --target-platform android-arm64`.
- Generated platform folders: `android/`, `ios/`, `web/`. Android TV leanback intent + 320×180 banner added.
- `flutter doctor` still reports missing `cmdline-tools` / unaccepted licenses, but the Gradle build completed successfully using the installed Android SDK 36 + NDK.

## Quick start

```bash
# Flutter 3.50+ (Dart 3.14+)
flutter create . --project-name lutaystreams --platforms=android,ios,web
flutter pub get
flutter run
```

For Android TV, add the leanback launcher intent and a 320×180 banner (see [`docs/PLATFORMS.md`](docs/PLATFORMS.md)). For tvOS and Tizen, use the community CLI toolchains documented there.

## Architecture

```
lib/
├── core/          constants, theme, platform detection, HTTP, DI, router
├── data/
│   ├── models/    SportEvent, StreamSource, IptvChannel, AppSettings
│   ├── sources/   DUDE TV, TheSportsDB, DamiTV, SportzX, AK47, Sportify
│   │              (+ CrexiFy, GeeSports, AK47Sports, CricZ TV), generic M3U
│   └── repositories/  settings, events, IPTV
├── domain/        aggregation, channel matching, stream resolution, multiview
├── features/      home, event detail, player, multiview, schedule, channels,
│                  search, settings, shell
└── shared/        reusable widgets
```

Data flows **upward**: sources → repositories → domain services → Riverpod providers → widgets. No widget talks to an upstream API directly.

## Documentation

- [`docs/SOURCES.md`](docs/SOURCES.md) — every link you supplied, what it provides, and its observed status.
- [`docs/PLATFORMS.md`](docs/PLATFORMS.md) — real platform support, tvOS/Tizen setup, TV navigation rules.
- [`docs/ROADMAP.md`](docs/ROADMAP.md) — what is deliberately deferred.

## Important legal note

LutayStreams is a **player and aggregator**. It does not host, upload, store or resell video. It ships with sources disabled unless *you* enable them. Many community sources index publicly reachable streams of unclear licensing; you are responsible for using only sources you are permitted to access in your jurisdiction. The original `ppv.to` was seized by law enforcement. TimStreams, PPV, ScoreZoneTV and StreamFree were removed as providers, as was streamed.pk (discontinued).

No ads, no tracking, no accounts. Ever.
