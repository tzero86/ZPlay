# Live TV restructure + Matches design

Date: 2026-11-28
Status: approved design, awaiting implementation plan

## Context

ZPlay's Live TV page (`lib/pages/iptv/iptv_page.dart`, ~1336 lines) is one continuous scroll: a spotlight carousel, a quick-channels rail, and 17 category rails, with portal management behind a modal and search/settings in an overlay app bar. The cloned VySeTV app (`C:\Users\Zero\Documents\coding\VyseTV`) organizes the same job into four tabs — Matches (default), Channels, Portals, Playlists — and reads as calmer and more polished because one decision owns the screen at a time and every state is designed.

The goal is to bring that structure to ZPlay without replacing ZPlay's existing portal, stream, channel, health and playback machinery.

## Goals

- Four in-page tabs: Matches, Channels, Portals, Playlists.
- Matches opens by default and shows today's fixtures from ESPN's public scoreboard API, grouped by day, sport and league, with live scores and a "Where to watch" path into ZPlay's existing channel sheet and player.
- Full portal and playlist management inside the matching tabs.
- ZPlay's design tokens and one focus ring throughout; VySeTV's layout and interaction patterns only.

## Non-goals

- No new player, no new stream resolution, no changes to `IptvController` data storage.
- No retheming of the rest of the app, no liquid-glass changes.
- No port of VySeTV's `iptv` singleton, models or widget tree into ZPlay.
- No hero/carousel/rail changes inside the Channels tab.

## Decisions

| Decision | Choice |
| --- | --- |
| Integration | In-page tab strip inside `IptvPage`; current page body extracted into a Channels widget |
| Portals/Playlists depth | Full management in tabs |
| Visual language | ZPlay tokens, VySeTV patterns |
| Channels tab content | Keep hero, quick channels, category rails, live guide and boxing health exactly as-is |
| Default tab | Matches; last selected tab remembered for the session (static field, like VySeTV `_lastTab`) |
| Tab state | `IndexedStack` keeps each tab's scroll position and loaded async state alive |

## Architecture

```
lib/pages/iptv/
  iptv_page.dart              shell: chip strip + IndexedStack; keeps app bar, background, scroll track
  iptv_channels_tab.dart      current iptv_page body extracted verbatim (hero, quick channels,
                              category rails, live guide, boxing health, quick-channel dialog)
  iptv_portals_tab.dart       portal management view
  iptv_playlists_tab.dart     playlist management view
  matches/
    sports_schedule.dart      ESPN API, league registry, models, 2-minute cache, broadcaster mapping
    matches_tab.dart          day chips, sport chips, league shelves
    match_card.dart           league + status pill, crests, score, broadcaster footer
    match_detail_page.dart    large score + Where to watch channel grid
  widgets/
    iptv_tab_strip.dart       chip strip built from ZplayType / tokens / FocusableCard
    iptv_empty_state.dart     icon, title, body, optional action
    iptv_status_line.dart     spinner/info + message
```

Dependencies: none new. `http` is already a direct dependency; `cached_network_image`, `focusable_card` and design tokens are already used by the page.

`IptvPortalsModal` stays: `multinutz_channel_sheet.dart` opens it with `initialTab`. Shared management UI is extracted into widgets usable by both the modal and the new tabs so the two surfaces cannot drift.

## Tab strip and state

- Four chips with labels `Matches`, `Channels`, `Portals` (with verified count) and `Playlists` (with playlist count), using ZPlay tokens: muted at rest, an accent bar under the selected label, one focus ring, minimum 48dp targets.
- One `DpadRail` around the strip. Switching tabs preserves each tab's scroll position via `IndexedStack`.
- `IndexedStack(index: _tab, children: [...])` so the Channels tab does not reload health/portal snapshots on each switch.
- The app bar's Sources button switches to the Portals tab instead of opening the modal. Search, Multi Streams and Settings keep their current behavior.

## Matches data layer (`sports_schedule.dart`)

