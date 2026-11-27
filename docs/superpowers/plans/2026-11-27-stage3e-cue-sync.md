# Stage 3e Cue-List Subtitle Sync Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> **Model guidance:** implementers and reviewers use **sonnet** by default. Use **haiku** for Task 3 (docs, memory) and the l10n key additions. No opus. No task is flagged complex.

**Goal:** Add a "Sync to a line" tool to the Subtitles pane. The user picks a subtitle line from a scrollable list of the loaded file's cues (the line on screen now is highlighted and pre-selected) and the subtitles shift so that line lands on the current playback position. Nudge buttons fine-tune afterwards. It is an addition: the existing "Subtitle sync" bar (`sub_sync_bar.dart`) and "Speech text sync" overlay (`text_sync_overlay.dart`) stay untouched.

**Architecture:** Three units. (1) `cue_sync.dart` (`lib/services/player/`) is pure Dart: `sortedCues`, `cueIndexAt`, `nearestCueIndex`, `delayToSyncCue`, `searchCues`, `cueDisplayText`, built on the existing `SubCue` (`lib/services/subtitles/subtitle_parser.dart`, `start`/`end` in seconds, file time). (2) `SubtitleCueSyncPanel` (`lib/widgets/player/subtitle_cue_sync_panel.dart`) is a kit-based body (`player_panel_kit.dart`) with a lazy `ListView.builder`, a search field, nudge buttons and a live-delay readout. (3) `PlayerSubtitleMenu` (hosted) gets a "Sync to a line" `PanelRow` in the Tools group that swaps the pane body to the cue panel (a pane-local sub-view; Back returns to the list and re-focuses the row, so the panel stays open and the video stays visible beside it). `player_screen.dart` passes `cues`, `positionListenable: _positionNotifier`, `delaySec` and `onDelayChanged: _applyLiveDelay`.

