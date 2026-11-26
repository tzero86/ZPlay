# Stage 2f VyseTV Polish Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** From the owner's review of the Windows build: (1) the side rail has no background and is narrower, (2) the Home hero fills the visible window like VyseTV's, (3) the hero text moves between centred and left-aligned like VyseTV's "spotlight".

**Architecture:** VyseTV's behaviour (read from `C:\Users\Zero\Documents\coding\VyseTV\lib\screens\home\home_page.dart` and `lib\widgets\hero_carousel.dart`): the hero band is 90% of the window height (`(h*.9).clamp(500,1200)`), the rows peek below it; after 10 s idle at the top, or on scrolling up at the top, Home enters **spotlight**: the hero grows to the full window, the poster card folds away, the info block glides to the centre, the rows fade out and the list stops scrolling; scrolling down, Down, Back or a swipe up leaves spotlight (poster returns, text goes left, rows fade in). Its rail (`shell.dart` ~L760-880) has no opaque panel: while open it darkens what is behind with a left-to-right gradient scrim, and a soft capsule marks the selected item; widths 72 / 280. ZPlay ports that onto `HeroBanner`/`HomePage`; spotlight is **pointer devices only** (tablet/desktop form factors) in this stage. The television keeps its Stage 1 layout and focus rules (anti-goal: extra D-pad presses), and phones keep the bottom bar and normal hero.

**Tech Stack:** Flutter; `HomePage` (`lib/pages/home/home_page.dart`), `HeroBanner`/`HeroSlide` (`lib/widgets/home/hero_banner.dart`), `SideRail` (`lib/shell/side_rail.dart`), `ZplayMotion` (`lib/services/theme/design_tokens.dart`).

**Spec:** `docs/superpowers/specs/2026-11-25-stage2-vyse-look-design.md` (goals 1 and 2) and the owner's review notes above.

## Global Constraints

- Rail: no opaque fill and no border line in any state; collapsed width 64, expanded width 232 (the owner found 72/280 too wide); expanded state darkens what is behind it with a left-to-right gradient scrim drawn from `tokens.bg` (alphas about .95/.7/0 at stops 0/.45/1 over the expanded width), animated with `ZplayMotion.of(context, ZplayMotion.slow)`; selected item keeps its soft capsule. Pages still start after the collapsed width.
- Spotlight timings from VyseTV: idle 10 s, re-entry cooldown 600 ms after leaving, hero morph `ZplayMotion.heroMorph` (720 ms) with `ZplayMotion.emphasized`, rows fade 380 ms. Reduced motion: state changes without animation.
- Spotlight never enters on phone, television (`FormFactorService.hasRemoteInput`) or when the hero has fewer than 1 slide; leaving it must always work.
- Stage 1 TV D-pad contract untouched. Hero Play/Add/More Info stay reachable by keyboard in both modes (spotlight: Left/Right browse slides only when focus is not in a text field; Down and Escape/Back leave; Up from the hero enters).
- Never run `dart format` over `lib`.

## Review Focus

- Wheel/trackpad momentum right after leaving spotlight must not bounce back in (cooldown), and leaving must restore the scroll position at the top, not mid-list.
- Rows are not focusable or clickable while hidden in spotlight; focus is not left on a hidden row (move it to the hero Play).
- Window resize / form-factor change while in spotlight (desktop window narrowed to phone width) must leave it cleanly.
- Hero text never overflows at a 1280x720 window in either mode (centred block with poster folded, left block with poster).
- Rail expanded over the hero stays legible (scrim) and over a bright backdrop.

---

### Task 1: Rail without a panel, narrower

**Files:**
- Modify: `lib/shell/side_rail.dart` (`collapsedWidth`, `expandedWidth`, the container decoration near L137-142), any shell code that reads those widths (grep `SideRail.collapsedWidth`)
- Test: existing rail tests under `test/shell/` (update width and background assertions), new assertions for the scrim

**Interfaces:**
- Produces: `SideRail.collapsedWidth == 64`, `SideRail.expandedWidth == 232`; the rail paints no solid `tokens.bg` and no border in any state; a `DecoratedBox` with a `LinearGradient` scrim (opacity animated 0 -> 1 on expand) sits behind the icons and is `IgnorePointer`.

- [ ] **Step 1: Write failing tests**: `collapsed rail is 64 wide and expanded is 232`; `rail has no opaque background collapsed or expanded` (no `BoxDecoration.color` with alpha > 0 on the rail container); `expanded rail shows a gradient scrim whose first stop is nearly opaque`; `scrim is absent (opacity 0) when collapsed`; D-pad: Left from content still expands and focuses the current section (existing test stays green).
- [ ] **Step 2:** Run `./flutter/bin/flutter test test/shell` — expect the new/updated tests FAIL.
- [ ] **Step 3:** Implement; widths flow to the page inset automatically (verify `grep -rn "72" lib/shell` for any literal copies of the old width and replace with the constant).
- [ ] **Step 4:** Run `test/shell`, `test/dpad`, `test/pages/home`, `test/widgets/home` — expect PASS.
- [ ] **Step 5:** Commit `feat(shell): rail without a panel, narrower`.

