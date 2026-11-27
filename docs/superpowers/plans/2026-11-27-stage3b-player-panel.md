# Stage 3b Unified Player Side Panel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> **Model guidance:** implementers and reviewers use **sonnet** by default. Use **haiku** for mechanical edits (l10n keys, call-site renames, deleting dead code, docs). Use **opus** only for the two tasks flagged **[COMPLEX]**: Task 4 (Sources and Episodes re-host) and Task 5 (wiring and focus return).

**Goal:** Replace the player's six separate overlays (speed, audio, subtitle, aspect menus, the Sources panel and the Episodes panel) with one tabbed side panel in VyseTV's look, with slide transitions between tabs, without losing any behaviour, callback, focus stop or engine path those overlays have today. Fix the open bug where closing a dock menu leaves focus on the top strip.

**Architecture:** Re-skin and re-host, not rewrite. The existing menu widgets keep their classes, files and callbacks. Each gains an optional `hosted` parameter (default `false` until Task 5) that drops its own glass card, fixed width, header and Close button and returns just its body, so the panel supplies the chrome. A small widget kit (`PanelRow`, `PanelSegments`, `PanelStepper`, `PanelToggle`, `PanelCaption`), lifted in look from VyseTV `lib/screens/player/player_menus.dart` (`MenuRow`, `MenuSegments`, `MenuStepper`, `MenuToggle`, `MenuCaption`, `MenuSlide`, `PlayerPanel`, `PanelFit`), replaces the ad-hoc option rows (`PlayerMenuOption`, `PlayerMenuHeader`) inside the panes. One `PlayerPanelController` (a `ChangeNotifier`) owns "which tab is open" and the opener's focus, and replaces `_activeMenu` (except the style modal), `_showEpisodesPanel` and `_showSourcesPanel` in `player_screen.dart`. The screen keeps its focus helpers (`_focusOverlayEntry`, `_overlayHasFocus`, `_closeOverlaysAndRefocus`) and points them at the one panel anchor. Dock tools, top-strip More items and stall actions call `controller.open(tab)`.

**Tech Stack:** Flutter (`./flutter/bin/flutter`), the root D-pad layer (`lib/dpad`, `FocusableInkWell`, `FocusableCard`), `ZplayMotion` / `SurfaceBudget` (`lib/services/theme/design_tokens.dart`, `lib/services/layout/surface_budget.dart`), `PlayerTheme` and `player_glass.dart`, `flutter gen-l10n` (`lib/l10n/app_en.arb`, `app_ar.arb`).

**Spec:** `docs/superpowers/specs/2026-11-26-stage3-player-ui-design.md` (goal 2, "3b Unified side panel"; constraints section). Builds on Stage 3a (`docs/superpowers/plans/2026-11-26-stage3a-player-chrome.md`).

## Global Constraints

