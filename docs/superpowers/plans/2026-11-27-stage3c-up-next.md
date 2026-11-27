# Stage 3c Up Next Card with Autoplay Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> **Model guidance:** implementers and reviewers use **sonnet** by default. Use **haiku** for Task 4 (docs, memory) and the l10n key additions. No task is flagged complex.

**Goal:** Near the end of a series episode, show VyseTV's "Up next" card with an edge-trace countdown. With Autoplay on, the next episode starts when the trace completes; Play now and Cancel are D-pad reachable. Autoplay is a Settings switch (default off for existing installs, on for fresh installs).

**Architecture:** Three small units. `UpNextCard` plus `_EdgeTrace` painter (`lib/widgets/player/player_up_next_card.dart`) is pure UI: it takes the next episode, an `auto` flag, a `paused` flag, `onPlay` and `onCancel`, and owns only the countdown controller. `AutoplaySettings` (`lib/services/playback/autoplay_settings.dart`) copies the `QuickPlaySettings` shape. In `player_screen.dart` a pure helper `upNextWindow` (in `lib/services/player/up_next_logic.dart`, so it is unit-testable without a `Player`) decides "show now?" from position, duration, credits start and a per-episode dismissed flag. The screen resolves the next `Video` from `widget.detail.videos` (season then episode order, specials/season 0 excluded unless current), and on Play now / countdown end resolves a source by the path the stall "find another source" search already uses (`_cachedSourcesByEpisode`, `_scrapeSourcesFor`, `BestSourceFinder`) then calls `_playNewSource(source, next)`. If no source is found it opens the Sources tab for that episode through `_onEpisodeChosen`, so the user is never dead-ended.

**Tech Stack:** Flutter (`./flutter/bin/flutter`), `FocusableInkWell` / `FocusableCard` (`lib/dpad`), `PlayerTheme` and `player_glass.dart`, `ZplayMotion` (`lib/services/theme/design_tokens.dart`), `SharedPreferences`, `flutter gen-l10n` (`lib/l10n/app_en.arb`, `app_ar.arb`).

**Spec:** `docs/superpowers/specs/2026-11-26-stage3-player-ui-design.md` (goal 3, "3c Up next"). Builds on Stages 3a and 3b (reports and ledgers in `.superpowers/sdd/2026-11-26-stage3a-player-chrome` and `.superpowers/sdd/2026-11-27-stage3b-player-panel`).

## Global Constraints

- GPL-3.0: the card file starts with `// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_episodes.dart (UpNextCard, _EdgeTrace)` (house style, see `lib/dpad/dpad_host.dart:1`). VyseTV's trigger rule (`_checkUpNext` in `player_page.dart`) is lifted in logic only and credited in `up_next_logic.dart`.
- VyseTV values: countdown `Duration(seconds: 3)`; card appears at the credits segment start when one exists after 50% of the duration, otherwise in the last 4% of the duration clamped to 30..90 seconds; seeking back out of that window hides the card and re-arms it.
- Only series episodes with a next episode (`widget.detail?.videos.isNotEmpty == true` and `_currentEpisode != null`). Never for movies, live streams (`behaviorHints['isLive'] == true` or duration not finite/zero), or the last episode of the list.
- D-pad contract: `lib/widgets/player/player_remote_keys.dart` is not edited. Back steps out one level: with the card showing and focused, Back cancels the card (one level), the next Back hides the chrome as before. Focus returns to where it was (the play key or the control the user was on) after the card goes away.
- Not regressed: stall overlay and recovery, `PlayerSkipButton` (a credits skip button and the card must not overlap; the card wins, as VyseTV hides the credits skip when a next episode exists on TV), the panel and its focus return, the volume HUD, both engines. No engine code is touched.
- The card is outside the chrome fade: it shows with the chrome hidden. It does not steal focus from an open panel or modal; while any is open the countdown pauses (not cancels).
- Motion through `ZplayMotion.of(context, d)`; reduced motion removes the entry animation, and the trace still advances (it is the countdown, not decoration) but without the pulsing glow.
- Every new string goes through l10n (en and ar). Never run `dart format` over `lib`. Tests: `./flutter/bin/flutter test <path>`. `PlayerScreen` cannot be pumped, so wiring is tested by mounting the real card inside a mirrored skeleton and by unit tests on the pure helpers.

