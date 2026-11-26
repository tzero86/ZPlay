# Stage 2: the VyseTV look (rail, hero, motion, quick play)

Status: draft for approval. Parent: `2026-11-25-vysetv-experience-port-design.md` (stage 2). Branch `feat/zplay-2.0`.
Each sub-stage gets its own plan; nothing is built before this is approved.

## Intent and why

The owner prefers VyseTV's feel even on PC. What stands out, in their words: the general look, **full
high-resolution hero images**, a **polished minimalist menu that stays out of the way**, **polished
scroll animations**, and a **simplified path closer to "click play and watch"**.

## What exists already (do not rebuild)

- A token system: `lib/services/theme/design_tokens.dart` (`ZplayTokens`, `ZplaySpacing`, `ZplayRadius`,
  `ZplayType`, `ZplayMotion`, `ZplayOpacity`), read by ~129 files. Remaining hardcoded colours are mostly
  provider brands, pure black and scrims; they are not the problem.
- `HeroArtQuality` already rejects hero art under 1280 px wide (1.6.26).
- `BestSourceFinder` (`lib/services/stream/best_source_finder.dart`) exists, used only by the player's stall recovery.
- The shell is `lib/shell/app_shell.dart` + `shell_rail.dart` (a floating top capsule on tablet/desktop/TV,
  a bottom bar on phones) and pages publish actions to it (`AppShellController.pageActions`).
- `docs/REDESIGN_DIRECTION.md` phase 5 ("identity: palette presets should change only the accent") never landed.

## Goals

1. **Rail:** a left icon rail, collapsed by default (about 72 dp), that takes no vertical space so the hero runs full-bleed.
   TV: Left from content expands it and focus lands on the current section; Right/Back collapses. Desktop: hover
   expands. Phones keep the bottom bar.
2. **Hero:** full-resolution art (request TMDb `original`/the largest still that passes `HeroArtQuality`, decode at the
   window's real size), VyseTV's staging: poster card beside the backdrop, slow drift, backdrop cross-fade, text
   swapping in, Play / add / info row.
3. **Motion:** one motion vocabulary (durations, curves, stagger) applied to hero changes, rail expand, row/page
   entrances and focus; calm on low-end devices (existing `surface_budget`/reduced-motion switches respected).
4. **Quick play:** hero Play can go straight to the best source. A setting "Quick play" (default off for existing
   installs, on for new ones); the full sources list stays one button away and is the automatic fallback when no
   source qualifies. Reuses `BestSourceFinder` and the owner's autoplay order idea.
5. Finish phase 5 identity where it is cheap: palette presets change the accent only.

## Non-goals / anti-goals

- No new account, server or telemetry feature. No Party.
- Not a rewrite of every page's layout: pages keep their content; they gain the new frame.
- Do not lose features the top bar carries today (Search, Live TV, fullscreen, page actions such as quiz/calendar):
  they move, they are not removed.
- Anti-goal: a rail that costs TV users extra presses on common paths, or that hides where you are.

## Constraints

- GPL-3.0 attribution for anything ported from VyseTV (headers kept, credit in README/About).
- Android TV remote is the main target; verify on the emulator now and the real TV when available (Stage 1 Task 11 is still open).
- Work stays on `feat/zplay-2.0`; deleting the old top-bar code is preferred over keeping both.

## Approaches considered

- Menu: **A. left icon rail, collapsed (chosen by the owner)**; B. keep the top capsule and auto-hide on scroll (rejected: still takes the top of the hero).
- Order: rail, then hero, then motion, then quick play (the rail changes the page frame every later piece sits in).

## Sub-stages (each its own plan)

- 2a Rail and shell frame (replaces the top capsule; page insets, TV focus rules, page actions move).
- 2b Hero (art pipeline + staging).
- 2c Motion vocabulary and applying it.
- 2d Quick play (setting, auto-pick, fallbacks, tests).
- 2e Palette presets = accent only (small).

## Left to the builder

Rail visuals (icon set, selected pill, expand width), exact motion numbers (start from VyseTV's: hero morph 720 ms,
backdrop fade 500-1000 ms, poster 600 ms, `Curves.easeInOutCubic`), where page actions live in the rail, per-form-factor
details, and test layout.

## Open items

- Real-TV acceptance for the rail (focus entry/exit) waits for the TV.
