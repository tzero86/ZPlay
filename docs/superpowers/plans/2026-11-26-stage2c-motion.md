# Stage 2c Motion Vocabulary Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** One motion vocabulary in `ZplayMotion` (including the hero's staging numbers) with one reduced-motion rule, applied to the surfaces Stage 2 touched.

**Architecture:** Most of 2c already exists: `ZplayMotion` tokens, a staggered row entrance in `MovieSliderSection`, reduced-motion handling in `FadeThroughRoute`, the hero drift gated by `SurfaceBudget`. What is missing is that the hero's numbers live in a separate `HeroStaging` class and the rail and rows ignore reduced motion. 2c folds and applies; it does not add new animation. Hero scroll-parallax is deliberately NOT built: Home already hands the hero off to `_HeroBackdropBand` on scroll, and VyseTV's parallax cost frames on high-refresh screens (see its own comment in `hero_carousel.dart`).

**Tech Stack:** Flutter, `ZplayMotion` in `lib/services/theme/design_tokens.dart`.

**Spec:** `docs/superpowers/specs/2026-11-25-stage2-vyse-look-design.md` (goal 3).

## Global Constraints

- Reduced motion: `MediaQuery.disableAnimationsOf(context)` collapses every duration to `Duration.zero` and keeps the curve; loops/ambient motion stop (existing rule in `ZplayMotion`'s doc comment).
- Ambient (always-on) motion stays gated by `SurfaceBudget.allowsAmbientMotion`; interactive motion is never gated by it.
- Existing durations of `fast`/`base`/`slow` and all existing curves keep their values. Never run `dart format` over `lib`.
- Stage 1 TV D-pad contract untouched.

## Review Focus

- A reduced-motion user opens Home: no row slide-in, no rail slide, hero cuts.
- Rail expand/collapse on TV under reduced motion still changes state (width) instantly, not never.
- Removing `HeroStaging` must not change any hero timing (720/1000/500/600/520 ms, `Curves.easeInOutCubic`).

---

### Task 1: Fold HeroStaging into ZplayMotion

**Files:**
- Modify: `lib/services/theme/design_tokens.dart` (`ZplayMotion`), `lib/widgets/home/hero_stage.dart`, `lib/widgets/home/hero_banner.dart`
- Test: `test/services/theme/zplay_motion_test.dart` (create), update `test/widgets/home/hero_stage_test.dart`, `hero_crossfade_test.dart`

**Interfaces:**
- Produces on `ZplayMotion`: `static const Duration heroMorph = Duration(milliseconds: 720)`, `heroFade = 1000 ms`, `heroFadeStill = 500 ms`, `poster = 600 ms`, `text = 520 ms`; `static Duration of(BuildContext c, Duration d)` returning `Duration.zero` when `MediaQuery.disableAnimationsOf(c)` else `d`; `static Duration heroFadeFor(BuildContext c)` (zero when reduced, `heroFadeStill` when `!SurfaceBudget.allowsAmbientMotion(c)`, else `heroFade`). Hero uses `ZplayMotion.emphasized` (already `easeInOutCubic`) instead of `HeroStaging.curve`.
- `HeroStaging` is deleted.

- [ ] **Step 1: Write failing tests** in `zplay_motion_test.dart`: `of returns zero under disableAnimations and the duration otherwise`; `heroFadeFor is 1000/500/0 for normal/large-surface/reduced`; `hero constants hold the VyseTV values` (720/1000/500/600/520).
- [ ] **Step 2:** `./flutter/bin/flutter test test/services/theme/zplay_motion_test.dart` — expect FAIL.
- [ ] **Step 3:** Add the members to `ZplayMotion` (import `surface_budget.dart`), replace every `HeroStaging.*` use (`grep -rn HeroStaging lib test`), delete the class, port the two hero test files.
- [ ] **Step 4:** Run `test/widgets/home`, `test/pages/home`, `test/dpad`, `test/shell` — expect PASS with no timing assertion changed.
- [ ] **Step 5:** Commit `refactor(motion): hero staging lives in ZplayMotion`.

### Task 2: Reduced motion on the rail and rows

**Files:**
- Modify: `lib/shell/side_rail.dart` (expand animation lines ~135 and ~202), `lib/widgets/movie/movie_slider_section.dart` (`_entry`), `lib/utils/navigation/route_transitions.dart` (`CinematicSlideRoute` literal 350/280 ms → `ZplayMotion.slow`/`base` only if visually equal within 30 ms; otherwise leave and note)
- Test: `test/shell/side_rail_test.dart` (or existing rail test file), `test/widgets/movie/movie_slider_section_test.dart` (create if absent)

**Interfaces:**
- Consumes: `ZplayMotion.of(BuildContext, Duration)` from Task 1.

- [ ] **Step 1: Write failing tests**: `rail expands to its full width in one frame under disableAnimations` (pump once after hover/Left-cross; width is the expanded width); `rail animates over ~200 ms normally` (existing behaviour pinned); `movie rail cards are fully opaque and in place after one frame under disableAnimations`; same row animates normally otherwise.
- [ ] **Step 2:** Run them — expect the reduced-motion ones FAIL.
- [ ] **Step 3:** Wrap the rail's `AnimatedContainer`/`AnimatedOpacity` durations in `ZplayMotion.of(context, ...)`; in `MovieSliderSection`, when reduced motion is on set `_entry.value = 1` instead of `forward()` (read in `didChangeDependencies` once; do not restart on rebuild).
- [ ] **Step 4:** Run `test/shell`, `test/dpad`, `test/widgets`, `test/pages` — expect PASS.
- [ ] **Step 5:** Commit `feat(motion): rail and rows honour reduced motion`; add a CHANGELOG line and a one-line note in `docs/REDESIGN_DIRECTION.md` (reduced-motion gap closed for rail, rows, hero; player chrome and dock still open).
