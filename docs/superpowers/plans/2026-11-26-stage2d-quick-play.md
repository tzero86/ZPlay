# Stage 2d Quick Play Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Play on the hero (and on a movie's details page) can go straight to the best source and start the player, with the full sources list one press away and as the automatic fallback.

**Architecture:** Ranking, health tiers and "ranked remainder as alternatives" already live in `WatchScreen` (`lib/pages/player/watch_screen.dart`: `_loadStreams`, ranked list ~L679-760, `_playSourceAt(sources, index)`, `_alternativesAfter`). Quick play is a mode of `WatchScreen`, not a new pipeline: it loads streams exactly as today, shows a quiet "Finding the best source" overlay with a Choose-source action, walks the ranked list with `BestSourceFinder.find` (`lib/services/stream/best_source_finder.dart`) and opens the winner through `_playSourceAt`. If nothing qualifies, the overlay dismisses and the normal list is already there. A persisted setting gates the callers.

**Tech Stack:** Flutter; `ValueNotifier` + SharedPreferences settings pattern (`lib/services/home/home_page_settings.dart`).

**Spec:** `docs/superpowers/specs/2026-11-25-stage2-vyse-look-design.md` (goal 4).

## Global Constraints

- Setting named "Quick play": **default off for existing installs, on for new ones**. Persisted key `quickPlayEnabled`. For "new install" use the app's existing first-run signal (onboarding/welcome-complete flag or equivalent); if no reliable signal exists, default off and say so in the report.
- The sources list stays one button away: the overlay always offers "Choose source", and Back during the search leaves the list showing (cancels the search, does not pop the page).
- Series: quick play applies to movies only in this stage; series Play keeps today's path (details page / episode choice).
- Collections, external-URL sources (`externalUrl` set) and `stremio:` links are never auto-opened.
- Stage 1 TV D-pad contract untouched: the overlay's Choose-source button must be focusable and autofocused on remote devices; Back works.
- Never run `dart format` over `lib`. No telemetry, no network calls beyond what the sources list already makes.

## Review Focus

- Zero sources found / all probes fail: list is shown with a message, no spinner forever, no auto-open of a dead source.
- User presses Back or Choose source mid-search: no player opens later (late result must be discarded).
- Returning from the player: the user lands on the sources list (not on a fresh search that re-launches the player).
- Quick play on, hero title is a series/collection: behaves exactly as before.
- Debrid vs torrent: a torrent-only result when HTTP candidates all failed follows `BestSourceFinder`'s existing rule (torrent last).

---

### Task 1: Quick play setting

**Files:**
- Create: `lib/services/playback/quick_play_settings.dart`
- Modify: the Settings page that already holds playback/home toggles (find with `grep -rn "heroAutoRotate" lib/pages/settings`; put the switch beside playback-related options, or in `home_ui_settings_page.dart` if no playback page exists), `lib/main.dart` (load at startup the same way `HomePageSettings` loads)
- Test: `test/services/playback/quick_play_settings_test.dart`

**Interfaces:**
- Produces: `abstract final class QuickPlaySettings { static final ValueNotifier<bool> enabled; static Future<void> load(); static Future<void> setEnabled(bool v); }`. `load()` reads `quickPlayEnabled`; when the key is absent, writes and returns the default (true for a fresh install per the first-run signal, else false).

- [ ] **Step 1: Write failing tests** with mocked SharedPreferences: `absent key on a fresh install defaults to true`; `absent key on an existing install defaults to false` (arrange the first-run signal accordingly); `setEnabled persists and notifies`; `an explicit stored false stays false on a fresh-looking install`.
- [ ] **Step 2:** `./flutter/bin/flutter test test/services/playback/quick_play_settings_test.dart` — expect FAIL.
- [ ] **Step 3:** Implement; add the switch row (title "Quick play", subtitle "Play starts the best source right away. You can still choose a source."), reusing the neighbouring toggle widget so it is D-pad reachable.
- [ ] **Step 4:** Run the test file and the settings page tests (`test/pages/settings`) — expect PASS.
- [ ] **Step 5:** Commit `feat(playback): quick play setting`.

### Task 2: Quick play mode in WatchScreen

**Files:**
- Modify: `lib/pages/player/watch_screen.dart`
- Test: `test/pages/player/watch_screen_quick_play_test.dart` (create; reuse the harness of the existing watch screen tests and `WatchScreen.debugPlayerBuilderForTesting`)

**Interfaces:**
- Consumes: `BestSourceFinder.prepare/find`, `_playSourceAt`, the ranked visible list the screen already computes.
- Produces: `WatchScreen({..., bool quickPlay = false})`. While searching the screen shows an overlay (title, "Finding the best source…", `Testing n of m…` from `onProgress`, a "Choose source" button). `debugBestSourceProbeForTesting` (`@visibleForTesting`, `Future<bool> Function(StreamSource)?`) is passed as `probe:` so tests need no network.

- [ ] **Step 1: Write failing tests**: `quick play opens the first live source in rank order` (three HTTP sources, probe fails the first, passes the second → builder receives the second, with the rest as alternatives); `no live source dismisses the overlay and leaves the list`; `Choose source cancels the search and a late probe result opens nothing`; `Back during the search shows the list and does not pop the page`; `externalUrl sources are never auto-opened`; `returning from the player shows the list and does not search again`; `quickPlay false never searches`.
- [ ] **Step 2:** Run it — expect FAIL.
- [ ] **Step 3:** Start the search after the first batch of sources lands and again when `_loadStreams` completes (single run guarded by a run counter, like `_findSourceRun` in `player_screen.dart`); search at most once per screen instance; discard results when the run counter moved or the screen is unmounted.
- [ ] **Step 4:** Run the new file, `test/pages/player`, `test/dpad`, `test/shell` — expect PASS.
- [ ] **Step 5:** Commit `feat(playback): quick play mode on the sources screen`.

### Task 3: Hero and details Play use quick play

**Files:**
- Modify: `lib/widgets/home/hero_banner.dart` (`_openDetails` call for Play only; More Info still opens details), `lib/pages/details/details_page.dart` (`_handlePlayAction`)
- Test: `test/widgets/home/hero_banner_test.dart`, `test/pages/details/` (existing details play test file or a new one)

**Interfaces:**
- Consumes: `QuickPlaySettings.enabled`, `WatchScreen(quickPlay: true)`.
- Behaviour: hero Play with quick play on, a movie (type `movie`, not a collection) and `detail != null` pushes `WatchScreen(detail, type, quickPlay: true)` through `CinematicSlideRoute`; otherwise it opens details as today. Details Play passes `quickPlay: QuickPlaySettings.enabled.value && !_isSeries && !_isCollection`.

- [ ] **Step 1: Write failing tests**: `hero Play with quick play on pushes WatchScreen(quickPlay) for a movie`; `hero Play for a series opens DetailsPage`; `hero Play before the detail has loaded opens DetailsPage`; `quick play off keeps today's path`; `More Info always opens details`; `details Play passes quickPlay only for movies`.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement per Behaviour.
- [ ] **Step 4:** Run `test/widgets/home`, `test/pages/details`, `test/dpad`, `test/shell` — expect PASS.
- [ ] **Step 5:** Commit `feat(hero): Play goes straight to the best source`; add CHANGELOG + `docs/REDESIGN_DIRECTION.md` lines in the same commit.