- GPL-3.0: every file holding code lifted from VyseTV starts with `// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_menus.dart` (house style, see `lib/dpad/dpad_host.dart:1`).
- Existing public widget names, files and constructor parameters stay (`PlayerSpeedMenu`, `PlayerAudioMenu`, `PlayerSubtitleMenu`, `PlayerAspectMenu`, `PlayerSourcesPanel`, `PlayerEpisodesPanel`, `PlayerSubStyleModal`, `SubSyncBar`, `TextSyncOverlay`). Only optional parameters are added. Behaviour, callbacks and the strings tests key on do not change.
- D-pad contract: `lib/widgets/player/player_remote_keys.dart` is not edited. Back steps out one level (sub-state, then the panel, then the chrome, then the player). Opening the panel moves focus into it; closing it returns focus to the control that opened it. While open, the HUD is outside the focus traversal (`ExcludeFocus`) as today.
- Not regressed: stall overlay and its "Find another source" action (`PlayerLoadingOverlay`, `_stallActionFocusNode`), the subtitle style modal (`player_sub_style_modal.dart`), `SubSyncBar`, `TextSyncOverlay`, `PlayerSkipButton`, the volume HUD, and both engines (Media3 for http; mpv/media_kit for torrents, live and forced-mpv). No engine code is touched.
- The panel is a right-edge panel over the picture on every form factor (full height on TV and wide windows, edge to edge above the dock on a portrait phone, per `PanelFit`'s three cases). The picture is never resized.
- Tabs, in order: Speed, Audio, Subtitles, Sources, Episodes, Picture. Picture holds what `PlayerAspectMenu` holds today (fit, subtitle size) so the aspect dock tool keeps a home. Episodes is absent when the title has no `videos`. A control that does not apply to the current engine (for example audio delay on Media3, see the note in the audio `onDelayChanged` call site) keeps today's behaviour and is not hidden.
- Motion: tab slide and panel entry go through `ZplayMotion.of(context, d)`; reduced motion collapses them to zero and the state change still happens. No animation runs while the panel is closed.
- Every new string goes through l10n (`app_en.arb`, `app_ar.arb`); the panel mirrors in RTL, the media timeline does not.
- Never run `dart format` over `lib`. Tests run with `./flutter/bin/flutter test <path>`. `PlayerScreen` cannot be pumped (it owns a media_kit `Player`), so screen wiring is tested by mounting the real panel and panes inside a mirrored page skeleton, as `test/player_menu_overlay_focus_test.dart` does.

## Review Focus

1. **Focus lost or misplaced when the panel closes or a pane unmounts.** A tab switch disposes the focused row, a closing panel disposes everything, and a closing sub-state (style modal, sync bar) can race the HUD's `ExcludeFocus` lifting. The ring must land on the opener (dock tool, top-strip item, stall action) after the frame the HUD is re-included, never on the top strip and never on nothing. Covered by Task 1 `closing returns focus to the opener`, Task 5 `closing each dock tool's tab lands on that tool` and `a closed tool that is gone falls back to the play key`.
2. **Back stepping the wrong number of levels.** Back in a sub-state (style modal, a text field) must close only that; Back in the panel closes only the panel; the next Back hides the chrome. Task 5 `Back walks modal, panel, chrome in order`.
3. **Stall recovery regressing.** A stalled stream opens Sources from the stall overlay (the `_showSourcesPanel = true` call sites near lines 1402, 2037 and 2872 of `player_screen.dart`), with `errorMessage` and a cached list, and must work while `_isLoading` is true. The Sources tab must open at once, not wait for the chrome, and picking a source must still call `_playNewSource` and abandon the resume chain. Task 4 `a stalled open shows the error message and the cached sources` and Task 5 `the stall action opens the Sources tab while loading`.
4. **Panes losing state or refetching on tab switch.** Sources scraping, the Episodes scroll position and season selection, and the subtitle search results live in the pane's `State`; sliding away disposes it. Re-visiting must not restart a scrape or lose the list (use the existing `_cachedSourcesByEpisode`, and keep Episodes' selected season in the controller). Task 4 `leaving and returning to Sources does not refetch when cachedSources is set` and `Episodes keeps its season when revisited`.
5. **Overflow and unreachable rows at TV and phone sizes.** 960x540 TV, 360x640 phone, a landscape phone under 520 dp tall, 200% text scale, and Arabic. The 935-line Episodes list and the 1383-line subtitle menu are the likely offenders: a row clipped under the tab strip, a footer button below the fold with no scroll to it, a nested scroll that eats Down. Tests in Tasks 1, 3 and 4 pump each size and walk Down from the tab strip to the last row with real key events.

---

### Task 1: Panel shell, tabs, slide transition and the menu kit

**Files:**
- Create: `lib/widgets/player/player_panel.dart` (`PlayerPanelTab`, `PlayerPanel`, `PanelSlide`, `panelWidthFor`)
- Create: `lib/widgets/player/player_panel_kit.dart` (`PanelRow`, `PanelSegments<T>`, `PanelStepper`, `PanelToggle`, `PanelCaption`)
- Create: `lib/widgets/player/player_panel_controller.dart` (`PlayerPanelController`)
- Modify: `lib/l10n/app_en.arb`, `lib/l10n/app_ar.arb` (tab labels `playerPanelSpeed`, `playerPanelAudio`, `playerPanelSubtitles`, `playerPanelSources`, `playerPanelEpisodes`, `playerPanelPicture`, `playerPanelClose`; regenerate `lib/l10n/generated`)
- Test: `test/widgets/player_panel_test.dart`, `test/widgets/player_panel_kit_test.dart`, `test/widgets/player_panel_controller_test.dart`

**Interfaces:**
- Consumes: `FocusableInkWell`, `FocusableCard`, `PlayerTheme`, `ZplayMotion`, `ZplayType`, `ZplaySpacing`, `ZplayRadius`, `FormFactorService`.
- Produces:
  - `enum PlayerPanelTab { speed, audio, subtitles, sources, episodes, picture }` with `String label(BuildContext)` and `IconData icon`.
  - `class PlayerPanelController extends ChangeNotifier`: `PlayerPanelTab? get tab`, `bool get isOpen`, `void open(PlayerPanelTab tab, {FocusNode? opener})`, `void select(PlayerPanelTab tab)` (switch while open, opener unchanged), `void close()`, `FocusNode? takeOpener()` (returns and clears the node captured at open; `open` with no `opener` captures `FocusManager.instance.primaryFocus`), `int? episodesSeason` (kept across tab visits).
  - `PlayerPanel({Key? key, required PlayerPanelController controller, required Widget Function(BuildContext, PlayerPanelTab) paneBuilder, required Set<PlayerPanelTab> tabs, String? heading, String? subheading, required VoidCallback onClose})`: the right-edge shell. Header (heading, subheading, Close button), a tab strip in `PlayerPanelTab` order filtered by `tabs`, then `PanelSlide` over the pane.
  - `PanelSlide({required int index, required Widget child})`: lifted from `MenuSlide`; direction follows the index change; duration `ZplayMotion.of(context, 280ms)`.
  - `double panelWidthFor(Size box)`: VyseTV's `sideMenuWidth` rule, `min(460, max(360, width * .41))`, full width minus 20 below 640 dp.
  - Kit: `PanelRow({required String label, String? value, IconData? icon, bool selected = false, required VoidCallback onTap})`, `PanelSegments<T>({required List<(T, String)> options, required T value, required ValueChanged<T> onChanged})`, `PanelStepper({required String label, required String valueText, required VoidCallback onMinus, required VoidCallback onPlus, VoidCallback? onReset})`, `PanelToggle({required String label, required bool value, required ValueChanged<bool> onChanged})`, `PanelCaption(String text)`. Interactive kit widgets are focus stops with 44 dp minimum targets.

Focus rules decided here: on open, the first focus stop is the selected tab in the strip; Down goes from the strip into the pane's first row; Up from the pane's first row returns to the strip; Left and Right on the strip move between tabs and select the focused tab as it gains focus (no separate activate), so the pane follows the ring; Back is not handled by the panel (the screen owns it). `PanelSegments` and `PanelStepper` consume Left and Right only when focused and never trap Up or Down.

- [ ] **Step 1: Write failing controller tests** in `test/widgets/player_panel_controller_test.dart`: `open sets the tab and notifies once`, `select while open changes the tab and keeps the opener`, `close clears the tab and notifies`, `takeOpener returns the node focused at open and clears it`, `open with an explicit opener prefers it`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/widgets/player_panel_controller_test.dart`. Expected: FAIL (file not found).
- [ ] **Step 3: Implement** `PlayerPanelController` and `PlayerPanelTab`. Run again. Expected: PASS.
- [ ] **Step 4: Write failing kit tests** in `test/widgets/player_panel_kit_test.dart`: `PanelRow taps and shows a check when selected`, `PanelSegments moves with Left and Right and commits on Enter`, `PanelStepper minus and plus call back and Up and Down leave it`, `PanelToggle flips on Enter`, `kit controls are at least 44 dp tall`, `kit controls are reachable by arrow keys in a column`.
- [ ] **Step 5: Implement** the kit in `player_panel_kit.dart` (lift the look from `MenuRow`, `MenuSegments`, `MenuStepper`, `MenuToggle`, `MenuCaption`; focus via the existing focusable widgets). Run. Expected: PASS.
- [ ] **Step 6: Add l10n keys** (en and ar), run `./flutter/bin/flutter gen-l10n`.
- [ ] **Step 7: Write failing shell tests** in `test/widgets/player_panel_test.dart`, hosted in `MaterialApp` with l10n at 960x540 and 360x640: `opening puts the ring on the selected tab`, `Right on the strip selects the next tab and the pane follows`, `Down from the strip enters the pane and Up returns`, `the tab strip omits tabs not in the set`, `a slide direction follows the tab index`, `reduced motion switches panes with no transition frames`, `closing returns focus to the opener`, `the panel is a right-edge box of panelWidthFor and never resizes the page`, `at 200 percent text the last row is reachable by Down`, `in RTL the close button is on the left and the tab order mirrors`.
- [ ] **Step 8: Implement** `PlayerPanel`, `PanelSlide` and `panelWidthFor`. Run the three new files. Expected: PASS.
- [ ] **Step 9: Run the unchanged suites** `./flutter/bin/flutter test test/player_menu_overlay_focus_test.dart test/widgets/player_dock_test.dart test/widgets/player_top_strip_test.dart`. Expected: PASS (nothing is wired yet).
- [ ] **Step 10: Commit** `feat(player): tabbed side panel shell, menu kit and panel controller`.

**Existing tests that stay green:** all (no existing file changes except the ARBs). **D-pad verification:** the shell tests drive real `LogicalKeyboardKey` events through the focus tree, with no `requestFocus` shortcuts.

---

### Task 2: Speed, Audio and Picture panes

**Files:**
- Modify: `lib/widgets/player/player_speed_menu.dart`, `lib/widgets/player/player_audio_menu.dart`, `lib/widgets/player/player_aspect_menu.dart` (add `hosted`, re-skin rows with the kit)
- Test: `test/widgets/player_panes_basic_test.dart`

**Interfaces:**
- Consumes: Task 1 kit and `PlayerPanel`.
- Produces: `hosted` (`bool`, default `false`) on `PlayerSpeedMenu`, `PlayerAudioMenu`, `PlayerAspectMenu`. When `true` the widget returns only its body (no glass card, header, fixed width or Close button); the panel owns closing. Constructors otherwise identical: `PlayerSpeedMenu({currentRate, onRateSelected, onClose})`, `PlayerAudioMenu({audioTracks, selectedIndex, delaySec, onTrackSelected, onDelayChanged, onClose})`, `PlayerAspectMenu({currentFit, subtitleScale, onFitSelected, onSubtitleScaleChanged, onClose})`. Speed presets become `PanelSegments` or `PanelRow`s with exactly today's rates (read them from the file); Audio tracks are `PanelRow`s with the check on the selected one and delay is a `PanelStepper` with reset; Picture's fit options are `PanelRow`s and subtitle size a `PanelStepper`.

- [ ] **Step 1: Write failing tests** in `test/widgets/player_panes_basic_test.dart`: `speed pane lists every rate the old menu did and selecting one calls onRateSelected`, `speed pane marks the current rate`, `audio pane lists tracks and selecting calls onTrackSelected with the track index`, `audio pane delay stepper calls onDelayChanged with the same step the old menu used`, `audio pane with no tracks shows the existing empty state`, `picture pane fit options call onFitSelected for each fit the old menu had`, `picture pane subtitle size steps call onSubtitleScaleChanged`, `hosted panes have no Close button and no fixed width`, `unhosted panes still render as before`, `each pane is walkable top to bottom by Down at 960x540 and 360x640`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/widgets/player_panes_basic_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** `hosted` and the kit re-skin in the three files, keeping every callback and value.
- [ ] **Step 4: Run** the new test plus `test/player_menu_overlay_focus_test.dart test/player_transport_focus_test.dart test/widgets/player_and_watch_affordance_test.dart`. Expected: PASS (the unhosted path is unchanged).
- [ ] **Step 5: Commit** `feat(player): speed, audio and picture panes on the panel kit`.

**Existing tests that stay green:** `player_menu_overlay_focus_test.dart` (its speed and audio specs mount the unhosted menus). **D-pad verification:** the walk test uses key events; Left/Right on the stepper adjusts, Up/Down leave it.

---

### Task 3: Subtitles pane

**Files:**
- Modify: `lib/widgets/player/player_subtitle_menu.dart` (add `hosted`, re-skin with the kit; no logic moves)
- Modify: `lib/widgets/player/player_sub_style_modal.dart` only to accept an optional `FocusNode? returnFocus` it requests on close (default null, today's behaviour)
- Test: `test/widgets/player_subtitles_pane_test.dart`

**Interfaces:**
- Consumes: Task 1 kit.
- Produces: `PlayerSubtitleMenu(..., bool hosted = false)`; all existing callbacks unchanged: `onSelectVariant`, `onSelectEmbedded`, `onToggleOff`, `onOpenSyncBar`, `onOpenStyleBar`, `onOpenTextSync`, `onClose`. The three entry points (Sync, Style, Speech sync) stay as `PanelRow`s in a "Tools" group at the pane's top so a remote reaches them without walking the whole subtitle list. The Refresh/search action keeps its place (it was the first focus stop of the old header; hosted, it is the first row under the strip). Subtitles on/off becomes a `PanelToggle` calling what the old switch calls.

Algorithm note (not determined by the code): the subtitle list is long (grouped by language, many variants). Hosted, it is one scrollable column inside the panel's pane. The pane scrolls the focused row into view on D-pad traversal (`Scrollable.ensureVisible` on focus) and must not nest a second scroll view inside the panel's, or Down stalls at the inner list's end.

- [ ] **Step 1: Write failing tests** in `test/widgets/player_subtitles_pane_test.dart`: `hosted pane lists embedded tracks then groups and selecting calls the matching callback`, `the off toggle calls onToggleOff`, `Sync, Style and Speech sync rows call onOpenSyncBar, onOpenStyleBar, onOpenTextSync`, `Down from the tab strip reaches the Tools rows before the list`, `walking Down through 60 variants scrolls the focused row into view and reaches the last`, `a hosted pane has one Scrollable, not two`, `the empty state and the loading state still render`, `style modal restores focus to returnFocus on close`, `at 360x640 and 200 percent text no row overflows`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/widgets/player_subtitles_pane_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the hosted body and the `returnFocus` hook.
- [ ] **Step 4: Run** the new test plus `test/player_menu_overlay_focus_test.dart` (subtitle spec) and any test that finds `PlayerSubStyleModal`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(player): subtitles pane on the panel kit, style modal can return focus`.

**Existing tests that stay green:** the subtitle spec in `player_menu_overlay_focus_test.dart` (unhosted). **D-pad verification:** the long-list walk test; modal focus return pinned by its own test.

---

### Task 4: Sources and Episodes panes [COMPLEX]

**Files:**
- Modify: `lib/widgets/player/player_sources_panel.dart` (865 lines) and `lib/widgets/player/player_episodes_panel.dart` (935 lines): add `hosted`, drop their scrim, full-height card and own header when hosted; keep all fetch, filter, sort, cache and focus logic
- Modify: `lib/widgets/player/player_episodes_panel.dart` to take `int? initialSeason` and `ValueChanged<int>? onSeasonChanged`
- Test: `test/widgets/player_sources_episodes_panes_test.dart`; add a hosted case to `test/widgets/player_sources_panel_smoke_test.dart` without changing its existing cases

**Interfaces:**
- Consumes: Task 1 shell and controller (`episodesSeason`), `StreamSource`, `Video`, `MovieDetail`.
- Produces: `PlayerSourcesPanel(..., bool hosted = false)` and `PlayerEpisodesPanel(..., bool hosted = false, int? initialSeason, ValueChanged<int>? onSeasonChanged)`; all existing parameters stay (`episode`, `detail`, `currentAddonName`, `errorMessage`, `cachedSources`, `onSourcesLoaded`, `onPlaySource`, `onBackToEpisodes`, `showBackToEpisodes`, `onClose`; `videos`, `currentEpisode`, `onEpisodeSelected`, `onClose`). Hosted, "Back to episodes" stays a visible action and the screen maps its callback to `controller.select(episodes)`; the panes' own header Close is dropped. Both panes size to the panel width (360 to 460 dp, or phone full width): any hard-coded width or multi-column layout in either file is replaced by one that collapses to one column at panel width.

- [ ] **Step 1: Write failing tests** in `test/widgets/player_sources_episodes_panes_test.dart`: `a stalled open shows the error message and the cached sources`, `picking a source calls onPlaySource with the source and the episode`, `leaving and returning to Sources does not refetch when cachedSources is set`, `Back to episodes is shown only when showBackToEpisodes and calls onBackToEpisodes`, `Episodes keeps its season when revisited`, `choosing an episode calls onEpisodeSelected`, `the current episode is focused and scrolled into view on open`, `walking Down from the tab strip reaches the last source and the last episode at 960x540 and 360x640`, `a hosted pane has no scrim and no Close button`, `no overflow at 200 percent text`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/widgets/player_sources_episodes_panes_test.dart`. Expected: FAIL.
- [ ] **Step 3: Read both files in full** and list every width constant, every `FocusNode` they create, any dependency on the screen's `_focusOverlayEntry` document-order walk, and every callback that `_playNewSource`, `_onEpisodeChosen` and `_onBackToEpisodes` rely on. Put the list in the task report. Landing on the current episode or the first source (which the panes already arrange) must survive when the screen opens them at an inner target.
- [ ] **Step 4: Implement** `hosted` in both files and the season hooks.
- [ ] **Step 5: Run** the new test plus `./flutter/bin/flutter test test/widgets/player_sources_panel_smoke_test.dart test/widgets/player_stall_find_source_test.dart test/widgets/player_stall_diagnostic_action_test.dart test/widgets/player_loading_overlay_test.dart`. Expected: PASS.
- [ ] **Step 6: Commit** `feat(player): sources and episodes panes hosted in the panel, season kept`.

**Existing tests that stay green:** `player_sources_panel_smoke_test.dart`, both stall tests, `player_loading_overlay_test.dart`. **D-pad verification:** the walk tests; the stall tests prove the stall-action path is untouched.

---

### Task 5: Wire the panel into the player screen and fix focus return [COMPLEX]

**Files:**
- Modify: `lib/pages/player/player_screen.dart` (the overlay block around lines 4480 to 5060, `_toggleMenu`, `_openSourcesPanel`, `_toggleEpisodesPanel`, `_onEpisodeChosen`, `_onBackToEpisodes`, `_playNewSource`, `_overlayHasFocus`, `_overlayIsOpen`, `_closeOverlaysAndRefocus`, `_lockPlayer`, and the stall call sites near lines 1402, 2037 and 2872)
- Modify: `lib/widgets/player/player_speed_menu.dart`, `player_audio_menu.dart`, `player_subtitle_menu.dart`, `player_aspect_menu.dart`, `player_sources_panel.dart`, `player_episodes_panel.dart`, `player_menu_rows.dart` (delete the unhosted path and the `hosted` flag, and `PlayerMenuHeader` and `PlayerMenuOption` once nothing else uses them; grep first)
- Modify: `test/player_menu_overlay_focus_test.dart` (mirror the new skeleton)
- Test: `test/widgets/player_panel_wiring_test.dart`

**Interfaces:**
- Consumes: Tasks 1 to 4.
- Produces in `_PlayerScreenState`: `final PlayerPanelController _panel`; `_activeMenu` shrinks to the style modal only (a `_showStyleModal` bool is allowed); `_showEpisodesPanel` and `_showSourcesPanel` are removed. `_overlayIsOpen` is `_panel.isOpen || _showStyleModal || _showSubSyncBar || _showTextSyncOverlay`. `void _togglePanel(PlayerPanelTab tab, {FocusNode? opener})` and `void _closePanel()`. Dock `onToggleSpeedMenu`, `onToggleAudioMenu`, `onToggleSubtitleMenu`, `onToggleAspectMenu`, the dock Episodes and Sources pills and the top strip More items all call `_togglePanel(tab, opener: <that control's node>)`. Calling the open tab's entry again closes the panel (as `_toggleMenu` does now); calling another tab's entry while open `select`s it and keeps the original opener. One anchor key `_panelKey` replaces `_episodesPanelKey` and `_sourcesPanelKey` and the menu use of `_activeMenuKey`; the style modal keeps `_activeMenuKey`.

Decisions: the style modal stays a separate overlay above the panel; while it is open the panel stays mounted but out of focus (`ExcludeFocus`), and closing it returns focus to the Style row via `returnFocus`. Sync bar and text sync close the panel as they close the menu today, and their close returns focus to the Subtitles dock tool (the opener) instead of the play key. The stall actions and `_isLoading` paths open Sources directly with `_sourcesEpisode`, `errorMessage` and the cache as now, and force `_showControls = true`.

Focus-return fix (the open 3a bug: closing a dock menu puts the ring on the top strip; log "Go Back: no primary focus"). Start with a failing test and a diagnosis, not a guess. Candidate causes, tested in order: (a) `_focusHudEntry` runs in the frame the HUD is still under `ExcludeFocus`, so the request is dropped and the D-pad rescue picks the geometrically nearest node (the top strip); (b) the focused node is disposed with the overlay before any new focus is requested, so Back arrives with no primary focus; (c) `_focusHudEntry` always targets the play key and never the opener. The fix: `_closePanel` takes `_panel.takeOpener()` before its `setState`, and after the frame in which `_overlayIsOpen` is false requests focus on the opener if it is attached and `canRequestFocus`, else the dock tool for that tab (3a's `PlayerTransport` exposes tool nodes; if not, add optional `FocusNode` parameters for them), else `_focusHudEntry`. Pointer devices are unaffected (the `!FormFactorService.hasRemoteInput` early return stays).

- [ ] **Step 1: Write failing wiring tests** in `test/widgets/player_panel_wiring_test.dart`, with a mirrored skeleton (real `PlayerTransport`, `PlayerTopBar`, `PlayerPanel` and panes; the screen's `ExcludeFocus` gate, `PopScope` and focus walk copied as the existing overlay test does): `each dock tool opens the panel on its own tab`, `the Episodes and Sources pills open their tabs`, `the top strip More items open their tabs`, `pressing an open tool's key again closes the panel`, `pressing another tool while open switches tab and keeps the first opener`, `opening puts the ring on the selected tab`, `the HUD is outside the focus traversal while open`, `closing each dock tool's tab lands on that tool`, `a closed tool that is gone falls back to the play key`, `closing never lands on the top strip`, `Back walks modal, panel, chrome in order`, `Back in Sources opened from a stall closes the panel only`, `the stall action opens the Sources tab while loading`, `Style opens over the panel and closing it focuses the Style row`, `Sync closes the panel and returns focus to the Subtitles tool`, `a tap on the scrim closes the panel`, `reduced motion opens with no transition frames`.
- [ ] **Step 2: Run** `./flutter/bin/flutter test test/widgets/player_panel_wiring_test.dart`. Expected: FAIL.
- [ ] **Step 3: Reproduce the focus bug** with `closing never lands on the top strip` against the current `_toggleMenu` ordering, and record which of (a), (b), (c) holds in the task report (use `superpowers:systematic-debugging`).
- [ ] **Step 4: Implement** the controller wiring, the opener capture and the post-frame restore. Replace the six overlay blocks with one `PlayerPanel` host, one scrim and one `_panelKey` anchor; update `_overlayHasFocus`, `_overlayIsOpen`, `_closeOverlaysAndRefocus`, `_lockPlayer`, `_playNewSource`, `_onEpisodeChosen`, `_onBackToEpisodes` and the stall call sites. Keep `_cachedSourcesByEpisode` and the `_abandonResumeChain` calls where they are.
- [ ] **Step 5: Delete** the unhosted paths, the `hosted` flags and the dead header and option widgets (grep each name first; haiku may do this step).
- [ ] **Step 6: Update** `test/player_menu_overlay_focus_test.dart` to mount the real `PlayerPanel` host for its three contracts (opening moves the ring in; the HUD leaves the traversal; Back closes only the panel and returns the ring), keeping the TV canvas constants.
- [ ] **Step 7: Run** `./flutter/bin/flutter analyze` (no new issues) and `./flutter/bin/flutter test test/player_menu_overlay_focus_test.dart test/player_transport_focus_test.dart test/player_touch_gesture_test.dart test/widgets/player_dock_test.dart test/widgets/player_top_strip_test.dart test/widgets/player_chrome_fade_test.dart test/widgets/player_seek_bar_rail_test.dart test/widgets/player_loading_overlay_test.dart test/widgets/player_stall_find_source_test.dart test/widgets/player_stall_diagnostic_action_test.dart test/widgets/player_sources_panel_smoke_test.dart test/widgets/player_and_watch_affordance_test.dart test/player_theme_token_bridge_test.dart test/services/player` plus the new files from Tasks 1 to 5. Expected: PASS.
- [ ] **Step 8: Commit** `feat(player): one tabbed panel replaces the separate menus, focus returns to the opener`.

**Existing tests that stay green:** every file listed in Step 7; `player_menu_overlay_focus_test.dart` is rewritten but keeps its three contracts. **D-pad verification:** the wiring tests drive real key events through the mirrored skeleton; emulator confirmation is Task 6.

---

### Task 6: Emulator and desktop verification, docs, memory

**Files:**
- Modify: `docs/superpowers/specs/2026-11-26-stage3-player-ui-design.md` (mark 3b done under goals; note any deviation)
- Create: `.superpowers/sdd/2026-11-27-stage3b-player-panel/verification.md` (commands, device, key sequences, screenshot names; screenshots under `shots/`)
- Modify (outside the repo): `C:\Users\Zero\.claude\projects\C--Users-Zero-Documents-coding-PlayTorrioZero\memory\zplay-2-port-branch.md` and its `MEMORY.md` index line (3b done; 3c to 3e pending)

**Interfaces:** none new.

- [ ] **Step 1: Build and install** the debug or release APK on the TV-profile emulator (use the `zplay-tv-deploy-and-test` skill for ADB and D-pad key events; confirm the artifact is fresh, not stale).
- [ ] **Step 2: Walk the emulator with D-pad only**, capturing a screenshot for each: open each of the six tabs from its dock tool and from the top strip More menu; Left/Right across tabs; Down into each pane and to its last row (long subtitle list, Episodes with several seasons); pick a speed, an audio track, an episode (goes to Sources) and a source; Back from the pane (panel closes, focus on the opener), Back again (chrome hides), Back again (leaves the player); open Style from Subtitles, Back, confirm focus on the Style row; Sync and Speech sync open and close back to the Subtitles tool; stall a stream (bad source), use "Find another source", confirm the Sources tab opens with the error message.
- [ ] **Step 3: Repeat on desktop** (Windows build) with mouse and keyboard: hover, click tabs, scrim click, `Escape`, reduced motion on (OS setting), windows of 800x500 and 360x640.
- [ ] **Step 4: Run both engines**: one http stream (Media3) and one torrent (mpv/media_kit). On mpv, confirm audio delay applies; on Media3, confirm the existing toast-only behaviour is unchanged. Record the result per engine.
- [ ] **Step 5: Run the full suite** `./flutter/bin/flutter test` and `./flutter/bin/flutter analyze`. Expected: PASS, no new issues.
- [ ] **Step 6: Write** the verification notes, update the spec and the memory files, and commit `docs: stage 3b player panel verified` (add only the spec file and the verification folder).

**Existing tests that stay green:** the whole suite. **D-pad and TV reachability:** this task is the real-key walk; real-TV acceptance stays pending as the spec says.

---

## Self-review

- Spec goal 2 coverage: one panel, tabs, slide transitions, VyseTV look, existing behaviour kept: Tasks 1 to 5. The Picture tab is an addition that keeps the aspect tool (see open questions).
- Deletion-first (spec "Approach"): old overlays and the `hosted` flag are removed in Task 5.
- Names consistent across tasks: `PlayerPanelController.open/select/close/takeOpener`, `PlayerPanelTab`, `hosted`, `_panelKey`.