**Delay model (the only non-obvious maths).** `_currentCues` hold file-time cues; the shift is a separate `_subtitleDelayMs`, applied as mpv `sub-delay` (positive delays the subtitles). A cue displayed at video time `p` satisfies `start + delay <= p`. To make cue `c` show now: `delay = position - c.start` (VyseTV's `_syncTo`: `_clock - c.start`). It is absolute, not cumulative, so "delay already applied when picking" needs no special case. The list is always shown in file time, the highlight uses `position - delay`, and each row shows its signed difference from now (`c.start + currentDelay - position`) so the user sees what a tap will change. Rounded to 0.1 s like the existing bar, clamped to +/-600 s (confirm the range in `sub_sync_bar.dart` and reuse its constant if there is one).

**Engines and availability (decided).** Cues exist only for external/downloaded subtitles: `_loadSubtitle` fills `_currentCues` from the downloaded file on both engines. Embedded tracks (mpv or Media3) are rendered by the engine and ZPlay never sees their text, so for them the row is hidden, exactly like "Subtitle sync" and "Speech text sync" (`!embeddedSelected`). With no external file loaded or empty cues the row is hidden too. The delay is applied through the existing `_applyLiveDelay`, so engine behaviour is identical to the current sync bar: mpv sets `sub-delay` live; Media3's `_applyLiveDelay` only stores `_subtitleDelayMs` (see its doc comment). This stage adds no engine code and does not change that; if on-device checks show Media3 ignoring the shift, record it as a pre-existing gap, not a 3e task. Embedded-cue extraction (mpv `sub-text` observation, or ffmpeg) is out of scope and recorded in the spec as deferred.

**Tech Stack:** Flutter (`./flutter/bin/flutter`), `SubCue`/`SubtitleParser` (`decodeBytesWithFallback` already handles non-UTF8), panel kit, `Dpad`, `ZplayMotion.of`, `flutter gen-l10n` (`lib/l10n/app_en.arb`, `app_ar.arb`).

**Spec:** `docs/superpowers/specs/2026-11-26-stage3-player-ui-design.md` (goal 5, "3e Cue-list subtitle sync"). Reference: VyseTV `lib/screens/player/subtitle_sync_panel.dart` (GPL-3.0). Builds on 3a to 3d (reports in `.superpowers/sdd/`).

## Global Constraints

- GPL-3.0: `cue_sync.dart` and the panel start with `// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/subtitle_sync_panel.dart (active-cue binary search, sync-to-cue offset, row layout idea)`. Rewritten on ZPlay's kit and `SubCue`; VyseTV's `SyncCue`/`parseCues` are not ported (ZPlay already parses SRT/VTT/ASS).
- Additive only: `SubSyncBar`, `TextSyncOverlay`, `_saveTextSyncedCues`, the `_applyLiveDelay` signature and the existing subtitle row order stay. The new row sits directly under "Subtitle sync" in Tools and is hidden for embedded tracks.
- Pure functions never throw: empty lists and NaN/negative/huge positions return -1 or a clamped value. Cues are assumed start-sorted but the loader is not trusted: `cueIndexAt` and `nearestCueIndex` run only on a list the panel sorted once (stable sort by `start`) in `initState`/`didUpdateWidget`, never per frame.
- Performance: the list is a `ListView.builder` with a fixed `itemExtent` (no per-row measurement); position updates rebuild only when the active index changes; the search filter is debounced (200 ms). 3000+ cues must open in one frame without building more than the visible rows.
- D-pad contract (Stage 1) and `player_remote_keys.dart` untouched. The sub-view adds no new global back handling: Back from the sub-view returns to the subtitle list, then the screen's usual Back closes the panel and `Dpad.giveFocus` returns focus to the controller opener (the `returnFocus`/opener rules from 3b). On entering the sub-view focus lands on the highlighted (or nearest) cue row; Up from the first row reaches the search field, then the Back row. No key-repeat acceleration on the nudge buttons.
- Reduced motion via `ZplayMotion.of(context)`: the follow-scroll jumps instead of animating and the "Synced" confirmation does not fade.
- Every new string through l10n (both `app_en.arb` and `app_ar.arb`); use `EdgeInsetsDirectional` so Arabic lays out RTL. Cue text itself is shown as is (single line, ellipsised). Never run `dart format` over `lib`. Tests: `./flutter/bin/flutter test <path>`. `PlayerScreen` cannot be pumped; the wiring is verified through the pane/panel widget tests and manual TV checks.
- New l10n keys (en): `playerSyncToLine` "Sync to a line", `playerSyncToLineHint` "Pick the line you are hearing right now", `playerSyncToLineSearch` "Search lines", `playerSyncToLineNoCues` "No lines to sync to for this subtitle.", `playerSyncToLineNoMatch` "No lines match", `playerSyncToLineDone` "Synced to the selected line", `playerSyncToLineUndo` "Undo", `playerSyncToLineNow` "Now", `playerSyncNudgeEarlier` "Earlier 0.1 s", `playerSyncNudgeLater` "Later 0.1 s", `playerSyncOffset` "Offset {seconds}" (placeholder `seconds`, String), `playerSyncEmptyLine` "(no text)". Existing hard-coded sync strings are not migrated here.

## Review Focus

The five likeliest real-world failures; the final whole-branch review should check these first.

1. **Very large files (3000+ cues, or a 10k-cue fan-sub).** The list stays lazy with fixed extent; no per-position O(n) scan (binary search only); no whole-list `setState` per position tick (only when the active index changes); search is debounced; sorting happens once per cue-list identity, not per build.
2. **Wrong sync from stale or unsorted data.** The panel sorts a copy once. Text-synced cues (`_saveTextSyncedCues` bakes shifts and resets the delay to 0) arrive as a new list identity and must reset the active index and selection. A delay already applied, a pick after a prior sync, and a pick while paused all use the same absolute formula `position - start`, with the position read at tap time, not at panel open.
3. **Overlapping or duplicate cues, and picking a far cue.** Two cues covering the same time (karaoke or sign layers, ASS duplicates): `cueIndexAt` returns the last-starting cue still covering the time, and the pre-selection falls back to `nearestCueIndex`, so there is always exactly one highlighted row. A pick that changes the delay by more than 60 s (likely the wrong line or a wrong-language file) is still applied but shows the confirmation with Undo, which restores the previous delay; every pick offers Undo.
4. **Odd encodings and empty text.** Non-UTF8 files are already decoded by `SubtitleParser.decodeBytesWithFallback`; the panel must cope with U+FFFD, empty-text cues (sound-only), leftover tags, and 1000-char lines (single-line ellipsis, no overflow at 360x640 and 200% text), plus RTL lines in an LTR UI and the reverse.
5. **Embedded or missing cues.** Embedded tracks, no subtitle loaded, and a subtitle that failed to parse never expose a dead row or a blank panel: the row is hidden; a panel that still receives zero cues shows `playerSyncToLineNoCues` with the Back row focused. The Media3 limitation (delay stored, not applied live) is stated in the verification notes, not hidden.

---

## Task 1: Cue lookup and sync-to-cue computation (pure Dart)

**Files:**
- Create: `lib/services/player/cue_sync.dart`
- Create: `test/services/player/cue_sync_test.dart`

**Interfaces:**
- Consumes: `SubCue` (`start`, `end`, `text`, seconds).
- Produces:
  - `List<SubCue> sortedCues(List<SubCue> cues)`: stable sort by `start`, drops cues with non-finite start or end, returns the same instance when already sorted and clean.
  - `int cueIndexAt(List<SubCue> sorted, double timeSec)`: binary search for the last cue with `start <= t`; if that cue has ended (`t >= end`), step back through at most 8 earlier cues for one still covering `t` (overlap), else -1.
  - `int nearestCueIndex(List<SubCue> sorted, double timeSec)`: the cue whose start is closest to `t` (ties prefer the earlier); -1 for an empty list.
  - `double delayToSyncCue(SubCue cue, double positionSec, {double maxAbsSec = 600})`: `positionSec - cue.start`, rounded to 0.1, clamped to +/-`maxAbsSec`; non-finite input returns 0.
  - `List<int> searchCues(List<SubCue> sorted, String query)`: indices of cues whose text contains the trimmed query, case-insensitive, capped at 500; an empty query returns an empty list (the caller treats an empty query as "no filter").
  - `String cueDisplayText(SubCue cue)`: trims, collapses newlines and whitespace runs to one space, strips U+FFFD and control characters; may return an empty string (the row then shows `playerSyncEmptyLine`).

- [ ] Step 1: Write failing tests: `sortedCues sorts by start and drops non-finite times`, `sortedCues returns the same list when already sorted`, `cueIndexAt finds the cue covering the time`, `cueIndexAt returns -1 in a gap and before the first cue`, `cueIndexAt returns -1 for an empty list`, `cueIndexAt prefers a still-covering earlier cue when cues overlap`, `cueIndexAt over 5000 cues stays fast`, `nearestCueIndex picks the closest start and the earlier on a tie`, `nearestCueIndex returns -1 for an empty list`, `delayToSyncCue is position minus start rounded to a tenth`, `delayToSyncCue is absolute so a prior delay does not change the result`, `delayToSyncCue clamps to the max and returns 0 for NaN`, `searchCues is case-insensitive caps at 500 and returns empty for no match`, `cueDisplayText collapses newlines and strips replacement chars`.
- [ ] Step 2: Run `./flutter/bin/flutter test test/services/player/cue_sync_test.dart` and confirm it fails (file missing).
- [ ] Step 3: Implement the file with the signatures above.
- [ ] Step 4: Re-run (all pass) and `./flutter/bin/flutter analyze lib/services/player/cue_sync.dart`.
- [ ] Step 5: Commit `feat(player): cue lookup and sync-to-cue delay`.

---

## Task 2: SubtitleCueSyncPanel and the Subtitles pane entry

**Files:**
- Create: `lib/widgets/player/subtitle_cue_sync_panel.dart`
- Modify: `lib/widgets/player/player_subtitle_menu.dart` (new "Sync to a line" `PanelRow`, pane-local sub-view, new optional params `cues`, `positionListenable`, `onDelayChanged`; every existing param and callback unchanged)
- Modify: `lib/l10n/app_en.arb`, `lib/l10n/app_ar.arb` (keys in Global Constraints; haiku), then `./flutter/bin/flutter gen-l10n`
- Create: `test/widgets/subtitle_cue_sync_panel_test.dart`
- Modify: `test/widgets/player_subtitles_pane_test.dart` (new tests only)

**Interfaces:**
- Consumes: Task 1 functions, `SubCue`, `ValueListenable<Duration>` (the screen's `_positionNotifier`), kit widgets (`PanelRow`, `PanelCaption`, stepper/button styles), `Dpad.giveFocus`, `ZplayMotion.of`.
- Produces:
  - `SubtitleCueSyncPanel({required List<SubCue> cues, required ValueListenable<Duration> position, required double delaySec, required ValueChanged<double> onDelayChanged, required VoidCallback onBack, FocusNode? backFocusNode})`.
  - Behaviour: Back row, hint, search field (debounced 200 ms; the on-screen keyboard opens only on select, so the field is a plain D-pad stop), the cue list (`ListView.builder`, fixed `itemExtent`; row = start time, text, signed "change if picked" chip), the active row marked `playerSyncToLineNow` and kept in view (follow-scroll until the user scrolls or searches), a nudge row with earlier/later buttons calling `onDelayChanged(delaySec -/+ 0.1)` (rounded, clamped) and an offset readout, and a confirmation line with Undo after a pick (Undo restores the delay from before the pick).
  - Picking a row calls `onDelayChanged(delayToSyncCue(cue, position.value.inMilliseconds / 1000))` using the position at tap time. Playback is not paused.
  - `PlayerSubtitleMenu` new optional params: `List<SubCue> cues = const []`, `ValueListenable<Duration>? positionListenable`, `ValueChanged<double>? onDelayChanged`. The row shows only when `!embeddedSelected`, `cues.isNotEmpty` and both callbacks are non-null; selecting it sets pane state `_syncView`; Back from the sub-view clears it and focuses the row via `Dpad.giveFocus`. Hosted only: the unhosted legacy menu does not show the row.

- [ ] Step 1: Write failing panel tests: `lists cues lazily and builds only the visible rows for 5000 cues`, `highlights the cue at the current position and moves the highlight when the position changes`, `the highlight accounts for the applied delay`, `selecting a row calls onDelayChanged with position minus cue start`, `a pick uses the position at tap time`, `each row chip shows the signed change if picked`, `search filters rows and shows the no-match text`, `an empty cue list shows the no-lines text and focuses Back`, `nudge buttons call onDelayChanged with plus and minus 0.1 rounded`, `a far pick shows the confirmation with Undo and Undo restores the previous delay`, `a new cue list identity resets the highlight and selection`, `overlapping cues highlight exactly one row`, `no overflow at 360x640 with 200 percent text and a 1000-char line`, `reduced motion jumps instead of animating the follow scroll`, `initial focus lands on the active or nearest cue row and Up reaches search then Back`, `Back calls onBack`.
- [ ] Step 2: Write failing pane tests: `Sync to a line row appears under Subtitle sync for an external subtitle with cues`, `Sync to a line row is hidden for an embedded track and when cues are empty`, `selecting Sync to a line swaps the body and Back returns focus to the row`, `existing Sync, Style and Speech sync rows still call their callbacks`.
- [ ] Step 3: Run both test files and confirm they fail.
- [ ] Step 4: Add the l10n keys (en and ar), run `./flutter/bin/flutter gen-l10n`, implement the panel and the pane changes.
- [ ] Step 5: Re-run both files plus `test/widgets/player_menu_overlay_focus_test.dart` (all pass), then `./flutter/bin/flutter analyze` on the touched files.
- [ ] Step 6: Commit `feat(player): sync to a line panel in the subtitles pane`.

---

## Task 3: Wiring, verification, docs, memory

**Files:**
- Modify: `lib/pages/player/player_screen.dart` (pass `cues: _currentCues`, `positionListenable: _positionNotifier`, `onDelayChanged: _applyLiveDelay` where `PlayerSubtitleMenu` is built, next to `onOpenSyncBar`; nothing else)
- Modify: `docs/superpowers/specs/2026-11-26-stage3-player-ui-design.md` (mark 3e done; record "external subtitles only" and the deferred embedded-cue extraction)
- Modify: memory file `zplay-2-port-branch.md` (stage 3e done, whole-branch review next)

- [ ] Step 1: Wire the three arguments in `player_screen.dart`. The screen passes the live `_currentCues` on each build so `_saveTextSyncedCues` swaps reach the panel; no new screen state.
- [ ] Step 2: Run `./flutter/bin/flutter test` (whole suite) and `./flutter/bin/flutter analyze`; both clean, or list only pre-existing failures.
- [ ] Step 3: Manual matrix on the TV (`zplay-tv-deploy-and-test`) or record as not run: external subtitle on mpv (pick a line, subtitles realign, nudge works, the Subtitle sync row shows the new delay), external subtitle on Media3 (record whether the shift takes effect; known `_applyLiveDelay` limitation), embedded track (row hidden), 3000-line subtitle (opens instantly, D-pad Down walk smooth), pick after a prior text sync, pick a far line (Undo works), Arabic locale, remote Back from the sub-view then from the panel returns focus to the controller opener, reduced motion on.
- [ ] Step 4: Update spec and memory entries (haiku).
- [ ] Step 5: Commit `docs: stage 3e cue sync done`.