### Task 2: Hero fills the window and has a spotlight layout

**Files:**
- Modify: `lib/widgets/home/hero_banner.dart` (`HeroBanner`, `_heroHeight`, `HeroSlide` content overlay and poster card), `lib/pages/home/home_chrome_metrics.dart` only if the new height needs it
- Test: `test/widgets/home/hero_banner_test.dart`, `test/pages/home_hero_height_test.dart`

**Interfaces:**
- Produces: `HeroBanner({..., bool spotlight = false})` and `HeroSlide({..., bool spotlight = false})`. On pointer form factors (medium/expanded, window height >= 600) the normal band height becomes `(screenHeight * .9).clamp(500.0, 1200.0)` (VyseTV's), capped so the first rail still peeks; with `spotlight` the band height is the full available height (window height). In spotlight the poster card folds (width to 0 over `ZplayMotion.poster`), the content column aligns bottom-centre (`AnimatedAlign`, `ZplayMotion.heroMorph`, `ZplayMotion.emphasized`), the title/logo and metadata and action row are centred, and the left scrim gradient fades out (`TweenAnimationBuilder` t 0 -> 1, as VyseTV's `_Scrims`) while a soft radial pool appears under the centred text. A `HeroBanner` key-hint line is NOT added.

- [ ] **Step 1: Write failing tests**: `expanded form factor hero is 90% of the window height clamped 500..1200` (extend `home_hero_height_test`); `spotlight band is the full window height`; `spotlight centres the title and the action row and folds the poster` (compare title dx to band centre within 1 dp, poster width 0 after the morph); `leaving spotlight returns the poster and left alignment`; `no overflow at 1280x720 in both modes`; `television and phone ignore spotlight true` (layout unchanged).
- [ ] **Step 2:** Run them — expect FAIL.
- [ ] **Step 3:** Implement per Interfaces. Reuse the existing scrim and `_HeroPosterCard` fold logic; the text column's `maxWidth` stays the one-row-safe value from Stage 2b.
- [ ] **Step 4:** Run `test/widgets/home`, `test/pages/home`, `test/pages/home_hero_height_test.dart`, `test/widgets/responsive_home_test.dart`, `test/dpad`, `test/shell` — expect PASS.
- [ ] **Step 5:** Commit `feat(hero): window-height band and centred spotlight layout`.

### Task 3: Home spotlight state machine

**Files:**
- Modify: `lib/pages/home/home_page.dart` (scroll controller `_scrollController`, the list at ~L936, hero construction ~L795-820)
- Test: `test/pages/home/home_spotlight_test.dart` (create)

**Interfaces:**
- Consumes: `HeroBanner(spotlight:)` from Task 2.
- Produces in `_HomePageState`: `bool _spotlight`, `void _setSpotlight(bool)`, idle timer `_idleToSpotlight = Duration(seconds: 10)` re-armed by pointer move/down/scroll/key, `_lastExit` with a 600 ms cooldown. Entry: idle at top; scroll-up gesture at top (`ScrollDirection.forward` with offset <= 1) after cooldown. Exit: any downward wheel/trackpad scroll (`PointerScrollEvent` dy > 0, `PointerPanZoomUpdate`), vertical drag up on touch, Down or Escape/Back key, window narrowed to phone/TV form factor. While spotlight: list `NeverScrollableScrollPhysics`, rows wrapped in `IgnorePointer` + `ExcludeFocus` and faded (380 ms), page scrollbar hidden, focus moved to the hero Play if it was on a row.

- [ ] **Step 1: Write failing tests** (fake time with `tester.pump(Duration)`): `idle for 10 s at the top enters spotlight`; `moving the pointer re-arms the idle timer`; `scrolling down with the wheel leaves spotlight and the rows are interactive again`; `rows are ignored and unfocusable in spotlight`; `leaving then a scroll-up within 600 ms does not re-enter`; `scroll-up at the top after the cooldown enters`; `never enters on phone width or with remote input`; `resizing to phone width while in spotlight leaves it`; `Down key and Escape leave spotlight`; `scroll offset is 0 on leaving`.
- [ ] **Step 2:** Run them — expect FAIL.
- [ ] **Step 3:** Implement the state machine in `_HomePageState`, port VyseTV's `_onScroll`, `_armIdle`, `_setImmersive`, `_onKey` and `_FadeAway` logic (attribution header comment `// Spotlight adapted from VyseTV (GPL-3.0, Ayman)`), pass `spotlight: _spotlight` to the hero, and cancel timers in `dispose`.
- [ ] **Step 4:** Run `test/pages/home`, `test/widgets/home`, `test/dpad`, `test/shell`, then the full suite once (baseline 1540+) — expect PASS.
- [ ] **Step 5:** Commit `feat(home): spotlight mode`; add CHANGELOG and `docs/REDESIGN_DIRECTION.md` lines in the same commit.
