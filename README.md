# LutayStreams

A live sports streaming app built for big screens—featuring multiview playback, automatic source failover, match highlights, and an integrated Fantasy Premier League (FPL) mini-league tracker.

<p align="center">
<img width="1208" height="1208" alt="IMG_0795" 
src="https://github.com/user-attachments/assets/d764ea1e-aa04-495e-b237-2393bd237883" alt=“LutayStreamsLOGO” size=“33%” />

---

## Preview

<p align="center">
  <img src="https://github.com/user-attachments/assets/d67e9f52-3c87-4cdb-ab1a-da9471fb50f2" alt="LutayStreams Screenshot 1" width="31%" />
  <img src="https://github.com/user-attachments/assets/5c003ff0-d47d-4393-986b-5415313556f5" alt="LutayStreams Screenshot 2" width="31%" />
  <img src="https://github.com/user-attachments/assets/b920eb9b-0909-4cb7-8b77-71c3fca54e1e" alt="LutayStreams Screenshot 3" width="31%" />
</p>

<p align="center">
  <img src="https://github.com/user-attachments/assets/b2788b17-9b1e-4b97-ad95-fc5956d81bdc" alt="LutayStreams Landscape Preview" width="96%" />
</p>

---

## Key Features

- **TV-First Interface:** Clean, text-free branding and focus states designed for couch viewing and remote navigation.
- **Multiview Playback:** Watch multiple live matches simultaneously with tile switching and focused audio control.
- **Multi-Source API Failover:** Powered by a configurable source list (`Sports-App-Apis`) so dead feeds swap cleanly without breaking the player.
- **Match Highlights:** Quick access to highlights alongside live fixtures.
- **FPL Mini-League Tracker:** Track live standings, points, and matchday movement without leaving the app.
- **All Device Support:** Avaliable on iOS, Android, and soon to be TVOS.

---

## Stream Sources & Architecture

After Streamed.pk shut down, LutayStreams switched to a centralized, swappable endpoint configuration maintained in [Sport App APIs](https://github.com/emiaarlutay-design/Sports-App-Apis)

Each upstream response is mapped into a single internal match/stream format so the player, multiview grid, and highlights stay decoupled from individual providers.

---

## Tech Stack

- **Frontend / Player:** _(fill in: e.g., React, Android TV / Kotlin, Electron, etc.)_
- **Data / APIs:** [‘Sports-App-Apis`](https://github.com/emiaarlutay-design/Sports-App-Apis) + FPL & [TheSportsDB](https://www.thesportsdb.com/) endpoints
- **Styling / UI:** Flutter
---

