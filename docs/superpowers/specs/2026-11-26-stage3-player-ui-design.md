# Stage 3: the VyseTV player UI on ZPlay's engines

Status: draft for approval. Parent: `2026-11-25-vysetv-experience-port-design.md` (stage 3). Branch `feat/zplay-2.0`.
Each sub-stage gets its own plan; nothing is built before this is approved.

## Intent and why

The owner finds VyseTV's player more polished. VyseTV's native-mpv engine is explicitly not being ported (parent spec,
decision P1: port the UI onto the current engines, media_kit + ExoPlayer). This stage ports the UI, and only the UI.

## What exists already (do not rebuild or regress)

- ZPlay's player is ~19.6k lines: `player_screen.dart` (5.8k, the controller) plus `lib/widgets/player/*` (top bar, transport,
  seek bar, speed/audio/subtitle/aspect menus, subtitle style modal, sub sync bar + text sync overlay, episodes panel, sources
  panel, skip button, volume control, remote keys, touch gestures).
- ZPlay is **ahead** of VyseTV on: stall recovery (25 s watchdog, "find best source", diagnostics), the subtitle style modal,
  and the `VideoEngine` abstraction (`services/player/engine/`). These must not regress.
- Skip segments exist (`SkipSegmentsService`, `player_skip_button`). Stage 1 already put the player on the shared D-pad layer.
- VyseTV's UI widgets (`lib/screens/player/player_chrome.dart`, `player_menus.dart`, `player_episodes.dart`,
  `subtitle_sync_panel.dart`) take plain Dart data and callbacks and are mostly engine-free; the engine coupling lives in its
  4.8k-line `player_page.dart`, which is not portable.

## Goals (ranked by user-visible value; each is a sub-stage)

1. **3a Chrome and scrub rail.** VyseTV's rail look: custom-painted scrub rail with hover/drag bubble, chapter ticks and
   captions, the minimal bottom dock and top "now playing" strip, auto-hide behaviour on the Stage 2 motion vocabulary
   (`ZplayMotion`, reduced motion respected). Chapters shown when the engine provides them; the rail works without them.
2. **3b Unified side panel.** One panel with tabs and slide transitions (Speed, Audio, Subtitles, Sources, Episodes) replacing
   today's separate menus, built from VyseTV's `PlayerPanel`/`MenuRow`/`MenuSegments`/`MenuStepper`/`MenuToggle` look. Existing
   panels' behaviour is kept; they are re-skinned and re-hosted, not rewritten.
3. **3c Up next.** The `UpNextCard` with edge-trace countdown near the end of an episode, hooked to the existing episodes
   resolution, with an Autoplay setting and Cancel/Play-now actions (D-pad reachable).
4. **3d Chapters data.** Chapter list from mpv (`chapter-list`) via media_kit and from ExoPlayer (Kotlin bridge `getChapters`
   or container parsing); feeds 3a's rail and skip classification where intro/outro markers are not otherwise available.
5. **3e Cue-list subtitle sync.** VyseTV's `SubtitleSyncPanel` as an addition to (not a replacement of) the existing sync tools,
   fed by the current subtitle text and position.

## Deferred (own projects, not in this stage)

- Mini player / PiP (hard: needs a persistent engine owner outside the route plus Media3 PiP in `ExoPlayerBridge.kt`).
- Anime4K/ArtCNN shaders and ambient lighting (mpv-only; first check whether the media_kit fork exposes `glsl-shaders`).
- Refresh-rate/display matching and external-player handoff (platform channels).
- Native mpv engine (parent spec: revisit after the UI lands).

## Non-goals

- No new account, server or telemetry feature; no Party.
- Do not copy VyseTV's native-surface/hole-punch approach or its `pz.Player` coupling.
- Do not rewrite `player_screen.dart`; extract and re-host widgets, keep the controller logic.

## Constraints

- GPL-3.0 attribution headers for anything lifted from VyseTV; credit already in README/About.
- TV remote is the main target: every control reachable by D-pad, Back steps out one level, Stage 1 player key behaviour
  (`player_remote_keys`) unchanged unless a task says so. Verify on the emulator; real-TV acceptance still pending.
- Reduced motion and `SurfaceBudget` respected; chrome auto-hide must not cost frames on 4K surfaces.
- Both engines keep working: Media3 (http) and mpv/media_kit (torrents, live, forced-mpv). Features degrade (no chapters) rather than break.
- Never run `dart format` over `lib`.

## Approach and order

Order 3d before 3a is tempting but 3a stands alone (chapters optional), so: 3a, 3b, 3c, 3d, 3e. 3a first because it is the
most visible change and the frame everything else sits in. Each sub-stage ships behind no flag (deletion-first: old widgets are
removed as replaced).

## Left to the builder

Exact paint values of the rail, tab order and icons in the panel, bubble content, countdown length (start from VyseTV's),
file layout under `lib/widgets/player/`, test layout.

## Open items

- Does the Kotlin ExoPlayer bridge already expose chapter metadata? (decides 3d's size)
- Real-TV acceptance for the player chrome and panel focus waits for the TV.
