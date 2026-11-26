# Stage 2b Hero Staging Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give Home's hero VyseTV's staging (poster card beside the text, backdrop cross-fade with settle, text swapping in, next-slide art warmed) on top of the art pipeline ZPlay already has.

**Architecture:** The art pipeline (TMDb `original`, `HeroArtQuality` gate, decode at window width, `HeroArtwork` fallback chain) already meets spec goal 2's "full-resolution art" and is NOT rebuilt. 2b changes only how slides are staged inside `lib/widgets/home/hero_banner.dart`: the `PageView` slide-scroll becomes a keyed cross-fade, `HeroSlide` gains a poster card and a swapping text column. New staging constants live in one small file so 2c can fold them into the motion vocabulary.

**Tech Stack:** Flutter, `cached_network_image`, existing `ZplayTokens`/`ZplayMotion`, `SurfaceBudget`, `FormFactorService`.

**Spec:** `docs/superpowers/specs/2026-11-25-stage2-vyse-look-design.md` (goal 2). VyseTV reference: `C:\Users\Zero\Documents\coding\VyseTV\lib\widgets\hero_carousel.dart` (GPL-3.0, keep attribution header comment on anything lifted).

## Global Constraints

- Work on `feat/zplay-2.0`; delete replaced code (the `PageView`/`PageController` path), do not keep both.
- Never run `dart format` over `lib`. Flutter SDK is `./flutter/bin`.
- Motion numbers start from VyseTV: morph 720 ms, backdrop fade 1000 ms (500 ms where drift is parked), poster 600 ms, text swap 520 ms, `Curves.easeInOutCubic`.
- Reduced motion (`MediaQuery.disableAnimationsOf`) and `SurfaceBudget.allowsAmbientMotion` keep their current meaning: no drift, no settle zoom, fades shortened to `Duration.zero`/500 ms.
- Phone keeps swipe between slides and shows no poster card. TV D-pad contract from Stage 1 must not change: Play is the autofocused control, Down reaches the first rail, indicator dashes stay out of TV traversal, rotation holds while focus is in the hero on remote devices.
- GPL attribution: add a one-line `// Staging adapted from VyseTV (GPL-3.0, Ayman)` comment on the new file.

## Review Focus

- Slide list shrinks/changes while a cross-fade runs (`_reject`, new `movies`): index must clamp, no stale slide painted.
- Poster missing/404 or art-only title: card collapses, text column does not jump or overflow.
- Compact TV band (236 dp) and 540 dp screens: no poster card, no overflow.
- Reduced motion: slide change is instant and no timer-driven animation runs.
- Swipe on phone and drag past the ends: still lands on a real slide; on remote devices dragging does nothing.

---

### Task 1: Staging constants and slide stage widget

**Files:**
- Create: `lib/widgets/home/hero_stage.dart`
- Test: `test/widgets/home/hero_stage_test.dart`

**Interfaces:**
- Produces: `abstract final class HeroStaging { static const Duration morph = Duration(milliseconds: 720); static const Duration backdropFade = Duration(milliseconds: 1000); static const Duration backdropFadeStill = Duration(milliseconds: 500); static const Duration poster = Duration(milliseconds: 600); static const Duration text = Duration(milliseconds: 520); static const Curve curve = Curves.easeInOutCubic; static Duration backdropFor(BuildContext c); }` (`backdropFor` returns `Duration.zero` under reduced motion, `backdropFadeStill` when `!SurfaceBudget.allowsAmbientMotion(c)`, else `backdropFade`).
- Produces: `class HeroSlideStage extends StatelessWidget { const HeroSlideStage({super.key, required Object slideKey, required Widget child}); }` — an `AnimatedSwitcher` (duration `HeroStaging.backdropFor`, `switchInCurve: Curves.easeOut`, `switchOutCurve: Curves.easeIn`) whose child is keyed `ValueKey(slideKey)`, with `layoutBuilder` stacking `[...previous, ?current]` filled, and a `FadeTransition` plus `ScaleTransition(1.04 -> 1.0)` unless ambient motion is disallowed.

- [ ] **Step 1: Write failing tests** in `hero_stage_test.dart`: `'swapping slideKey keeps the old child until the fade ends'` (pump with key `'a'`, then `'b'`, pump 100 ms, both texts found; pump 1100 ms, only `'b'`); `'reduced motion swaps instantly'` (wrap in `MediaQuery(disableAnimations: true)`; after one pump only `'b'`); `'backdropFor is 500 ms when ambient motion is not allowed'` (use the same surface-size override the `SurfaceBudget` tests use).
- [ ] **Step 2:** Run `./flutter/bin/flutter test test/widgets/home/hero_stage_test.dart` — expect FAIL (file missing).
- [ ] **Step 3:** Implement `hero_stage.dart` per Interfaces.
- [ ] **Step 4:** Run the same command — expect PASS.
- [ ] **Step 5:** Commit `feat(hero): staging constants and cross-fade stage`.

