# LutayStreams

> Every game. One calm place.

A **free, ad-free, monochrome sports aggregator** built with Flutter. One codebase targets Android TV, Android, iOS and (via community toolchains) tvOS and Tizen OS. It combines live fixtures, a multi-source player with source switching, IPTV-to-event channel matching, and up-to-four-way Multiview — with zero movie content and zero advertisements.

<p align="center">
  <img width="380" alt="LutayStreams logo" src="https://raw.githubusercontent.com/emiaarlutay-design/LutayStreams/main/assets/images/app_icon.png" />
</p>

## Preview

<p align="center">
  <img src="https://github.com/user-attachments/assets/d67e9f52-3c87-4cdb-ab1a-da9471fb50f2" alt="LutayStreams Screenshot 1" width="31%" />
  <img src="https://github.com/user-attachments/assets/5c003ff0-d47d-4393-986b-5415313556f5" alt="LutayStreams Screenshot 2" width="31%" />
  <img src="https://github.com/user-attachments/assets/b920eb9b-0909-4cb7-8b77-71c3fca54e1e" alt="LutayStreams Screenshot 3" width="31%" />
</p>

<p align="center">
  <img src="https://github.com/user-attachments/assets/b2788b17-9b1e-4b97-ad95-fc5956d81bdc" alt="LutayStreams Landscape Preview" width="96%" />
</p>

## What is implemented

- **Two hand-built monochrome themes** — Obsidian (black) and Pearl (white), plus "follow system". Change in *Settings → Appearance*.
- **Adaptive shell** — left-hand D-pad navigation rail on TV, bottom navigation on phone.
- **Source-agnostic data layer** — every upstream is mapped into one `SportEvent` model through an `EventSource` contract, deduplicated and ranked centrally.
- **Player with source changer** — native HLS playback, custom controls, automatic failover to the next source, quality badges, fullscreen.
- **Built-in stream resolution** — **SportzX SXR/AES-GCM**, **AK47 AES**, and the CrexiFy / PlayZ / PLAYfy / GeeSports / LivXow / SK Tech app codecs, all ported to Dart — no resolver URLs or API keys to configure. See `docs/SOURCES.md` §7.
- **IPTV matching** — generic M3U parser (tvg-* attributes + Ⓢ/Ⓨ/Ⓖ markers) with deterministic team/league/broadcaster scoring, sports-only filtering and dedupe.
- **Multiview** — up to four independent feeds, six layouts, active-pane audio, add directly from an event.
- **FPL Mini-league** — optional Settings toggle + league code. When enabled, an **FPL** tab shows league standings (gameweek and total points) and each manager's 15-player squad with photos, club badges, positions, fixtures played and captain points — all from the public Fantasy Premier League API, no key required.
- **Fast cold start** — last-good events are cached to disk and shown instantly while sources refresh; TheSportsDB calls were reduced and large M3U playlists load lazily on the event detail screen. TheSportsDB is the metadata backbone and is always on (its Settings switch is read-only).
- **Sports only** — no 24/7 channels anywhere in the feed, and no Channels/Search navigation.
- **Favorite teams are managed in Settings** via a guided sport → league → team box grid (league badges shown when available, no typing — remote-friendly); their games are promoted to the top of Home automatically — no heart button. Soccer and American football are separate sports. Spoiler-free mode, schedule and settings use persisted preferences.
- **Legal / source controls** — every source is individually switchable and off-by-default unless it is a documented public feed.

## Quick start

```bash
# Flutter 3.50+ (Dart 3.14+)
flutter pub get
flutter run
```

For Android TV, add the leanback launcher intent and a 320×180 banner (see [`docs/PLATFORMS.md`](docs/PLATFORMS.md)). For tvOS and Tizen, use the community CLI toolchains documented there.

## iOS sideloading

This repo includes a GitHub Actions workflow (`.github/workflows/ios-build.yml`) that builds an **unsigned** IPA for sideloading with SideStore / AltStore — no paid Apple Developer account required. Trigger it from the **Actions** tab ("Build iOS unsigned IPA"), then download the `LutayStreams-unsigned-ipa` artifact and sideload it. Free-signed apps expire every 7 days; SideStore auto-refreshes them.

## Architecture

```
lib/
├── core/          constants, theme, platform detection, HTTP, DI, router
├── data/
│   ├── models/    SportEvent, StreamSource, IptvChannel, AppSettings
│   ├── sources/   DUDE TV, TheSportsDB, SportzX, AK47, Sportify
│   │              (+ CrexiFy, GeeSports, CricZ TV), generic M3U
│   └── repositories/  settings, events, IPTV
├── domain/        aggregation, channel matching, stream resolution, multiview
├── features/      home, event detail, player, multiview, settings, shell
└── shared/        reusable widgets
```

Data flows **upward**: sources → repositories → domain services → Riverpod providers → widgets. No widget talks to an upstream API directly.

## Documentation

- [`docs/SOURCES.md`](docs/SOURCES.md) — every link you supplied, what it provides, and its observed status.
- [`docs/PLATFORMS.md`](docs/PLATFORMS.md) — real platform support, tvOS/Tizen setup, TV navigation rules.
- [`docs/ROADMAP.md`](docs/ROADMAP.md) — what is deliberately deferred.

## Important legal note

LutayStreams is a **player and aggregator**. It does not host, upload, store or resell video. It ships with sources disabled unless *you* enable them. Many community sources index publicly reachable streams of unclear licensing; you are responsible for using only sources you are permitted to access in your jurisdiction. The original `ppv.to` was seized by law enforcement. TimStreams, PPV, ScoreZoneTV, StreamFree and DamiTV were removed as providers, as was streamed.pk (discontinued).

No ads, no tracking, no accounts. Ever.