# ZPlay 2.0: porting VyseTV's experience layer (umbrella design)

Status: draft for approval. Each stage below gets its own brainstorm, design and plan before any code.

## Intent and why

ZPlay's TV navigation is painful, its UI has no design system (421 hardcoded colours, see
`docs/DESIGN_AUDIT.md`), and its player is less pleasant than VyseTV's. The owner uses VyseTV even on
PC. VyseTV (GPL-3.0, same as ZPlay, by Ayman) has solved all three well. We take its experience layer
and keep ZPlay's own product and services.

## Goals

- Remote/D-pad navigation on Android TV that is predictable everywhere (focus memory, Back steps out one level, player keys, text fields).
- One design system: tokens for colour, type, spacing, radius, motion, focus; a shared shell and hero; 10-foot and desktop layouts.
- A player UI at VyseTV's level: chrome, menus, chapters, skip buttons, subtitle sync, episode list, picture-in-picture/mini player.

## Non-goals / anti-goals

- No accounts, no server, no telemetry. ZPlay stays local-first. A basic sync feature may come later, separately.
- Dropped from VyseTV on purpose: Party (voice, friends, DMs, watch-together), account sync, official update server.
- Not a rebase onto VyseTV. ZPlay's own features stay: Cloudstream, books, calendar, collections, AI quiz, Arabic localisation, backup, profiles, Discord presence, extra anime/subtitle sources.
- Do not break working playback, addons or scrapers while restyling.
- Prefer deleting ZPlay's per-screen focus scaffolding (`SkipPageShellFocus`, back-claims, handover nodes, ad-hoc `FocusableCard` wiring) over adapting it. Less code is a goal.

## Constraints

- GPL-3.0 both sides: ported files keep Ayman's copyright header, and credit goes in README and About.
- Flutter pinned at 3.47.4 in our CI. Android TV (real hardware, ADB) is the main acceptance target.
- Work happens on the long-lived branch `feat/zplay-2.0`. No interim ZPlay releases or hotfixes are expected until 2.0 is ready, so stages do not need to ship on their own and old code can be deleted outright instead of kept behind adapters.

## Findings that drove the design

- VyseTV has a self-contained `lib/dpad` layer (~4.7k lines, 18 files). ZPlay has no equivalent.
- VyseTV's player is a native mpv surface behind Flutter. On Windows that needs a hash-pinned patched
  Flutter engine (flutter-plezy, DirectComposition), Flutter exactly 3.47.1, and a re-install script
  after any `flutter upgrade`. Android, Linux and Apple get mpv through other means.
  ZPlay's Windows CI uses stock Flutter 3.47.4.
- VyseTV's subtitle sync is tap-the-line-you-just-heard, not waveform auto-sync.
- ExoPlayer is not a ZPlay-only advantage: VyseTV has a deeper Exo/mpv native layer (88 Kotlin files).

## Approaches considered

- A. Port the experience layer into ZPlay in stages (**chosen**).
- B. Make VyseTV the base and re-home ZPlay's features (rejected: loses ZPlay's identity and its unique features, ties us to his architecture and engine).
- C. Stop ZPlay and use VyseTV (rejected: Cloudstream, localisation, books, collections, AI quiz, local-first have no equivalent).

Player sub-decision (**owner chose the better player; engine scope is my call**):
- P1. Port the player UI and behaviour onto our current engines (media_kit + ExoPlayer). No patched Flutter. Chosen first.
- P2. Also port the native mpv engine. Android first (no patched Flutter needed), Windows last or never
  (needs the patched engine). Revisit after the player UI lands, as its own project.

## Order of stages

1. **TV navigation.** Port `lib/dpad`, adopt its focus theme, rewire Home, Details, Browse, Search, Settings, then the player. Verify on the real TV with D-pad key events.
2. **Design system and shell.** Tokens, typography, shared components, the side rail and hero, replacing hardcoded colours screen by screen (most-seen screens first).
3. **Player UI.** Chrome, menus, chapters/skip, sync panel, episodes panel, mini player, on the current engines.
4. **Later, separate decisions:** native mpv engine (P2), Plex/Jellyfin/Emby, source hardening (DoH, relay), optional local-first sync.

Stage 2 comes after 1 because the focus theme is part of the dpad port and the TV is where it hurts most.

## Left to the builder

File-level mapping, how to keep ZPlay's `lib/pages` + `lib/services` layout while adopting VyseTV's pieces, the tokens' exact values, and the per-screen migration order inside each stage.

## Open items (not blocking stage 1)

- Does the uncommitted work in six widget files (settings, player speed menu/remote keys, anime slider) stay or get replaced by stage 1/2? Needs a look before stage 1 starts.