### Task 2: Replace the PageView with the cross-fade stage

**Files:**
- Modify: `lib/widgets/home/hero_banner.dart` (`_HeroBannerState`: `_pageController`, `_goTo`, `_onPageChanged`, `_startTimer`, `_reject`, `didUpdateWidget`, the `PageView.builder` in `build`, the `NotificationListener`)
- Test: `test/pages/home/hero_freshness_test.dart`, `test/pages/home/hero_art_resolution_gate_test.dart`, `test/widgets/home/hero_banner_test.dart` (adapt), plus new `test/widgets/home/hero_crossfade_test.dart`

**Interfaces:**
- Consumes: `HeroSlideStage` (Task 1).
- Produces: `_HeroBannerState` has no `PageController`; `void _select(int index)` sets `_index`, prefetches details for `index` and `index+1`, and reports the backdrop (this is the old `_onPageChanged` body). Auto-rotate, dashes and arrows call `_select`. Only the slide at `_index` is built (so only one `HeroArtwork`/`TrailerPreviewGate` exists at a time, plus the outgoing one during the fade).

- [ ] **Step 1: Write failing tests** in `hero_crossfade_test.dart`: `'auto-rotate advances index with a fade, not a scroll'` (two slides, rotate interval elapsed, `find.byType(PageView)` is empty, outgoing and incoming title both present mid-fade); `'a phone swipe left selects the next slide'` and `'a swipe is ignored when FormFactorService.hasRemoteInput'`; `'dropping the current slide via onArtworkRejected shows the next one'` (index clamps, no throw); `'reduced motion jumps with no timer'`.
- [ ] **Step 2:** Run the new file — expect FAIL.
- [ ] **Step 3:** In `build`, replace the `NotificationListener`+`PageView.builder` with `HeroSlideStage(slideKey: _slides[_index].id, child: HeroSlide(...))` wrapped, on non-remote devices, in a `GestureDetector(onHorizontalDragEnd:)` using VyseTV's threshold (`primaryVelocity.abs() > 200`, left = next, right = previous, clamped not wrapped for swipe; timer still wraps). Delete `_pageController`, `_onHeroScroll`, `_isDragging`, and make the timer pause while a drag is in `onHorizontalDragStart..End`. `hovered` is now always `_isHovering` for the single visible slide.
- [ ] **Step 4:** Update the three existing hero test files to drive `_index` through dashes/timer instead of `PageView`; keep every assertion about artwork gate, freshness and heights.
- [ ] **Step 5:** Run `./flutter/bin/flutter test test/widgets/home test/pages/home test/pages/home_hero_height_test.dart test/widgets/responsive_home_test.dart` — expect PASS.
- [ ] **Step 6:** Run the Stage 1 TV focus suites (`test/dpad` and `test/shell`) — expect PASS unchanged (Play autofocus, Down to rail).
- [ ] **Step 7:** Commit `refactor(hero): cross-fade slides instead of paging`.

### Task 3: Poster card beside the text

**Files:**
- Modify: `lib/widgets/home/hero_banner.dart` (`_HeroSlideState.build` content overlay)
- Test: `test/widgets/home/hero_banner_test.dart`

**Interfaces:**
- Produces: private `class _HeroPosterCard extends StatelessWidget { const _HeroPosterCard({required String? url, required double width, required bool visible}); }` — 2:3 card, radius `ZplayRadius`, decode width `(width * dpr).round()`, collapses to zero width over `HeroStaging.poster` when `visible` is false or the image errors. Poster URL is `ArtQuality.upgrade(movie.poster, kind: ArtKind.poster)`.
- Poster width: `FormFactor.medium` 150; `expanded` `(screenWidth * .148).clamp(170.0, 250.0)`; 32 dp gap. Never on phone, never when `widget.bandHeight < 300` (compact TV band), never while `_previewUp`.

- [ ] **Step 1: Write failing tests**: `'expanded form factor draws the poster card beside the title'`; `'phone and compact bands draw no poster card'`; `'a title with no poster draws no card and no gap'` (title left inset equals the no-poster inset); `'poster card folds away while the trailer preview is up'`; `'poster 404 collapses the card without overflow'`.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Put the existing text column in a `Row(crossAxisAlignment: end)` after the poster card; the column's `maxWidth` becomes `560 - posterWidthOccupied` floor 360 so the metadata line stays one line.
- [ ] **Step 4:** Run the file — expect PASS; run `home_hero_height_test.dart` — expect PASS (band heights unchanged).
- [ ] **Step 5:** Commit `feat(hero): poster card beside the title`.

### Task 4: Text swapping and next-slide warming

**Files:**
- Modify: `lib/widgets/home/hero_banner.dart` (`_HeroSlideState` text column; `_HeroBannerState._select`)
- Test: `test/widgets/home/hero_crossfade_test.dart`

