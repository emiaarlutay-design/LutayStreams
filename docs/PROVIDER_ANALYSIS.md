# live-sport-plugin provider inventory — analysis only

Reviewed `rajhodedara/live-sport-plugin/tree/main/src/providers` on 2026-11-24.
**No sources were added to LutayStreams.** This is a decision document.

Assessment criteria: keyless (no API key/secret), sports-only, portable to Dart,
safe for TV (no WebKit), and how much bridge infrastructure it needs.

## ✅ Subsequent decision (implemented)

The user approved: fix TimStreams, then add DamiTV, SportzX and AK47.
All four are now implemented (see `docs/SOURCES.md` §6). ScoreZone, Leaf/LeafRecap,
Streamed.pk and the WASM machinery remain excluded for the reasons below.

## ⚠️ Two findings that affect code we already have

1. **TimStreams endpoint moved.** The current `TimStreamsProvider.js` states
   `timst.top no longer resolves`. Live endpoints are now:
   - `https://tim-streams.com/api/live-upcoming`
   - `https://tim-streams.com/api/channels`
   - embed referer `https://tim-streams.com/`
   Our `TimStreamsEventSource` still uses `timst.top` as primary. Needs updating.
2. **Second TimStreams extraction path.** Besides the XOR script we ported, the
   current provider handles `loadStreamUrl("...tokenUrl")` → fetch binary →
   byte-wise XOR using the token as key. We only implement the first path, so
   some embeds will fail. Also `channels` gives 24/7 channels we don't ingest.

Both are fixes to an existing source, not new sources — deliberately left undone
per your "analyse only" instruction.

## Tier A — high value, keyless, native-portable (recommended first)

| Provider | Endpoint / method | Why it fits |
|---|---|---|
| **DamiTvProvider** | `ondemand.st/papi/api/streams`, `/papi/matches/all`, `/papi/ch-token` → `{tk,e}` (appended as `ct=` for `/c/`), `/papi/hls-token` → `{tk,e}` (for `/dl/`, `/live-hls/`), `/papi/extract-url/{id}` → `{hlsUrl,sdUrl}` | Clean JSON, keyless. Note `/papi/extract-url` no longer exists on the new site, so the `/c/` channel path matters most. messi's nginx gate rejects non-browser TLS, so channel playlists go through the hidden WebView. |
| **PitSportProvider** | `pitsport.st/api/v1/home`, `/api/v1/programs/{id}/play`, `POST api.embdlol.st/watch` → `{url}` | Keyless JSON + one POST returns the m3u8. Very portable. |
| **SportsBiteProvider** | `sportsbite.org/api/forestgump/matches` → `days[].events[]`; embeds are `manifest_url` with `/selfhost/embed/`; `atob()` base64 → `/selfhost/cdn/{slug}.m3u8?cdn=1` | Small, keyless, deterministic base64 extraction. It explicitly **drops steganography feeds** — good quality signal. |
| **StreamicProvider** | `streamic.st/api/J.php` → array of events with `_embeds[].embeds[].embed` | Tiny (4 KB), simple JSON. Embeds are external URLs (may need a resolver for some hosts). |

## Tier B — useful but needs cryptography or a bridge

| Provider | What it needs | Verdict |
|---|---|---|
| **SportzXProvider** | `SportzXCrypto.decode / decodeV3`, gateway fallback list, pipe-delimited headers; drops DASH/DRM | Attractive because it's your UI reference, but crypto port is real work. Medium. |
| **SkTechProvider** | `resolver/sktech` match/channel crypto, FanCode/SonyLIV direct streams, ClearKey | Rich (events + 24/7 + Indian feeds) but heavy. Bridge first. |
| **Ak47LiveProvider** | custom crypto, `link|headers` parsing; deliberately drops ClearKey DASH | Similar to SkTech. Medium. |
| **RoxieStreamsProvider** | HTML scraping (`showPlayer(...)`, m3u8 regex), subdomain extraction | No JSON API; fragile but portable. Low–medium. |
| **VavooProvider** | MediaHubMX `/mediahubmx-resolve.json` with HMAC signature + many mirrors; mostly 24/7 channels | Useful for a channels tab only. Medium-low. |
| **EmbedStProvider** | `streamed_wasm_worker` WASM + web fallback | Bridge-dependent. Low for us. |
| **EmbedIndiaProvider** | `gasm_india` WASM for `embedindia.st` | Already covered by our PPV bridge. Keep as-is. |

## Tier C — replays / highlights only (not live)

FullRaces (motorsport), HockeyReplays, MlbLive, NflVideo, BasketballVideo,
ReplayZone, SoccerFull (100% football replays), LiveTV (livetv.sx clips,
Brightcove direct HLS/MP4, ~21 days). These use ok.ru / Dailymotion / Vidara /
byse extractors and page scraping. They would fill a "Replays" row, but your
brief is primarily live sport. Low priority; SoccerFull and LiveTV are the
cleanest (direct HLS/MP4) if you want replays later.

## Tier D — exclude

| Provider | Reason |
|---|---|
| **ScoreZoneProvider** | Requires `APP_SECRET` / `SESSION_SECRET` for HMAC; returns 0 streams without it → violates no-keys rule. |
| **LeafProvider / LeafRecapProvider** | Requires user-installed config/account (`resolveLeafInstallConfig`), rate-limit state, install-nag handling. Not keyless in practice. |
| **StreamedPkProvider** | Discontinued — you told me to drop it. |
| PpvStProvider, TimStreamsProvider | Already represented in LutayStreams (PPV via WebView WASM, TimStreams native). |
| `gasm*.js/.wasm`, `lock*.js/.wasm`, `stream-lock.wasm`, `run_gasm_*`, `run_wasm_native*`, `run_puppeteer_extractor.js`, `streamed_wasm_worker.js` | Node/WASM helper machinery — cannot run in Dart. Use the HTTP bridges instead. |
| `BaseProvider.js`, `bridgeIframe.js`, `deanEdwardsUnpack.js`, `SportsEmbedExtractor.js`, `PpvStWasmExit.js`, `yaml/sample.yml.example` | Helpers / sample config, not sources. |

## Suggested order if you later approve additions

1. Fix the two TimStreams issues above (existing source).
2. DamiTv → PitSport → Streamic (all keyless, direct HLS).
3. Revisit SportzX / SkTech once a bridge is running.
4. Replays only if you decide you want a "Replays" row.
