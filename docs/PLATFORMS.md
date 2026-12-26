# Platform support (the honest version)

Flutter's officially maintained targets are **Android, iOS, Web, Windows, macOS and Linux** (Flutter 3.50 / Dart 3.14). Android TV is an Android target. **tvOS and Tizen are not official Flutter targets** — they use community/Samsung forks. This project is written to work on all of them, but the build toolchain differs.

| Target | Status | How to build | Notes |
|---|---|---|---|
| Android phone | ✅ Official | `flutter build apk` / `appbundle` | minSdk 24 (Flutter 3.50). |
| Android TV / Google TV | ✅ Official target, TV UI via code | `flutter build apk` | Add leanback launcher intent + 320×180 banner. D-pad navigation uses `Focus`/`InkWell`. |
| iOS | ✅ Official | `flutter build ipa` (macOS + Xcode) | iOS 15+. |
| Web | ✅ Official | `flutter build web` | Useful for quick UI checks; some playlists will be CORS-blocked. |
| macOS / Windows / Linux | ✅ Official | `flutter build …` | Desktop-sized layout falls back to phone-style nav. |
| **tvOS** | ⚠️ Community fork | [`flutter-tvos`](https://github.com/fluttertv/flutter-tvos) | macOS only. `Platform.operatingSystem == 'tvos'`. **No WebKit**, no `webview_flutter`, no haptics/clipboard. Our `isEmbed` sources are filtered out there. Plugins need a `tvos:` platform key. |
| **Tizen OS (Samsung TV)** | ⚠️ Samsung fork | [`flutter-tizen`](https://github.com/flutter-tizen/flutter-tizen) | Tizen 6.0+ (2021+) only. Use the **2026 SDK** for 2026 TVs (GCC 14.2.0). `flutter-tizen` replaces the `flutter` CLI. Assets must not use `platforms: [tizen]` (share Android channel). |

## Stream format support

- **HLS / MP4 (`video_player`)** — all platforms. This covers AK47, matched IPTV channels and DamiTV.
- **DASH + ClearKey (`better_player_enhanced`)** — **Android only**. Some feeds (currently SportzX) serve `cenc.mpd` with a `keyId:key` ClearKey pair; the feed resolver reads that key and hands the stream to the Media3 player. iOS/AVPlayer has no ClearKey support, so these sources are not playable there.
- Cross-platform ClearKey is possible in principle with a libmpv-based player (`media_kit`) that accepts raw keys, but it has no standard ClearKey license-server flow and would need its own validation. It is **not** wired in currently.

## Android TV checklist

1. Generate platform folders if missing:
   ```bash
   flutter create . --project-name lutaystreams --platforms=android,ios,web
   ```
2. In `android/app/src/main/AndroidManifest.xml`, add to the `<activity>`:
   ```xml
   <intent-filter>
     <action android:name="android.intent.action.MAIN" />
     <category android:name="android.intent.category.LEANBACK_LAUNCHER" />
   </intent-filter>
   ```
   and at `<manifest>` level:
   ```xml
   <uses-feature android:name="android.software.leanback" android:required="false" />
   <uses-feature android:name="android.hardware.touchscreen" android:required="false" />
   ```
3. Add a 320×180 drawable named `tv_banner` and set `android:banner="@drawable/tv_banner"`.
4. Keep `INTERNET` permission (Flutter adds it by default). Cleartext traffic is needed only for the few `http://` playlists; prefer replacing those with HTTPS mirrors.
5. Remote control: `InkWell`/`Focus` handles D-pad selection and the OK button. Avoid swipe-only gestures. `PlatformDetector.formFactor()` treats large-screen Android as TV; users can force this in Settings.

## tvOS checklist

1. Use `flutter-tvos versions` to find the release matching your Flutter SDK, then `flutter-tvos use <version>`.
2. `flutter-tvos create` / `flutter-tvos run -d <simulator_id>`.
3. Only plugins with a `tvos:` platform entry load. `video_player` needs a tvOS-federated implementation from the [FlutterTV plugin index](https://github.com/fluttertv/plugins) (or port it with `flutter-tvos plugin port`).
4. Because WebKit is unavailable, `PlatformDetector.supportsWebView == false` and embed sources are filtered from every player path.

## Tizen checklist

1. Install `flutter-tizen`, then `flutter-tizen create` (or `flutter-tizen create .` on an existing project).
2. `flutter-tizen devices` → `flutter-tizen run` / `flutter-tizen run --release`.
3. Use a 2026 Tizen SDK for 2026 TVs; older GCC-built plugins will fail to link.
4. Do not rely on Google Play Services / Firebase. This project uses only `shared_preferences`, `dio`, `video_player` and `cached_network_image` — each needs a Tizen implementation check before release.

## Player note

`video_player` gives native HLS on Android TV / Android / iOS via ExoPlayer / AVPlayer and supports custom `httpHeaders`. ClearKey/DASH streams are detected and labelled but not decoded in v0.1; adding `media_kit` (FFmpeg-backed) is the planned upgrade for DASH, DRM and smoother 4-way multiview on desktop.
