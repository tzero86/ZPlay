# Stage 3a Player Chrome and Scrub Rail Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give ZPlay's player VyseTV's chrome: a custom-painted, chapter-aware scrub rail with a caption line and a hover/drag bubble, a minimal bottom dock, a lighter top "now playing" strip, and auto-hide on `ZplayMotion`, without losing any control, callback, focus stop or engine path the player has today.

**Architecture:** This is a restyle in place. The three public widgets keep their class names, files and constructor parameters (`PlayerSeekBar`, `PlayerTransport`, `PlayerTopBar`), because the D-pad and a11y suites find them by type, by tooltip and by focus node. Only new, optional parameters are added. The look is lifted from VyseTV `lib/screens/player/player_chrome.dart` (`_RailPainter`, `_RailBubble`, `RailCaption`, `PlayKey`, `_Capsule`, `_Tool`). Its data shapes are translated onto ZPlay's (`MediaSkipSegment` for marks, `ValueListenable<Duration?>` for buffered, `PlayerIconButton` for tools). The fade wrapper is VyseTV's `_fade` (quick to appear, slower to go), built on `ZplayMotion`. `player_screen.dart` changes only at its two chrome call sites, the hide timer and the skip-button offset.

**Tech Stack:** Flutter (`./flutter/bin/flutter`), `CustomPainter`, `ZplayMotion` / `SurfaceBudget` (`lib/services/theme/design_tokens.dart`, `lib/services/layout/surface_budget.dart`), the root D-pad layer (`lib/dpad`, `FocusableWrapper`, `FocusableCard`), `flutter gen-l10n` (`lib/l10n/app_en.arb`, `app_ar.arb`).

**Spec:** `docs/superpowers/specs/2026-11-26-stage3-player-ui-design.md` (goal 1, "3a Chrome and scrub rail"; constraints section).

## Global Constraints

- GPL-3.0: every file holding code lifted from VyseTV starts with `// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_chrome.dart` (the house style, see `lib/dpad/dpad_host.dart:1`).
- The public names `PlayerSeekBar`, `PlayerTransport`, `PlayerTopBar`, `PlayerVolumeControl`, `PlayerIconButton`, `FocusableInkWell` and every existing constructor parameter stay as they are. New parameters are optional, with defaults that reproduce today's behaviour.
- Tooltips and icons the tests key on stay exactly the same: `Seek -10s`, `Seek +10s`, `Mute`, `Episodes`, `Aspect Ratio (C)`, `Playback Speed`, `Audio Tracks`, `Subtitles`, `Subtitle Sync`, `Fullscreen (F)`, `Back`, the `Episodes`/`Sources` pill labels, `Icons.pause_rounded`/`play_arrow_rounded`, `Icons.subtitles_rounded`.
- The play key remains a `FocusableCard` whose `focusNode` is `entryFocusNode`, with today's autofocus rule (`focusNode != null && FormFactorService.hasRemoteInput`).
- D-pad contract: `lib/widgets/player/player_remote_keys.dart` is not edited. The left-to-right order of the dock and the "Up from play is the rail, Up from the rail is the top strip's Sources pill" geometry are preserved.
- Not regressed: stall overlay (`PlayerLoadingOverlay`), subtitle style modal, `PlayerSkipButton`, volume HUD, both engines (Media3 for http; mpv/media_kit for torrents, live and forced-mpv). 3a touches no engine code.
- Chapters: `List<PlayerChapter> chapters = const []` everywhere in 3a. Nothing in ZPlay provides chapters yet (verified: no `chapter` in `lib/services/player`, `player_screen.dart` or the Kotlin bridge). 3d feeds them, and the rail must look and behave correctly with none.
- Motion: every duration passes through `ZplayMotion.of(context, d)`. Show takes `ZplayMotion.fast` (120 ms) and hide takes `ZplayMotion.slow` (320 ms). The rail's grow takes 140 ms. Under reduced motion each collapses to zero and the state change still happens.
- The media timeline is not mirrored in RTL (Material bidi guidance for playback progress). Text and the top strip mirror.
- Never run `dart format` over `lib`. Tests run with `./flutter/bin/flutter test <path>`.

## Review Focus