## Review Focus

1. **Last episode of a season or series, specials, gaps.** Next must roll to season N+1 episode 1, skip season 0, tolerate missing episode numbers and unaired (future `released`) episodes, and be null on the final episode so no card shows. Task 3 `nextEpisodeAfter` tests.
2. **User scrubs back, pauses or seeks during the countdown.** Seeking out of the window must remove the card and cancel the timer; pausing must freeze the trace and resume where it was; seeking forward past the end must not double-start. The countdown must fire `onPlay` exactly once, and never after dispose. Tasks 1 and 3.
3. **Cancel, then replay the same episode.** Cancel suppresses for that episode only; re-entering the window after a seek back must not re-show it, but opening the same episode again after switching away and back (new `_currentEpisode`) must reset the flag. Task 3 `dismissed flag resets when the episode changes`.
4. **Next episode has no sources, or resolution is slow or races.** Autoplay must never leave a blank player: no source means the Sources tab opens for the next episode with the usual message; a user who picks an episode manually during resolution must win (run counter, as `_findSourceRun`). Tasks 3.
5. **TV Back key and focus.** Back fires twice on some Android TV builds (see commit 48b61a6): cancel must be idempotent and must not also hide the chrome or close the player. Play now must be focused on a remote and must not be focused by touch (a phone tap must not be eaten by autofocus rings). Tasks 1 and 3.

---

### Task 1: UpNextCard widget and edge-trace painter

**Files:**
- Create: `lib/widgets/player/player_up_next_card.dart` (`UpNextCard`, `_EdgeTrace`)
- Modify: `lib/l10n/app_en.arb`, `lib/l10n/app_ar.arb` (`playerUpNextTitle`, `playerUpNextEpisode` with `{season}`/`{episode}` placeholders, `playerUpNextPlayNow`, `playerUpNextCancel`, `playerUpNextStartingIn` with `{seconds}`); regenerate `lib/l10n/generated`
- Test: `test/widgets/player_up_next_card_test.dart`

**Interfaces:**
- Consumes: `Video` (`lib/models` as used by `PlayerEpisodesPanel`), `FocusableInkWell`, `PlayerTheme`, `ZplayMotion`, `FormFactorService` (or the existing remote/touch detection `PlayerSkipButton` uses for autofocus; reuse it, do not invent one).
- Produces: `UpNextCard({Key? key, required Video episode, required bool auto, required bool paused, required VoidCallback onPlay, required VoidCallback onCancel, Duration countdown = const Duration(seconds: 3), bool autofocusPlay = false})`. Shows still (or placeholder), "Up next", `S{n} E{n}` and title, a Play now button and a Cancel button, a seconds-left caption when `auto`. `auto == false`: no trace, no timer, waits. `paused == true` freezes the controller, `false` resumes it. `onPlay` fires exactly once per card instance (timer end or Play now, whichever first).

