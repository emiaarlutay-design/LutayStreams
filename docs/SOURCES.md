# Source research notes

Every link from the brief was opened and assessed. This file is the audit trail.

## Observed status legend

- ✅ usable JSON / documented API
- ⚠️ reachable but fragile (HTML, rate-limited, bot-walled, or needs a key)
- ❌ unreachable, seized, or no public contract
- 📚 reference project — ideas only, not a runtime dependency

## 1. Event / stream aggregators

| Source | Status | What it provides | How LutayStreams uses it |
|---|---|---|---|
| [1xAPI football](https://github.com/1xapi/football-live-streaming-api) | ⚠️ (keyed) | RapidAPI football feed with 2–13 streams per match. Reviewed, but requires a personal API key. | **Excluded by design** — the app uses no keyed APIs. |
| [footyLive](https://github.com/OgBek/footyLive) | 📚 | Next.js 16 aggregator; stream scoring, stale-while-revalidate cache, HLS fallback, 4-stream multistream arena, glassmorphic dark UI. | Inspired ranking + multiview design. |
| [live-sport-plugin (Nuvio)](https://github.com/rajhodedara/live-sport-plugin) | 📚 | 13+ scrapers, coalescing HLS manifest proxy, WASM decryption, circuit breakers, Jaro-Winkler-style stream scoring, declarative YAML providers. | Inspired resilience, scoring and provider abstraction. We do **not** use Stremio addons. |
| [SimplStream](https://github.com/JustANormalChurro/SimplStream) | 📚 | Multi-server switching, theme support, 4K TV layout. | Inspired source picker + TV sizing. |
| [XStream](https://github.com/SanuSanal/xstream) | 📚 | Flutter app; configurable streaming sites with popup blocking. | Inspired the "no popups / no ads" player rule. |
| [sportsflix](https://github.com/rtfpessoa/sportsflix) | 📚 | Ruby CLI that hands Arenavision streams to VLC. | Historical reference only. |
| [all-sports-api](https://github.com/api-evangelist/all-sports-api) | 📚 | Third-party profile of All Sports API (`apiv2.allsportsapi.com`), key required, 14-day trial. | Not integrated (keyed). |
| [VIPSE TV](https://gitlab.com/ayman707-ux/vysetv) | 📚 | Small recent GitLab project; useful Flutter reference. | No code reused. |

## 2. Schedules, metadata & event→broadcaster matching

| Source | Status | What it provides | How LutayStreams uses it |
|---|---|---|---|
| [TheSportsDB free API](https://www.thesportsdb.com/free_sports_api) | ✅ | Free JSON (`api/v1/json/3/...`), fixtures, scores, badges, artwork, TV listings. | `TheSportsDbEventSource` is the always-on schedule/crest backbone; its events are merged with the remaining stream providers. |
| [SportEventz](https://www.sporteventz.com/) | ⚠️ | HTML day-by-day broadcast schedule with per-sport pages and league filters. | Not scraped at runtime (fragile); documented in `SourceEndpoints.sportEventzDay()`. |
| [livesoccertv-parser](https://github.com/pablopunk/livesoccertv-parser) | 📚 | Parses matches with `competition`, `date`, `time`, `game`, `tvs[]`; timezone option. | Algorithm parity for `ChannelMatcherService`. |
| [api.livesoccertv.com help](http://api.livesoccertv.com/help.php?lang=en) | ⚠️ | App help text only; explicitly no stream links. The parser scrapes the site, there is no documented JSON API. | No runtime dependency. |
| [api-football.com](https://www.api-football.com/) | ❌ | Cloudflare bot wall from this environment. | Not integrated. |
| [Free API Live Football Data](https://rapidapi.com/Creativesdev/api/free-api-live-football-data) | ⚠️ | RapidAPI, key required. | Not integrated — keyed API. |
| [SerpApi Google Sports](https://serpapi.com/google-sports-api) | ⚠️ (key) | `engine=google_sports`, needs `kgmid`, `sp`, `type`; costs money. | Not integrated — paid keyed API. |
| [NuvioPlusIPTV](https://github.com/homelessbrian/NuvioPlusIPTV) | 📚 | TiviMate-style guide, 4-way Multiview, Sports hub that matches fixtures to **your own** channels, league networks, score alerts, setup sync. | Primary inspiration for event→channel matching and multiview behaviour. |
| [SportioTV](https://github.com/trenntl/SportioTV) | 📚 | Android TV, 81 ESPN leagues, fixture→channel matching requiring **both** teams, mpv + ExoPlayer, 25 languages. | Our matcher requires both team tokens too; avoids false positives. |
| [Nuvio-ReSeq](https://github.com/abbaskip/Nuvio-ReSeq) | 📚 | Sports Hub feeds from ESPN/TheSportsDB/sporting-events.org, public `sports-base.json`, deterministic match + EPG. | Inspired the public-feed + deterministic matching split. |

## 3. IPTV playlists & servers

| Source | Status | What it provides | How LutayStreams uses it |
|---|---|---|---|
| [rebeliptv](https://github.com/rebeliptv/iptv) | 📚 / self-host | Docker server: 480+ channels, live events, 4-way multiview, own player, M3U+XMLTV endpoints, sports-only mode. | You can paste your own server's M3U URL in Settings. |
| [topic: sports-channels](https://github.com/topics/sports-channels) / [topic: free-streams](https://github.com/topics/free-streams) | 📚 | Topic pages; only two/ zero relevant repos respectively. | Nothing actionable. |

## 4. Shut-down / blocked references

- **dudetvapi / DUDE TV** — the original GitHub account, repository and Pages feeds returned HTTP 404 on 2026-12-12 and the provider was removed. It was later **restored** via the `STCREATIVE12/Sportzx-dudeapi` fork: the fork's Actions still refresh `public_decrypted/`, and the app now reads the feed from `raw.githubusercontent.com/STCREATIVE12/Sportzx-dudeapi/main/public_decrypted/` (Pages is not enabled on the fork).
- **App-derived providers (2026-12-12)** — CrexiFy, GeeSports, AK47Sports and CricZ TV v7.4 were added from APK-level API recovery (`App Aks/api_recovery`), and PlayZ/PLAYfy/LivXow/SK Tech were rewired to their recovered direct hosts/codecs. Status: CrexiFy and GeeSports verified live; AK47Sports host currently bot-walls non-app clients (403); LivXow/CricZ TV server token migrated past the shipped native decoder (wired, currently undecodable); CRICFy v7.5 codec was not recovered (packed DEX, dead default host) and CricZTV Flutter's `edge.hamyra.xyz` content API no longer answers — neither was added.
- **ppv.to** — returns a law-enforcement seizure notice (Operation Offsides). This is a **different domain** from the live `ppv.st` / `api.ppv.st`. Not integrated.
- **TimStreams, PPV (ppv.st), ScoreZoneTV, StreamFree** — removed as providers by maintainer decision (2026-12-12). Their event sources, resolvers, toggles and cached events are purged; the PPV WASM host/assets were deleted with them.
- **streamed.pk** — discontinued; intentionally excluded per your instruction (the `JOKERPADDY/streamed-pk-resolver` repo was reviewed but not integrated).
- **api-football.com** — Cloudflare wall; not integrated.

## 5. Resolver bridges (reviewed)

| Repo | What it does | How LutayStreams uses it |
|---|---|---|
| [Lunatic16/ppv-hls-proxy](https://github.com/Lunatic16/ppv-hls-proxy) | Node server. `POST /api/embed {iframe}` → `{streamUrl, proxiedUrl}`. Replays `/fetch` protobuf handshake, runs `gasm.wasm`, proxies HLS. Mirrors `api.ppv.st/.cx/.to/.in/.live`. | Reviewed only — PPV was removed as a provider, so **not integrated**. |
| [JOKERPADDY/streamed-pk-resolver](https://github.com/JOKERPADDY/streamed-pk-resolver) | Node server for streamed.pk with `POST /api/resolve`, `lock.wasm`, relay. | Reviewed only — streamed.pk is discontinued, so **not integrated**. |
| [rajhodedara/live-sport-plugin](https://github.com/rajhodedara/live-sport-plugin) | 13+ providers. `EmbedIndiaProvider` uses `gasm_india` WASM for `embedindia.st`. | Reference for SportzX decoding only; its PPV/TimStreams providers are not integrated. |

## 6. Sources added after provider review

| Source | Endpoint | Implementation |
|---|---|---|
| SportzX | three encrypted gateways (`events.json`, `channels/{id}.json`) | `SportzXEventSource` + `SportzXResolver`, using a Dart port of the custom SXR sponge cipher with AES-128-CBC fallback. |
| AK47 | `hellobabu.xyz/events.txt`, two plain M3U mirrors, `pro/*.txt` | `Ak47Source` + `Ak47Resolver`, using a Dart port of the AES payload decryptor. The events host currently 404s, so the M3U mirrors supply channels meanwhile. |

## 7. Built-in resolution

PPV's former in-app WASM resolver (hidden WebView running `gasm.js`/`gasm.wasm`)
was removed together with the PPV provider on 2026-12-12, including its bundled
assets and app-root host widget. Remaining providers resolve natively in Dart
or, for generic JS embeds, through the shared `WebViewEmbedProbe`.

## 8. Source health notes (24 Nov 2026)

* **AK47** — `hellobabu.xyz/events.txt` now returns **404**. Its
  `fawasp.pages.dev/playlist.txt` mirror still carries ~18 real `Team A vs
  Team B` fixtures, so those are parsed into matches (generic 24/7 rows are
  skipped) instead of being dropped by the playlist sports filter.
* **SportzX** — the live gateway serves protocol **v4** with key material that
  is not published. The upstream plugin's own `SportzXCrypto.js` also fails
  with `HMAC tag mismatch`, so this is an upstream rotation, not a local bug.
  Following upstream's own `SportzXProvider` fallback, the source now uses the
  refreshed plaintext catalogue at
  `raw.githubusercontent.com/rajhodedara/live-sport-plugin/main/src/data/sportzx_events.json`
  (with a bundled snapshot for offline use) whenever decoding fails. Fixtures
  therefore stay populated; their per-event channel files are still encrypted,
  so playable streams come from the other sources merged onto the same match.

## Tooling note

DonSeTch (`npm i -g donsetch`, v5.5.10) was installed and used for this research. It successfully read endpoints the built-in fetcher rejected (the livesoccertv help page) and confirmed the exact public M3U schema. It also confirmed which hosts are genuinely dead or bot-walled rather than merely mis-fetched.