1. **Scrub or step while the stream is buffering.** After a drag or tap commit, the thumb must hold the target until the engine reports a position within 1.5 s of it (or 3 s pass), not snap back. Three Right presses on a stream that has not moved yet must seek to +30 s, not to +10 s three times. Covered by Task 1 tests `the thumb holds a committed target until the position arrives` and `repeated arrows accumulate while the position lags`.
2. **Zero or unknown duration (live IPTV, a stream before metadata).** No NaN or infinite paint, no bubble, no thumb. Tap, drag and arrows do nothing. The caption shows the position only (no total, remaining or "ends"). Task 1 test `a zero-duration rail is inert and paints without error`.
3. **Very long title or episode name.** The title and episode lines ellipsize to one line each. The right-hand actions are never pushed off screen, at 960x540 and 360x640, and at 200% text scale for the dock. Task 3 test `a 200-character title ellipsizes and the actions stay on screen`; the existing 200% transport test stays green.
4. **RTL (Arabic ships in `app_ar.arb`).** The rail still runs left to right: a tap at 25% from the left edge seeks to 25%, and Right still seeks forward. The top strip mirrors, with Back at the right edge. Task 1 test `in RTL the rail still runs left to right`; Task 3 test `in RTL the back button sits at the right edge`.
5. **4K surface repaint cost.** While the chrome is hidden, a position tick must schedule no frame for the rail or its caption. While it is shown, a tick repaints only the rail's `RepaintBoundary`, and `shouldRepaint` compares fields instead of returning `true`. Task 1 test `a rail that is not ticking schedules no frame on a position tick`; Task 4 wires `ticking` to chrome visibility.

---

### Task 1: PlayerChapter and the painted rail inside PlayerSeekBar

**Files:**
- Create: `lib/models/player/player_chapter.dart`
- Modify: `lib/widgets/player/player_seek_bar.dart` (whole build; keep `_stepBy`, `_clamp`, `_formatDuration`, focus node, `Semantics` block)
- Modify: `lib/l10n/app_en.arb`, `lib/l10n/app_ar.arb` (+ regenerate `lib/l10n/generated`)
- Test: `test/models/player_chapter_test.dart`, `test/widgets/player_seek_bar_rail_test.dart`

**Interfaces:**
- Consumes: `MediaSkipSegment` (`lib/models/player/skip_segment_model.dart`), `FocusableWrapper`, `FocusableCard`, `PlayerTheme`, `ZplayMotion`.
- Produces:
  - `@immutable class PlayerChapter { const PlayerChapter(this.start, this.title); final Duration start; final String title; }` with value `==`/`hashCode`.
  - `PlayerChapter? chapterAt(List<PlayerChapter> chapters, Duration at)`: the last chapter whose `start <= at`, with `chapters` assumed sorted. Returns null for an empty list or when `at` is before the first chapter.
  - `PlayerSeekBar` gains `this.chapters = const <PlayerChapter>[]`, `this.ticking = true` and `this.playbackRate = 1.0`. All existing parameters are unchanged.
  - l10n key `playerEndsAt`: `"ends {time}"` (ar: `"ينتهي {time}"`), placeholder `time` of type String.

Layout decided here: a caption row sits above a full-width rail (VyseTV `RailCaption` over `PlayerRail`). The caption's start side shows the chapter title at the playhead, or at the drag preview while dragging (Expanded, one line, ellipsis); hover does not change the caption, the bubble shows the hovered chapter. Its end side shows the position `Text`, then the existing total/remaining toggle, then `· ends {time}`. The "ends" part is dropped below 680 dp width and when `duration <= 0`, and its time is `TimeOfDay.fromDateTime(now + remaining / playbackRate).format(context)`. The toggle keeps its tap behaviour but is **not a focus stop** any more (`FocusableCard` → a pointer-only `GestureDetector`). Above the rail it would otherwise be the nearest target for Up and would steal the step to the top strip. The rail's hit box stays 36 dp tall. The painted track is 4 dp, grows to 7 dp on hover, drag or D-pad focus, and draws the thumb (white 5.5 dp disc with an accent halo of 8.5 dp at alpha .28) only while grown. Colours are ZPlay tokens: base `textPrimary` at alpha .22, buffered at .35, played as a gradient from `PlayerTheme.accent` to `tokens.accentHover`, skip segments as today (credits `tokens.success`, others `tokens.warning`, both at alpha .6). The bubble (VyseTV `_RailBubble`: time, plus the chapter title when there is one, on `tokens.surfaceOverlay` at .94 with a `PlayerTheme.edge` border) shows on pointer **hover or drag only**, never on D-pad focus. On a remote the caption already shows the time, and the existing test pins `find.text('0:10')` to a single widget.

