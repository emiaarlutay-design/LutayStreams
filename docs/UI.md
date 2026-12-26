# UI design notes

The layout is adapted from the SportzX reference screenshots you supplied,
reinterpreted in the requested **strict black / white** palette. No purple,
blue or other vibrant accents are used; "glow" effects are neutral white-to-grey
gradients only.

## What was matched

| Reference element | LutayStreams implementation |
|---|---|
| Header: app name + refresh / favourite / search | `HomeScreen` AppBar with `refresh`, `favorite_border`, `search_outlined` actions. Refresh invalidates the event provider; favourite toggles a favourites-only feed; search opens the search screen. |
| Dismissible announcement strip | `_AnnouncementBanner` under the AppBar. |
| Circular competition rail | `LeagueCircle` row with real league/competition badges from TheSportsDB (sport icon fallback); `All` plus tapping a badge filters events by competition. |
| `All (n) · Live now (n) · Today's (n) · Upcoming (n)` chips | `HomeStatusFilter` chips with live counts, next to the sport rail. |
| Cards: league badge + name, flags, LIVE glyph, `N Servers`, source avatars | `EventCard` — fixed height, competition badge + name header, two team rows with crests, broadcast glyph on the live row, up to three source avatars and a `N Servers` label. |
| Responsive card grid (2 / 3 / 4 columns) | `_EventGrid` uses `LayoutBuilder` to pick columns by width. |
| Floating pill bottom bar with raised centre button and `Live Events n` badge | `_MobileShell` in `app_shell.dart`; the centre button opens Multiview with a live-count badge. |
| Stream picker: broadcast glyph, "Multiple Streams Available", divider, pill rows with quality badge and chevron, Cancel | `showSourcePicker()` in `source_picker_sheet.dart`. |
| Player: source chips under the title, rewind / play / forward / tune, time labels at both ends | `VideoPlayerScreen` is always fullscreen landscape with immersive system UI; the video fills the screen via `BoxFit.cover` so there are no black side bars. No fullscreen/ZOOM/PiP buttons. Cast / volume / settings sit in the top overlay. |
| TV layout: 3-column card grid | `_EventGrid` 4 columns on wide screens; the TV shell uses a left D-pad rail. |

## Deliberate differences

- **Monochrome only.** The reference's purple/blue gradients became neutral grey gradients and white outlines.
- **No ads or promo codes.** The reference banner advertises a TV code and website; ours states the ad-free policy.
- **No "download" or external-link actions** in the stream picker; selecting a source starts local playback.
- **A real settings screen** for themes and sources instead of a gear icon that opens a web view.

## Focus behaviour

On TV (`PlatformDetector.formFactor == tv`), `InkWell` + `Focus` gives every card
and navigation item a 2.5px white outline and a 1.03× scale on focus. No
swipe-only gestures are used, so Siri Remote and D-pad input work.