- League registry of 15 ESPN paths: `soccer/uefa.champions`, `soccer/eng.1`, `soccer/esp.1`, `soccer/ita.1`, `soccer/ger.1`, `soccer/fra.1`, `soccer/uefa.europa`, `soccer/ksa.1`, `soccer/usa.1`, `basketball/nba`, `football/nfl`, `football/college-football`, `hockey/nhl`, `mma/ufc`, `racing/f1`. Each carries ZPlay `HardcodedChannel` ids for international rights holders; UFC and F1 are `eventMode`.
- Endpoint: `https://site.api.espn.com/apis/site/v2/sports/<path>/scoreboard?dates=<YYYYMMDD>-<YYYYMMDD>` with a 15-second timeout, all leagues fetched in parallel via `Future.wait`. A rejected range falls back to three single-day calls.
- ESPN days are US-centred: request day−1 … day+1 and keep events whose start falls on the selected local day. `eventMode` events overlap ±3 days.
- Cache per day for 2 minutes. A 60-second timer refreshes only while at least one loaded fixture is live. A failed day produces a retryable error state in the UI, never an empty canvas.
- Models: `SportKind`, `League`, `Team`, `Match` with states `upcoming / live / finished`. Parse `status.type.state` (`in` → live, `post` → finished, otherwise upcoming), `type.shortDetail` for the status pill, competitors for teams/scores (scores hidden when upcoming), venue, league logo, and broadcasters from `broadcasts[].names` plus `geoBroadcasts[].media.shortName`.
- Broadcaster names map to `HardcodedChannel` via an alias table then keyword matching, falling back to a search-only channel. Tapping one opens the existing channel sheet; playing it uses the existing player.

## Matches UI

- Day chips −1…+6 labelled Yesterday / Today / Tomorrow / weekday + day number; sport chips derived from the loaded fixtures (All sports plus each present sport).
- Shelves: `Live now` (if any), then one shelf per league in registry order that has fixtures that day. Each shelf uses the same section header treatment as the rest of ZPlay (`SectionHeader` with subtitle where useful).
- Compact card: league mark + status pill, team crests with score or kick-off time, footer listing broadcasters. Cards use `FocusableCard` with the single focus ring and a subtle hover border; no glow, no zoom.
- Tap opens `MatchDetailPage`: back link, league line and status pill, large score with crests, date/venue line, and `Where to watch` — a grid of the resolved channels. Footer credits ESPN fixtures; broadcaster mappings are ZPlay's own.

## Portals tab

Toolbar: Add portal (URL / username / password dialog), source picker, Find portals, Import JSON and Edit mode with select all / none / delete. Cards show name, URL, expiry and connections, with favorite and copy-login actions. Card tap opens `IptvPortalBrowserPage`. Busy/error states use the shared status line and toast. Backed by `IptvController.addManual`, `scrape`, `setScrapeSource`, `importFromJsonString`, `toggleFavoritePortal`, `toggleEditMode`, `selectAllPortals`, `deselectAllPortals`, `deletePortalsByKeys`.

"Re-verify" is omitted in this iteration: `IptvController` has no path that re-verifies only saved portals (`scrape` discovers and verifies new ones), so wiring the button would misrepresent what it does. Find portals already runs verification.

## Playlists tab

Toolbar: Add from URL, Paste M3U, Delete all (with confirmation). Cards show name, source URL or "Pasted playlist", and channel count, with per-card delete. Card tap opens the existing `IptvPortalBrowserPage(m3uPlaylist: playlist)` — no new browser. Backed by `addM3uFromUrl`, `addM3uFromContent`, `deleteM3uPlaylist`, `deleteAllM3uPlaylists`.

## Visual language and states

- ZPlay tokens everywhere: `ZplayType`, `tokens.bg/surface/text*/accent/danger`, `ZplayRadius`, `ZplaySpacing`. No solid-white chips, amber glow or white card borders from VySeTV.
- Designed empty states (icon disc, title, body, optional action) for: no fixtures, no portals, no playlists, no search matches. Designed status lines for scraping/importing/loading. Fixture failures show "Couldn't load fixtures — Retry" scoped to Matches.
- D-pad: strip is one rail with the selected chip as entry target; all interactive targets meet the existing form-factor minimums.

## Testing

- Unit tests for `sports_schedule.dart`: parse a live/finished/upcoming fixture payload, range-to-single-day fallback, local-day filtering, eventMode overlap, broadcaster alias mapping, and error propagation.
- Widget tests: default tab is Matches; switching tabs shows Channels / Portals / Playlists; day and sport filter changes the shelves; empty and error states render their messages and retry action.
- Run `flutter analyze` and the existing IPTV-focused test suite; existing tests must remain green.

## Risks

- Fixtures depend on a third-party public API without a key; ESPN schema changes would break parsing, so parsing is defensive and failures stay local to Matches.
- Fetching 15 leagues on first load is heavier than one request; calls are parallel and cached, and the league list is one registry to shrink if needed.
- `iptv_page.dart` is large; the extraction into `iptv_channels_tab.dart` keeps the shell small, with the current body moved unchanged.
