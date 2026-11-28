# Live TV tabs + Matches implementation plan

> **For agentic workers:** follow the steps in order; each task ends with its own commit. Use checkbox syntax.

**Goal:** Restructure ZPlay's Live TV page into four in-page tabs — Matches (default), Channels, Portals, Playlists — and add an ESPN-fixtures Matches view, without changing our portal/stream/playback machinery.

**Spec:** `docs/superpowers/specs/2026-11-28-live-tv-restructure-design.md` (approved 2026-11-28).

**Reference implementation:** `C:\Users\Zero\Documents\coding\VyseTV\lib\screens\live_tv\` and `lib\data\live_tv\sports_schedule.dart`. Adapted code carries a short attribution comment (`// Adapted from VyseTV (GPL-3.0, Ayman)`).

## Global constraints

- ZPlay tokens only (`ZplayType`, `context.tokens`, `ZplayRadius`, `ZplaySpacing`, `FocusableCard`'s single ring). No solid-white chips, no amber glow, no white card borders, no new glass layer.
- Four tabs live inside `IptvPage`; the shell, app bar, ambient background and scroll track stay where they are.
- `IptvPortalsModal` stays — `multinutz_channel_sheet.dart` opens it with `initialTab`. Shared management widgets are extracted so the modal and Portals tab use the same code.
- Never run `dart format` over `lib`.
- Run tests with `./flutter/bin/flutter.bat test <paths>` and analyze with `./flutter/bin/flutter.bat analyze <paths>` (from repo root; `flutter` is not on PATH).

---

### Task 1: Tab shell and Channels extraction

**Files:**
- Modify `lib/pages/iptv/iptv_page.dart`
- Create `lib/pages/iptv/iptv_channels_tab.dart`, `lib/pages/iptv/widgets/iptv_tab_strip.dart`
- Test `test/pages/iptv/live_tv_tabs_test.dart` (create)

**Interfaces:**
- `enum LiveTvTab { matches, channels, portals, playlists }`.
- `IptvTabStrip({required LiveTvTab selected, required ValueChanged<LiveTvTab> onSelected, required int portalCount, required int playlistCount})` — one `DpadRail`, four chips with counts, one accent bar under the selected chip, ZPlay tokens, 48dp minimum targets.
- `_IptvPageState` holds a static `_lastTab` (session memory, defaults to `matches`) and an `IndexedStack` of four tab widgets. Placeholder widgets for tabs not yet built in this task; app compiles and runs after each task.
- `IptvChannelsTab` receives what the current page body needs (`_featured`, category map inputs, health, quick channels, callbacks) or owns the body verbatim; the shell keeps the app bar and background.

- [ ] Step 1: Write failing widget tests: default tab is Matches; tapping Channels shows the hero/rails content; tapping Portals and Playlists shows their placeholders; switching back preserves the Channels scroll offset; app-bar Sources button selects Portals.
- [ ] Step 2: Run `test/pages/iptv/live_tv_tabs_test.dart` — expect FAIL.
- [ ] Step 3: Extract the body into `IptvChannelsTab`, add the enum, strip and `IndexedStack`, wire Sources to the Portals tab.
- [ ] Step 4: Run `test/pages/iptv`, `test/dpad`, `flutter analyze` on changed files — expect PASS.
- [ ] Step 5: Commit `feat(iptv): four-tab Live TV shell with Channels preserved`.

### Task 2: ESPN fixtures data layer

**Files:**
- Create `lib/pages/iptv/matches/sports_schedule.dart`, `test/pages/iptv/sports_schedule_test.dart`

**Interfaces:**
- `enum SportKind`, `class League`, `class Team`, `enum MatchState { upcoming, live, finished }`, `class Match` with `channels` resolving broadcaster names to `HardcodedChannel`.
- `SportsSchedule.day(DateTime day, {bool refresh = false})` → `Future<List<Match>>`, 2-minute per-day cache, 15s timeout, parallel league requests, three-day range with single-day fallback, local-day filter and `eventMode` overlap.
- `@visibleForTesting static http.Client client = http.Client()` (same pattern as `TmdbService`) so tests inject a `MockClient`.
- Broadcaster alias table + keyword matching taken from VySeTV, with unknown names becoming search-only channels.

- [ ] Step 1: Write failing unit tests with canned ESPN JSON: live/finished/upcoming parsing, scores hidden when upcoming, range rejected → three fallbacks, local-day filter, UFC/F1 overlap, broadcaster aliases, non-200 → cached error surfaced to caller.
- [ ] Step 2: Run `test/pages/iptv/sports_schedule_test.dart` — expect FAIL.
- [ ] Step 3: Implement the data layer with defensive parsing and the attribution comment.
- [ ] Step 4: Run the test and `flutter analyze` on the file — expect PASS.
- [ ] Step 5: Commit `feat(iptv): ESPN fixtures schedule and broadcaster mapping`.

### Task 3: Matches UI

**Files:**
- Create `lib/pages/iptv/matches/matches_tab.dart`, `match_card.dart`, `match_detail_page.dart`
- Create `test/pages/iptv/matches_tab_test.dart`
- Modify `lib/pages/iptv/iptv_page.dart` (replace Matches placeholder)

**Interfaces:**
- `MatchesTab`: day chips −1…+6, sport chips derived from loaded data, `Live now` shelf then one shelf per league in registry order; designed loading, empty and error (Retry) states.
- `MatchCard`: league mark + status pill, crests + score/kickoff, broadcaster footer; `FocusableCard` ring, hover border only, staggered entry.
- `MatchDetailPage`: back link, big score, date/venue, `Where to watch` channel grid; tapping a channel calls the page's existing `IptvChannelSheet.show` path; ESPN credit footer.
- 60s timer refreshes only while any loaded fixture is live; cancel in `dispose`.

- [ ] Step 1: Write failing widget tests with an injected fake schedule: default day is today; live fixtures appear in `Live now`; sport chip filters shelves; empty state message; error state with Retry; tapping a card opens the detail page; detail channel tap calls the sheet callback.
- [ ] Step 2: Run `test/pages/iptv/matches_tab_test.dart` — expect FAIL.
- [ ] Step 3: Implement the tab, card and detail page; wire into `IptvPage`.
- [ ] Step 4: Run `test/pages/iptv`, `test/dpad`, analyze — expect PASS.
- [ ] Step 5: Commit `feat(iptv): Matches tab with day/sport filters and detail page`.

### Task 4: Portals tab

**Files:**
- Create `lib/pages/iptv/iptv_portals_tab.dart` and shared management widgets under `lib/pages/iptv/widgets/`
- Modify `lib/pages/iptv/iptv_portals_modal.dart` to consume the shared widgets; modify `iptv_page.dart` (replace placeholder)
- Test `test/pages/iptv/portals_tab_test.dart`

**Interfaces:**
- Toolbar: Add portal, source picker, Find portals, Import JSON, Edit (select all / none / delete). Cards: name, URL, expiry, connections, favorite, copy login, tap → `IptvPortalBrowserPage`. Busy/error via status line + toast. No Re-verify button (see spec).
- All actions call existing `IptvController` methods; the modal keeps its `initialTab` API.

- [ ] Step 1: Write failing tests: add-portal dialog calls `addManual`; Edit mode selects/deletes via controller; favorite toggles; copy-login writes the clipboard; card tap opens `IptvPortalBrowserPage`; modal still opens with `initialTab`.
- [ ] Step 2: Run `test/pages/iptv/portals_tab_test.dart` — expect FAIL.
- [ ] Step 3: Extract shared widgets, build the tab, wire into `IptvPage`.
- [ ] Step 4: Run `test/pages/iptv`, `test/dpad`, analyze — expect PASS.
- [ ] Step 5: Commit `feat(iptv): Portals tab with full management`.

### Task 5: Playlists tab

**Files:**
- Create `lib/pages/iptv/iptv_playlists_tab.dart`; modify `iptv_page.dart` (replace placeholder)
- Test `test/pages/iptv/playlists_tab_test.dart`

**Interfaces:**
- Toolbar: Add from URL, Paste M3U, Delete all with confirmation. Cards: name, source/count, delete; tap → `IptvPortalBrowserPage(m3uPlaylist: playlist)`. Designed empty and loading states.

- [ ] Step 1: Write failing tests: URL and paste add call the controller; delete-all requires confirmation; per-card delete works; card tap opens the portal browser with the playlist; empty state message.
- [ ] Step 2: Run `test/pages/iptv/playlists_tab_test.dart` — expect FAIL.
- [ ] Step 3: Implement the tab and wire it in.
- [ ] Step 4: Run `test/pages/iptv`, `test/dpad`, analyze — expect PASS.
- [ ] Step 5: Commit `feat(iptv): Playlists tab with M3U management`.

### Task 6: Verification and cleanup

- [ ] Step 1: Run `flutter analyze` across `lib` and `test` (baseline has known pre-existing infos/warnings; no new ones from this work).
- [ ] Step 2: Run the full test suite once; baseline is green before these tasks.
- [ ] Step 3: Check in a 1280×720 window: Matches cards do not overflow, day/sport chips fit or scroll, D-pad enters on the selected chip and leaves cleanly, no tab paints a second header over the shell chrome.
- [ ] Step 4: Add CHANGELOG and `docs/REDESIGN_DIRECTION.md` lines describing the tab structure and ESPN attribution; commit `docs(iptv): Live TV tabs and Matches notes`.