**Interfaces:**
- Consumes: `HeroStaging.text`, `HeroStaging.curve`.
- Produces: `Future<void> _warmNext()` in `_HeroBannerState`: for slide `(_index + 1) % count`, `precacheImage(ResizeImage(CachedNetworkImageProvider(url, cacheManager: AppImageCache.manager), width: HeroArtwork.cacheWidthFor(context)), context)` for the first candidate from `heroWideArtworkCandidates` whose `HeroArtQuality.known(url) == true`; errors swallowed, skipped under reduced motion? No — still warms, it is not motion.

- [ ] **Step 1: Write failing tests**: `'the text column fades in on a new slide'` (new title opacity < 1 right after switch, 1 after 520 ms; none under reduced motion); `'_warmNext requests the next slide's sharp art once'` (inject via a `@visibleForTesting` `Future<void> Function(String url, int width)? precacheOverride` on `HeroBanner`; assert called with `cacheWidthFor`, not called for a still not known sharp, not called twice for the same url).
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Wrap the content `Column` in `AnimatedSwitcher(duration: HeroStaging.text, switchInCurve: Curves.easeOut, switchOutCurve: Curves.easeIn)` keyed by `movie.id`; keep the `Positioned` and the autofocus `PillButton` stable: the switcher sits **inside** the existing `Positioned`, and the Play button must keep focus across a swap (assert in the test that `FocusManager.instance.primaryFocus` is a Play node after a rotation when it was focused before; if the swap drops focus, key the switcher only around title+meta+synopsis and leave the action row outside it).
- [ ] **Step 4:** Call `_warmNext()` from `_select` and from `_enrich` completion.
- [ ] **Step 5:** Run `flutter test test/widgets/home test/pages/home test/dpad test/shell` — expect PASS.
- [ ] **Step 6:** Commit `feat(hero): text swap and next-slide warm-up`.

### Task 4b: Add-to-list button in the action row

**Files:**
- Modify: `lib/widgets/home/hero_banner.dart` (`_HeroSlideState` action `Wrap`)
- Test: `test/widgets/home/hero_banner_test.dart`

**Interfaces:**
- Consumes: `MyListService.items` (`ValueNotifier<List<MyListItem>>`), `MyListService.isInList(MyListItem)`, `MyListService.toggle(MyListItem)`, `MyListItem.fromMovie({required id, required name, poster, year, required type, ...})`.
- Produces: private `class _AddToListButton extends StatelessWidget { const _AddToListButton({required Movie movie}); }` — icon-only secondary `PillButton` (add / check icon, localized tooltip and semantics label, reuse existing My List strings in `app_en.arb`), inside `_HeroPressable`, placed after More Info, rebuilt through `ValueListenableBuilder` on `MyListService.items`.

- [ ] **Step 1: Write failing tests**: `'the add button toggles the title in My List and flips its icon'`; `'it is reachable by D-pad Right from More Info and Down still reaches the first rail'`; `'it is hidden with the rest of the row while actionsYielded'`.
- [ ] **Step 2:** Run `test/widgets/home/hero_banner_test.dart` — expect FAIL.
- [ ] **Step 3:** Implement `_AddToListButton`; the row stays one `Wrap`, so a narrow band wraps it rather than overflowing.
- [ ] **Step 4:** Run the file plus `test/dpad` — expect PASS.
- [ ] **Step 5:** Commit `feat(hero): add to My List from the hero`.

### Task 5: Verify, document, finish

**Files:**
- Modify: `CHANGELOG.md`, `docs/REDESIGN_DIRECTION.md` (hero note), memory file `zplay-2-port-branch.md`

- [ ] **Step 1:** Run the whole suite `./flutter/bin/flutter test` — expect 0 failed (baseline before 2b: 1478 passed).
- [ ] **Step 2:** Emulator `zplay_tv_1080p` via `tool/emu_deploy.sh`: confirm Home hero cross-fades, Play is focused, Left reaches the rail, Down reaches the first rail, no poster card on the 236 dp band. Capture a screenshot.
- [ ] **Step 3:** Desktop run (`run` skill) at 1920x1080 and a narrow window: poster card shows only at medium/expanded; no overflow.
- [ ] **Step 4:** Add the CHANGELOG entry and the redesign note; update the memory file (2b done; 2c/2d/2e pending).
- [ ] **Step 5:** Commit `docs: stage 2b hero staging`.

## Self-review notes

- Spec goal 2 coverage: full-res art (already shipped, verified not rebuilt), poster beside backdrop (Task 3), slow drift (kept; parked on large surfaces/reduced motion as today), backdrop cross-fade (Tasks 1-2), text swapping (Task 4), Play/add/info row (unchanged; add-to-list is Task 4b via `MyListService`).
- Deliberately left to 2c: scroll parallax/fade-out of the hero while scrolling, row/page entrance motion, merging `HeroStaging` into `ZplayMotion`.