- [ ] **Step 1: Write failing tests** in `test/widgets/player_up_next_card_test.dart`: `auto card calls onPlay once after the countdown`, `Play now calls onPlay once and the timer end does not call it again`, `Cancel calls onCancel and the countdown never fires after it`, `auto false never fires and paints no trace`, `paused freezes the trace and resuming continues from the same progress`, `disposing mid-countdown fires nothing`, `autofocusPlay puts the ring on Play now and Right moves to Cancel`, `touch mode does not autofocus`, `reduced motion keeps the countdown but skips the entry animation`, `at 360x640 and 200 percent text the card does not overflow`, `in RTL the trace and buttons mirror`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/widgets/player_up_next_card_test.dart`. Expected: FAIL (file not found).
- [ ] **Step 3: Add l10n keys**, run `./flutter/bin/flutter gen-l10n`.
- [ ] **Step 4: Implement** the card and `_EdgeTrace` (rounded-rect path metric trace, lifted in look from VyseTV; `AnimationController` with `addStatusListener` guarded by a fired flag). Run the test file. Expected: PASS.
- [ ] **Step 5: Run the unchanged suites** `./flutter/bin/flutter test test/widgets/player_dock_test.dart test/player_menu_overlay_focus_test.dart`. Expected: PASS.
- [ ] **Step 6: Commit** `feat(player): up next card with edge-trace countdown`.

---

### Task 2: AutoplaySettings and the Settings switch

**Files:**
- Create: `lib/services/playback/autoplay_settings.dart` (`AutoplaySettings`)
- Modify: `lib/main.dart` (add `AutoplaySettings.load()` beside `QuickPlaySettings.load()`, near line 101)
- Modify: `lib/pages/settings/settings_page.dart` (a switch next to the Quick Play one near line 889)
- Modify: `lib/l10n/app_en.arb`, `lib/l10n/app_ar.arb` (`settingsAutoplayNext`, `settingsAutoplayNextHint`); regenerate
- Test: `test/services/autoplay_settings_test.dart`, extend the existing settings page test if one covers the Quick Play row (grep `QuickPlaySettings` under `test/`; otherwise add `test/settings_autoplay_row_test.dart`)

**Interfaces:**
- Consumes: `SharedPreferences`; the `home_intro_seen` first-run signal, exactly as `QuickPlaySettings` does.
- Produces: `abstract final class AutoplaySettings { static final ValueNotifier<bool> enabled; static Future<void> load(); static Future<void> setEnabled(bool v); }`, stored under `autoplayNextEnabled`. Default: stored value if present, else on for a fresh install (no `home_intro_seen`), off for an existing install, written back so it stays stable.

- [ ] **Step 1: Write failing tests**: `fresh install defaults on and writes it back`, `existing install (home_intro_seen true) defaults off`, `a stored false stays false on a fresh-looking install`, `setEnabled persists and notifies`, `the settings row toggles AutoplaySettings.enabled and is reachable by D-pad`.
- [ ] **Step 2: Run** the new files. Expected: FAIL.
- [ ] **Step 3: Implement** the class, wire `load()` in `main.dart`, add the switch row in the same `ValueListenableBuilder` style as the Quick Play row, add l10n keys and run `./flutter/bin/flutter gen-l10n`. Run. Expected: PASS.
- [ ] **Step 4: Run** `./flutter/bin/flutter test test/` filtered to existing settings tests (`grep -l settings_page test`). Expected: PASS.
- [ ] **Step 5: Commit** `feat(settings): autoplay next episode switch`.

---

### Task 3: Trigger logic and player wiring

**Files:**
- Create: `lib/services/player/up_next_logic.dart` (`nextEpisodeAfter`, `upNextWindow`)
- Modify: `lib/pages/player/player_screen.dart` (state fields, position listener, build overlay, next-source resolution, Back handling)
- Test: `test/services/up_next_logic_test.dart`, `test/widgets/player_up_next_wiring_test.dart`

**Interfaces:**
- Consumes: `UpNextCard` (Task 1), `AutoplaySettings.enabled` (Task 2), `widget.detail.videos`, `_currentEpisode`, `_position` / `_duration`, `_segments` (credits, if the screen already holds intro-db segments; if it does not, use the 4% rule alone), `_cachedSourcesByEpisode`, `_scrapeSourcesFor`, `BestSourceFinder`, `_playNewSource`, `_onEpisodeChosen`, `_abandonResumeChain`, `_panel` (`PlayerPanelController`), `_showControls`.
- Produces:
  - `Video? nextEpisodeAfter(List<Video> videos, Video current)`: next by (season, episode) order, ignoring season 0 unless current is in it, skipping entries with no episode number, skipping unreleased; null at the end.
  - `bool upNextWindow({required Duration position, required Duration duration, Duration? creditsStart})`: VyseTV rule from the Global Constraints; false for zero duration.
  - In `PlayerScreen`: `_upNext` (the next `Video` while the card shows), `_upNextDismissedFor` (the episode id the user cancelled), `_nextRun` (int run counter), `_playNext()` and `_cancelUpNext()`.

Wiring rules decided here: the card shows when all hold: series with a next episode, not live, not already dismissed for this episode, `upNextWindow` true, no seek in flight (`_seekTarget == null`-style guard the screen already has), not `_isLoading`, and no stall. `auto` is `AutoplaySettings.enabled.value`; `paused` is true while the player is paused or the panel, style modal, sync bar or text-sync overlay is open or `_isLoading` is true. `_playNext()` bumps `_nextRun`, takes cached sources for the next episode, else scrapes, runs the same selection the stall search uses, and on a source calls `_playNewSource(source, next)`; on none, or if `_nextRun` changed while waiting, it falls back to `_onEpisodeChosen(next)` only when the run is still current. A manual episode pick, `_playNewSource`, or Back-cancel bumps `_nextRun`. `_cancelUpNext()` is idempotent, sets `_upNextDismissedFor`, hides the card, and returns focus to the control that held it before the card took it (play key fallback). `_currentEpisode` changing clears `_upNext` and the dismissed id. Leaving the window (seek back) hides the card but keeps the dismissed id. Natural end with Autoplay off and no card interaction does what it does today (nothing new). The credits skip button is suppressed while the card shows. Back with the card focused calls `_cancelUpNext()` and consumes the key.

- [ ] **Step 1: Write failing logic tests** in `test/services/up_next_logic_test.dart`: `nextEpisodeAfter returns the following episode in the same season`, `nextEpisodeAfter rolls to the next season at a season end`, `nextEpisodeAfter skips season 0 specials`, `nextEpisodeAfter is null on the final episode`, `nextEpisodeAfter skips unreleased and numberless entries`, `nextEpisodeAfter copes with unsorted input`, `upNextWindow uses the last 4 percent clamped to 30 and 90 seconds`, `upNextWindow uses credits start when it is after half the runtime`, `upNextWindow ignores a credits start before half`, `upNextWindow is false for a zero duration`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/services/up_next_logic_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** `up_next_logic.dart`. Run. Expected: PASS.
- [ ] **Step 4: Write failing wiring tests** in `test/widgets/player_up_next_wiring_test.dart` (real `UpNextCard` in a mirrored skeleton with a fake resolver standing in for the three screen methods): `autoplay on plays the next episode when the trace ends`, `autoplay off waits and Play now plays`, `Cancel hides the card and does not play`, `Back on the card cancels once even if delivered twice`, `Back with the card cancelled hides the chrome next`, `no sources falls back to the Sources tab for the next episode`, `a manual episode pick during resolution wins over the autoplay`, `a late resolution after cancel does nothing`, `focus returns to the opener after Cancel`.
- [ ] **Step 5: Implement the wiring** in `player_screen.dart` per the rules above. Keep new members grouped under one comment block; do not touch `player_remote_keys.dart`. Run the new tests. Expected: PASS.
- [ ] **Step 6: Run the regression set** `./flutter/bin/flutter test test/player_menu_overlay_focus_test.dart test/widgets/player_dock_test.dart test/widgets/player_top_strip_test.dart test/widgets/player_panel_test.dart` plus any `player_remote_keys` tests (`grep -l player_remote_keys test`). Expected: PASS.
- [ ] **Step 7: Commit** `feat(player): up next trigger and autoplay of the next episode`.

---

### Task 4: Verification, docs and memory

**Files:**
- Modify: `docs/superpowers/specs/2026-11-26-stage3-player-ui-design.md` (mark 3c done only if the spec carries status markers; otherwise skip)
- Create: `.superpowers/sdd/2026-11-27-stage3c-up-next/report.md` and append to the ledger `progress.md` there (follow the 3b layout)
- Modify: `C:\Users\Zero\.claude\projects\C--Users-Zero-Documents-coding-PlayTorrioZero\memory\zplay-2-port-branch.md` and its line in `MEMORY.md` (stage 3c done; stage 3d or remaining items pending)

- [ ] **Step 1: Run** `./flutter/bin/flutter analyze` and `./flutter/bin/flutter test`. Expected: no new analyzer issues, all tests PASS.
- [ ] **Step 2: Build** `./flutter/bin/flutter build apk --release` (per the `zplay-tv-deploy-and-test` skill) and, if the TV is reachable over ADB, step through on real D-pad: autoplay on at the end of an episode (card appears, Play now has the ring, Right to Cancel, Enter cancels, Back cancels, countdown plays the next episode), last episode of a series (no card), a movie (no card), seek back during countdown, pause during countdown. Record results and any unverified item in the report.
- [ ] **Step 3: Write the report and ledger entry, update the memory file** (haiku).
- [ ] **Step 4: Commit** `docs: stage 3c up next report`. Per the standing preference, do not run the whole-branch review here; it is deferred to the end of the v2 build.