- [ ] **Step 1: Write the failing model tests** in `test/models/player_chapter_test.dart`:
  - `chapterAt returns null for no chapters and before the first`: `chapterAt([], 5s) == null`; `chapterAt([PlayerChapter(10s,'A')], 5s) == null`.
  - `chapterAt returns the chapter whose start is the last at or before the time`: chapters A@0, B@60s, C@120s → `chapterAt(..., 60s).title == 'B'`, `chapterAt(..., 119s).title == 'B'`, `chapterAt(..., 3h).title == 'C'`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/models/player_chapter_test.dart`. Expected: FAIL (file not found).
- [ ] **Step 3: Implement** `lib/models/player/player_chapter.dart` (class and `chapterAt`, with the attribution header).
- [ ] **Step 4: Run** the same command. Expected: PASS.
- [ ] **Step 5: Write the failing rail tests** in `test/widgets/player_seek_bar_rail_test.dart`. Host each bar in `MaterialApp` + `Scaffold` at 960 dp width, with l10n delegates as `a11y_semantics_test.dart`'s `_host` does.
  - `the caption shows the chapter at the playhead`: position 70 s, chapters A@0 and B@60s → `find.text('B')` findsOneWidget. With no chapters, no chapter text and no exception.
  - `the caption shows when it ends`: duration 45 min, position 15 min → one `Text` starting with `ends ` (via `find.textContaining('ends ')`). At 600 dp width → findsNothing.
  - `hovering shows the bubble with time and chapter, leaving hides it`: position 0, chapter `Middle`@4min only. A mouse gesture `addPointer` + `moveTo` at 50% of a 10-minute bar → `find.text('5:00')` and `find.text('Middle')` each findsOneWidget (the bubble's; the caption shows the playhead's chapter, which is none). After `moveTo` off the bar both are gone.
  - `dragging previews without seeking and commits once on release`: drag from 10% to 60% → `seeks` is empty during the drag and `[Duration(minutes: 6)]` after release. `onScrubbingChanged` reports `[true, false]`.
  - `the thumb holds a committed target until the position arrives`: tap at 50% of 10 min while the position stays 1:00 → after the commit, the semantics value reads `5:00 of 10:00`. After setting the position to 4:59 it reads `4:59 of 10:00` (target released, playhead followed). In a fresh tap with the position held at 1:00, after `tester.pump(Duration(seconds: 3))` with the position still at 1:00 it reads `1:00 of 10:00`.
  - `repeated arrows accumulate while the position lags`: focus the bar (`FocusManager` + `requestFocus` on its node via `find.byType(FocusableWrapper)`), position fixed at 1:00, press Right three times → `seeks.last == Duration(minutes: 1, seconds: 30)`. Then the position jumps to 1:30 and Left → `seeks.last == 1:20`.
  - `a zero-duration rail is inert and paints without error`: duration zero, position 42 s → tap, drag and Right produce no seeks, `tester.takeException()` is null, `find.text('0:42')` findsOneWidget, and `find.textContaining('ends ')` findsNothing.
  - `in RTL the rail still runs left to right`: wrap in `Directionality(textDirection: TextDirection.rtl)`, tap at 25% from the rail's left edge (`tester.getRect` of the 36 dp hit box) → seek to 2:30 of 10:00. Focused Right → a forward seek.
  - `a rail that is not ticking schedules no frame on a position tick`: `ticking: false`, pump, then `position.value += 1s` → `tester.binding.hasScheduledFrame` is false. With `ticking: true` the same change → true.
  - `the rail grows under D-pad focus and shrinks when focus leaves`: in remote mode (`enterRemoteMode` from `test/dpad/support/focus_probe.dart`), with the bar focused and 140 ms pumped, the painter's `grow` reads 1 (expose `@visibleForTesting double get debugGrow` on the state). After unfocusing it reads 0. Under `MediaQuery(disableAnimations: true)` it reaches 1 after a single pump.
- [ ] **Step 6: Run** `./flutter/bin/flutter test test/widgets/player_seek_bar_rail_test.dart`. Expected: FAIL (no `chapters`/`ticking` parameters).
- [ ] **Step 7: Implement** in `player_seek_bar.dart`:
  - `class _RailPainter extends CustomPainter` with fields `position`, `buffered` (listenables), `int totalMs`, `Animation<double> grow`, `List<PlayerChapter> chapters`, `List<MediaSkipSegment> segments`, `double? heldFraction` (drag or pending target), and the colours. `super(repaint:)` merges `grow` with `position` and `buffered` only when `ticking`. `shouldRepaint` compares every field. Port the VyseTV algorithm for cutting the bar:
    ```
    points = {x(c.start) for chapters if chapters.length <= 60} ∪ {x(seg.start), x(seg.end ?? total) for segments}
             filtered to 0 < v < width, sorted
    cuts   = points, dropping any within 4 dp of the previous kept cut
    bar    = rounded rects from 0..width, split at each cut with a 3 dp gap; clip to it, then paint base, buffered, segments, played
    when totalMs <= 0 paint the base bar only
    ```
  - The rail area sits under `Directionality(textDirection: TextDirection.ltr)`, with the caption outside it. The `CustomPaint` is wrapped in a `RepaintBoundary`.
  - `_pendingTarget` (a `Duration?`) is set on every commit and on every arrow step. It is cleared when `|position - target| <= 1.5 s` (checked in a position listener) or by a 3 s `Timer`, which is cancelled in `dispose`. Arrow steps start from `_pendingTarget ?? position`. Semantics increase/decrease keep stepping from the shown position, because `a11y_semantics_test` pins that. `displayPosition` reads `_scrubFraction`, then `_pendingTarget`, then `position`.
  - While `ticking` is false, the caption and rail read a snapshot taken when ticking stopped, and do not subscribe to the listenables.
  - When `duration <= 0`, every input handler returns before seeking; the arrow keys still return `handled`, as today.
- [ ] **Step 8: Run** the new tests. Expected: PASS.
- [ ] **Step 9: Add the l10n key, regenerate and run the existing suites.** Add `playerEndsAt` to both arb files, run `./flutter/bin/flutter gen-l10n`, then `./flutter/bin/flutter test test/widgets/a11y_semantics_test.dart test/player_transport_focus_test.dart test/player_menu_overlay_focus_test.dart`. Expected: all PASS unchanged. These pin the slider semantics (`12:34 of 45:00`, ±10 s), `Up from play → Seek`, the ring on the rail only while focused, `find.text('0:00')`/`'0:10'` findsOneWidget, and Up from the rail → `Sources`.
- [ ] **Step 10: Commit**
  ```bash
  git add lib/models/player/player_chapter.dart lib/widgets/player/player_seek_bar.dart lib/l10n test/models/player_chapter_test.dart test/widgets/player_seek_bar_rail_test.dart
  git commit -m "feat(player): painted, chapter-aware scrub rail with caption and bubble"
  ```

D-pad/TV reachability: `player_transport_focus_test.dart` (`the timeline takes left and right and the position moves`, `the timeline and the volume track show where the remote is`, `the top bar is reachable from the transport on a television`) passes unchanged. The emulator check is in Task 5.

---

### Task 2: The bottom dock (PlayerTransport restyle)

**Files:**
- Modify: `lib/widgets/player/player_transport.dart` (build, `_PlayerPlayPauseButton` → `_PlayKey`, new `_ToolCapsule`)
- Test: `test/widgets/player_dock_test.dart`

**Interfaces:**
- Consumes: `PlayerSeekBar(chapters:, ticking:, playbackRate:)` and `PlayerChapter` from Task 1; `PlayerIconButton`, `PlayerVolumeControl`, `FocusableCard`.
- Produces:
  - `PlayerTransport` gains `this.chapters = const <PlayerChapter>[]` and `this.ticking = true`, passed straight to `PlayerSeekBar` together with `playbackRate`.
  - `static double PlayerTransport.reservedHeight({required bool compact})`: the height the dock occupies above the bottom safe inset. The screen uses it for the skip button in Task 4.

Layout decided here: the left-to-right order stays exactly what it is today, because the D-pad sweep tests walk it rightwards from the play key. The order is Play key, `Seek -10s`, `Seek +10s`, then volume (full `PlayerVolumeControl` at 680 dp and above, the mute `PlayerIconButton` below that). Next comes the optional prev/next-episode group. The tools follow in one `_ToolCapsule` aligned to the end: Episodes, Aspect, Speed, Audio, Subtitles, Subtitle Sync, Fullscreen (desktop or TV), each gated as today. VyseTV's centred transport with volume at the far left is **not** adopted; it would put Mute/Volume out of reach to the right of Play. `_PlayKey` follows VyseTV's `PlayKey`: a filled rounded square (54 dp, or 46 compact, radius 17), `tokens.textPrimary` fill, a `tokens.bg` icon of size 32 (28 compact) swapped by `AnimatedSwitcher` (130 ms through `ZplayMotion.of`), and a scale of 1.05 when highlighted. It does not use `LiquidGlassLens`. The ±10 s buttons are `PlayerIconButton` at size 46, icon 29, transparent background. `_ToolCapsule` uses VyseTV `_Capsule`: padding 3, radius 14, fill `textPrimary` at alpha .12, border at .08. Inside it the tools are `PlayerIconButton` at size 40, icon 22, transparent background. The bottom gradient scrim stays but is lighter (alpha .70 / .30 / 0).

- [ ] **Step 1: Write the failing tests** in `test/widgets/player_dock_test.dart`. Mount a `PlayerTransport` at 960x540 dp (1920x1080 physical, DPR 2) with every optional callback set, the same arguments `player_transport_focus_test.dart`'s harness passes.
  - `the dock keeps its controls in left-to-right order`: the `tester.getRect(...).left` values of the tooltips `Seek -10s`, `Seek +10s`, `Mute`, then `Episodes`, `Aspect Ratio (C)`, `Playback Speed`, `Audio Tracks`, `Subtitles`, `Subtitle Sync`, `Fullscreen (F)` strictly increase. The play key's rect is left of `Seek -10s`.
  - `the play key keeps the HUD entry node and swaps its icon`: the `FocusableCard` with `focusNode == entry` exists. `find.byIcon(Icons.pause_rounded)` when playing; after rebuilding with `isPlaying: false` and pumping 130 ms, `Icons.play_arrow_rounded`.
  - `the play key draws no glass lens even with glass on`: `GlassSettings.enabled.value = true` (restore in tearDown) → `find.byType(LiquidGlassLens)` findsNothing.
  - `the tools sit in one capsule`: every tool tooltip above has a common `_ToolCapsule` ancestor. Check with `find.ancestor(of: find.byTooltip('Subtitles'), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ToolCapsule'))` and the same for `Fullscreen (F)`, finding the same element.
  - `reservedHeight covers the rendered dock`: at 960 wide, `tester.getSize(find.byType(PlayerTransport)).height <= PlayerTransport.reservedHeight(compact: false)`. At 600 wide, the same with `compact: true`.
  - `the dock passes chapters and ticking to the rail`: `tester.widget<PlayerSeekBar>(find.byType(PlayerSeekBar))` has `.chapters` identical to the list given and `.ticking == false` when `ticking: false`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/widgets/player_dock_test.dart`. Expected: FAIL (`reservedHeight`/`chapters` missing, lens found).
- [ ] **Step 3: Implement** the restyle and `reservedHeight` in `player_transport.dart`, adding the attribution header. `reservedHeight` is a constant per branch, measured from the layout (padding + caption + rail + gap + row) and rounded up to the next 4 dp.
- [ ] **Step 4: Run** the new tests. Expected: PASS.
- [ ] **Step 5: Run the existing suites.** `./flutter/bin/flutter test test/player_transport_focus_test.dart test/player_menu_overlay_focus_test.dart test/widgets/a11y_semantics_test.dart test/player_touch_gesture_test.dart`. Expected: all PASS unchanged. They cover every control being reachable and activatable by D-pad, the ring on each, the focused icon colour differing, the series row reaching the right-hand cluster, and the 200% text scale with no overflow.
- [ ] **Step 6: Commit**
  ```bash
  git add lib/widgets/player/player_transport.dart test/widgets/player_dock_test.dart
  git commit -m "feat(player): minimal bottom dock with play key and tools capsule"
  ```

D-pad/TV reachability: `every transport control is reachable by D-pad and activatable`, `every control in the transport carries the app focus ring` and `a series row reaches the right-hand cluster past the track` pass unchanged. The order test above guards the geometry they depend on.

---

### Task 3: The top "now playing" strip (PlayerTopBar restyle)

**Files:**
- Modify: `lib/widgets/player/player_top_bar.dart`
- Modify: `lib/pages/player/player_screen.dart` (the `PlayerTopBar(...)` call, ~L4613)
- Test: `test/widgets/player_top_strip_test.dart`

**Interfaces:**
- Consumes: `StreamBitrateBadge({required StreamSource source, int? runtimeMinutes, EdgeInsetsGeometry margin})` (`lib/widgets/player/stream_bitrate_badge.dart`), `StreamSource` (`lib/models/stream/stream_model.dart`).
- Produces: `PlayerTopBar` gains `this.source` (`StreamSource?`) and `this.runtimeMinutes` (`int?`). When `source` is non-null, a `StreamBitrateBadge` renders beside the source-label chip. All existing parameters are unchanged.

Layout decided here: Back first, as `PlayerIconButton` with tooltip `Back`, size 44, transparent dark fill. Then a Flexible column. Its first line is the title at weight w800, letter spacing -0.4, 1 line, ellipsis, with the existing text shadow. Its second line is the episode subtitle, 1 line, ellipsis. Its third line is a `Wrap` of the source-label chip and the bitrate badge, which replaces the chip that sat after the title. The column is followed by a spacer and the actions. The Episodes/Sources pills stay `FocusableInkWell`s carrying their label text, restyled to the capsule look of Task 2 (fill `textPrimary` at .12, active accent border kept). The icon actions (copy URL, screenshot, download, lock, cast) sit in one capsule after the pills. The top gradient gets lighter (.60 / .25 / 0). Where VyseTV places its `NowPlaying` block bottom-left, this plan follows the spec, which puts it in the top strip.

- [ ] **Step 1: Write the failing tests** in `test/widgets/player_top_strip_test.dart`:
  - `a 200-character title ellipsizes and the actions stay on screen`: at 960x540 and at 360x640, title `'A' * 200`, episode `'S1:E1 ' + 'B' * 200`, all callbacks set → `tester.takeException()` is null. The rects of `find.text('Sources')` and `find.byTooltip('Back')` lie inside the view, and the title `Text` has `maxLines == 1`.
  - `the strip shows the bitrate badge only with a source`: `source: <a StreamSource whose name states a bitrate, as in test/widgets/stream_bitrate_badge_test.dart>` → `find.byType(StreamBitrateBadge)` findsOneWidget. With no source → findsNothing.
  - `in RTL the back button sits at the right edge`: under `Directionality.rtl`, `getRect(byTooltip('Back')).right > getRect(find.text('Sources')).right`.
  - `every action is a focus stop in order`: in remote mode at 960x540, starting from Back and pressing Right, focus visits `Back`, `Episodes`, `Sources`, `Copy Stream URL`, `Download Media` (the labels `player_transport_focus_test.dart`'s `_focused` uses).
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/widgets/player_top_strip_test.dart`. Expected: FAIL (`source` parameter missing).
- [ ] **Step 3: Implement** the restyle and the new parameters. In `player_screen.dart`, pass `source: _currentSource` (the screen has no runtime, so `runtimeMinutes` stays null and the badge uses its name and HLS tiers).
- [ ] **Step 4: Run** the new tests. Expected: PASS.
- [ ] **Step 5: Run** `./flutter/bin/flutter test test/player_transport_focus_test.dart test/player_menu_overlay_focus_test.dart test/widgets/stream_bitrate_badge_test.dart test/widgets/player_loading_overlay_test.dart`. Expected: PASS unchanged. `the top bar is reachable from the transport on a television` checks Up from Seek → Sources, Left → Back, Right → Sources, and select → `sources`.
- [ ] **Step 6: Commit**
  ```bash
  git add lib/widgets/player/player_top_bar.dart lib/pages/player/player_screen.dart test/widgets/player_top_strip_test.dart
  git commit -m "feat(player): lighter now-playing strip with source and bitrate badges"
  ```

D-pad/TV reachability: the existing top-bar traversal test, plus `every action is a focus stop in order` above.

---

### Task 4: Chrome auto-hide on ZplayMotion and the screen wiring

**Files:**
- Create: `lib/widgets/player/player_chrome_fade.dart`
- Modify: `lib/pages/player/player_screen.dart`: the top-bar block (~L4571-4646) and transport block (~L4649-4760) take `PlayerChromeFade`; `_startHideControlsTimer` (~L2254); the `PlayerSkipButton` offset (~L5063-5067); the `PlayerTransport(...)` call
- Test: `test/widgets/player_chrome_fade_test.dart`

**Interfaces:**
- Consumes: `PlayerTransport(ticking:, chapters:)` and `PlayerTransport.reservedHeight(compact:)` from Task 2; `ZplayMotion.of`, `ZplayMotion.fast`, `ZplayMotion.slow`, `ZplayMotion.standard`, `ZplayMotion.accelerate`.
- Produces:
  - `enum PlayerChromeEdge { top, bottom }`.
  - `class PlayerChromeFade extends StatelessWidget { const PlayerChromeFade({super.key, required bool visible, required PlayerChromeEdge edge, required Widget child}); }` builds `IgnorePointer(ignoring: !visible)` → `AnimatedSlide` (hidden offset `Offset(0, -0.06)` for top and `Offset(0, 0.06)` for bottom; `Offset.zero` under reduced motion) → `AnimatedOpacity` (duration `ZplayMotion.of(context, visible ? fast : slow)`, curve `standard` when showing and `accelerate` when hiding) → `RepaintBoundary(child)`.

Rules decided here:
- The visibility conditions of the two blocks are carried over exactly. Top: `(_showControls || _isLoading) && !_showSubSyncBar && !_showTextSyncOverlay && !_isLocked && !_isResumeSearchActive`. Transport: `(_showControls || _activeMenu != null) && !_showTextSyncOverlay && !_isLocked`. The outer `ExcludeFocus(excluding: _overlayIsOpen)` and the inner hover `MouseRegion` stay where they are.
- Hidden chrome is **not** wrapped in `ExcludeFocus`. The existing hand-back to `_pageFocusNode` in the hide timer stays, because `_focusHudEntry` requests focus in the same frame as the show and would hit an excluded node.
- The transport gets `ticking: <the transport's visible condition>` and `chapters: const []` (3d replaces the latter).
- Scrubbing holds the chrome up: `onScrubbingChanged: (s) { _isScrubbing = s; if (!s) _startHideControlsTimer(); }`, and the timer's condition gains `!_isScrubbing`. Today the parameter is not wired, so a touch drag longer than 4 s could hide the rail mid-drag.
- Focus rule: on a television every key-down restarts the 4 s timer while the chrome is up (existing, ~L3923). A hidden chrome is raised by any D-pad key through the unchanged contract. The chrome hides only when playing, with no hover, no overlay and no scrub; then focus returns to the page node (existing).
- Cursor: the existing `MouseRegion` cursor rule (~L3983) is kept. The cursor hides exactly when the chrome is hidden and no menu, loading or resume search is up. Verify it; do not change it.
- The skip button's bottom offset when the chrome is shown becomes `MediaQuery.paddingOf(context).bottom + PlayerTransport.reservedHeight(compact: width < 680) + 12`. The hidden-chrome offsets (22/36) stay.

- [ ] **Step 1: Write the failing tests** in `test/widgets/player_chrome_fade_test.dart`:
  - `visible chrome takes pointers and is opaque`: `visible: true` → the `IgnorePointer` has `ignoring == false` and the `AnimatedOpacity` has `opacity == 1`.
  - `hiding takes 320 ms and showing 120 ms`: flip `visible` false → at +160 ms the `FadeTransition`/`RenderAnimatedOpacity` opacity is strictly between 0 and 1, and at +330 ms it is 0. Flip back true → at +130 ms it is 1.
  - `hidden chrome ignores pointers at once`: flip to false and pump once → `ignoring == true`, and a tap on the child's centre does not reach its `onTap`.
  - `reduced motion hides in one frame without sliding`: under `MediaQuery(data: MediaQueryData(disableAnimations: true))`, flip to false and pump once → opacity 0, and the `AnimatedSlide` offset is `Offset.zero` in both states.
  - `the top strip slides up and the dock slides down`: hidden `edge: top` → `AnimatedSlide.offset.dy < 0`; `edge: bottom` → `> 0`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/widgets/player_chrome_fade_test.dart`. Expected: FAIL (file not found).
- [ ] **Step 3: Implement** `player_chrome_fade.dart` (attribution header: adapted from VyseTV `player_page.dart` `_fade`).
- [ ] **Step 4: Run** the new tests. Expected: PASS.
- [ ] **Step 5: Wire `player_screen.dart`** as listed in the rules above: the two blocks, `ticking`, `chapters`, `_isScrubbing` and the skip-button offset. No other line changes.
- [ ] **Step 6: Run** `./flutter/bin/flutter analyze lib/pages/player/player_screen.dart lib/widgets/player` (expected: no new issues), then `./flutter/bin/flutter test test/player_transport_focus_test.dart test/player_menu_overlay_focus_test.dart test/widgets/player_loading_overlay_test.dart test/widgets/player_stall_diagnostic_action_test.dart test/widgets/player_stall_find_source_test.dart test/services/player test/player_touch_gesture_test.dart` (expected: PASS).
- [ ] **Step 7: Commit**
  ```bash
  git add lib/widgets/player/player_chrome_fade.dart lib/pages/player/player_screen.dart test/widgets/player_chrome_fade_test.dart
  git commit -m "feat(player): chrome fades on ZplayMotion and stays up while scrubbing"
  ```

D-pad/TV reachability: the remote-contract group in `player_transport_focus_test.dart` (a hidden HUD is raised and focused by select/arrows) passes unchanged. The real screen is checked on the emulator in Task 5, because `PlayerScreen` cannot be mounted in a widget test without an engine.

---

### Task 5: Verification on emulator and desktop, docs, memory

**Files:**
- Modify: `CHANGELOG.md` (Unreleased section), `docs/REDESIGN_DIRECTION.md` (player chrome note)
- Modify (outside the repo, not committed): `C:\Users\Zero\.claude\projects\C--Users-Zero-Documents-coding-PlayTorrioZero\memory\zplay-2-port-branch.md`

**Interfaces:**
- Consumes: everything above. Produces nothing new.

- [ ] **Step 1: Run the full suite.** `./flutter/bin/flutter test`. Expected: all pass, with the skip count unchanged from before Task 1. Record both numbers.
- [ ] **Step 2: Check the television on the emulator** (skill `zplay-tv-deploy-and-test`; AVD `zplay_tv_1080p`; `bash tool/emu_deploy.sh`). Take an http title (Media3) and a torrent title (mpv), and drive both with `adb shell input keyevent`. Each check needs a screenshot (`adb exec-out screencap -p`):
  - OK raises the chrome with the ring on the play key.
  - Up reaches the rail: it thickens and has the ring. Right ×3 while buffering lands 30 s ahead and the caption updates.
  - Up reaches the Sources pill, and Left reaches Back.
  - Down ×2 returns to the dock, and Right walks every dock control to Fullscreen.
  - Back closes an open menu only.
  - Idle 4 s: the chrome fades and the next arrow brings it back on the play key.
  - The stall overlay still takes focus on "Choose another source".
  - The subtitle style modal opens and closes.
  - The skip-intro button clears the dock with the chrome up.
  - The volume rocker shows the volume HUD.
  - A live IPTV channel shows an inert rail and no "ends" text.
  - With `adb shell settings put global animator_duration_scale 0`, the chrome cuts without fading. Restore it to 1 afterwards.
- [ ] **Step 3: Check the desktop** (`./flutter/bin/flutter run -d windows --profile`):
  - Hover shows the bubble with the time, and the rail grows. A drag previews, then seeks on release.
  - The cursor and the chrome hide together after 4 s.
  - Switch the app to Arabic: the top strip mirrors and the rail does not.
  - On a maximized window (4K monitor if available), with the performance overlay, raster time does not rise when the chrome is shown over playback versus hidden.
- [ ] **Step 4: Update the docs.** Add a CHANGELOG Unreleased bullet in the file's plain-language style: the new rail with chapter ticks (when a file has chapters), hover/drag preview and "ends at" time; the lighter dock and top strip; the chrome fades faster and respects reduced motion; the rail stays up while scrubbing. Add a short note to `docs/REDESIGN_DIRECTION.md`: player chrome on the VyseTV look; chapters pending 3d; panel pending 3b.
- [ ] **Step 5: Update the memory file.** Record 3a as done with its last commit hash and the test count, and 3b as next.
- [ ] **Step 6: Commit**
  ```bash
  git add CHANGELOG.md docs/REDESIGN_DIRECTION.md
  git commit -m "docs: stage 3a player chrome"
  ```
