# Stage 1: TV Navigation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace ZPlay's per-screen focus handling with VyseTV's root-level D-pad layer, and delete the old scaffolding.

**Architecture:** Port `VyseTV/lib/dpad` into `lib/dpad/` unchanged except for a thin platform facade. Mount `DpadRoot` and `InputModeTracker` once in `MaterialApp.builder`. Migrate screens one by one from `FocusableCard`/`CardFocusRing`/`FocusableInkWell`/`SkipPageShellFocus`/back-claims to `FocusableWrapper`, deleting the old code and its tests as each screen moves.

**Tech Stack:** Flutter 3.47.4, `clock` package (new dependency), `flutter_test`, Android emulator (Android TV image), `adb`.

**Spec:** `docs/superpowers/specs/2026-11-25-vysetv-experience-port-design.md` (stage 1). VyseTV source: `C:\Users\Zero\Documents\coding\VyseTV` (GPL-3.0, Ayman).

## Global Constraints

- Work only on branch `feat/zplay-2.0`. No interim releases. Deleting old code is preferred over adapting it.
- Ported files keep Ayman's copyright/attribution header; add a credit line in README and the About page (Task 10).
- Local-first: no accounts, no telemetry, no network code comes with the port.
- The real TV is unavailable today. Verification uses an Android TV emulator at 1920x1080, density 320 (960x540 dp), matching `tool/tv_dpad_sequence.sh`. Real-TV acceptance is Task 11 and stays open until the TV is reconfigured.
- Probe keys are D-pad keyevents only: 19 up, 20 down, 21 left, 22 right, 23 select. Never send BACK (4) in the probe script (it exits to the launcher).
- The `FocusDebug` logger and `tool/tv_*.sh` scripts stay as diagnostics.

## Review Focus

1. Search results rebuild while the on-screen keyboard is open: focus must stay where the user put it (the reported bug).
2. The focused item is removed (Continue Watching card removed, list reloaded): focus lands on the nearest neighbour, never nowhere.
3. A dialog, bottom sheet or popup menu is open: arrows stay inside it, Back closes only it, and focus returns to what opened it.
4. Phone or mouse users: no focus ring until a key is pressed; touching the screen hides it again.
5. A held arrow or held OK: moves at a steady pace; held OK presses once.

---

## File Structure

- Create `lib/dpad/*.dart`: copied from VyseTV (18 files) plus `lib/dpad/dpad_platform.dart` (the facade, our only edit surface).
- Create `test/dpad/`: ported VyseTV tests that stay relevant (harness, t1, t2, ring look, t7).
- Modify `lib/main.dart` (builder at ~line 278), `lib/shell/app_shell.dart`, `lib/shell/shell_rail.dart`.
- Delete over the course of the plan: `lib/shell/skip_page_shell_focus.dart`, `lib/shell/shell_back_guard.dart` (if nothing else needs it), `lib/widgets/common/focusable_card.dart`, the `FocusableInkWell` in `lib/widgets/player/player_glass.dart`, and old tests listed in Task 10.

---

### Task 1: Android TV emulator and probe retarget

**Files:**
- Modify: `tool/tv_deploy.sh`, `tool/tv_dpad_sequence.sh`, `tool/tv_nav_probe.sh` (serial and package come from env, default to the emulator).
- Create: `docs/tv-emulator.md` (how to create and start the AVD, three lines of commands).

**Interfaces:**
- Produces: an AVD named `zplay_tv_1080p` and the env var contract `TV_SERIAL` (default `emulator-5554`) used by every later verification step.

- [ ] **Step 1:** Install the newest `android-tv` x86/x86_64 system image from `sdkmanager --list`, and create AVD `zplay_tv_1080p` with the `tv_1080p` device profile, 1920x1080, density 320.
- [ ] **Step 2:** Start it (`emulator -avd zplay_tv_1080p`), confirm `adb devices` shows `emulator-5554`, and confirm `adb shell wm size` prints `1920x1080` and `wm density` prints `320`.
- [ ] **Step 3:** Change the scripts' `SERIAL` default to `emulator-5554` and drop hardcoded IP. Run `sh tool/tv_deploy.sh` (debug build) and confirm the app launches and `DeviceProfile.isTelevision` is true (check the `FocusDebug` log lines on first key).
- [ ] **Step 4: Commit** `chore: point TV tooling at an Android TV emulator`.

### Task 2: Port the dpad layer

**Files:**
- Create: `lib/dpad/` (all 18 VyseTV files), `lib/dpad/dpad_platform.dart`
- Modify: `pubspec.yaml` (add `clock: ^1.1.2`)
- Test: `test/dpad/` (ported `harness.dart`, `harness_test.dart`, `t1_kit_test.dart`, `t1_traversal_test.dart`, `t2_controls_test.dart`, `ring_look_test.dart`, `t7_hold_everywhere_test.dart`, `t7_stress_test.dart`, fonts/bed fixtures they need)

**Interfaces:**
- Produces `abstract final class DpadPlatform` with `static bool get isTv` (= `DeviceProfile.isTelevision`), `static bool get isAppleTv` (= false), `static bool get isDesktopOs`, and `static bool get reducedMotion` (= false for now; Stage 2 may bind it to the low-end setting). The ported files call this instead of `PlatformDetector` and `DevicePerformance`. Replacement is a mechanical edit of the call sites only: `focus_navigation_intent.dart:90`, `focus_theme.dart:34,49`, `focusable_wrapper.dart:320`, `input_mode_tracker.dart:63,151`, `key_event_utils.dart:87,277`, `tv_text_input.dart:19`. The `../core/accent.dart` import is replaced by ZPlay's `ThemeAccent` equivalent (or the focus colour token if present).
- Produces: `DpadRoot({required Widget child, VoidCallback? onBack})`, `InputModeTracker`, `FocusableWrapper` (see VyseTV `focusable_wrapper.dart`: `child`, `onSelect`, `onLongPress`, `onFocusChange`, `onNavigate{Up,Down,Left,Right}`, `onBack`, `autofocus`, `autofocusFallback`, `railEntry`, `focusNode`, `borderRadius`, `autoScroll`).

- [ ] **Step 1:** Copy the files and tests; fix imports; add `dpad_platform.dart` and swap the call sites listed above.
- [ ] **Step 2:** `flutter pub get && flutter analyze lib/dpad test/dpad` → no errors.
- [ ] **Step 3:** `flutter test test/dpad` → all ported tests pass. Any test that depends on VyseTV-only code is dropped, not stubbed; note each dropped file in the commit message.
- [ ] **Step 4: Commit** `feat(dpad): port VyseTV's D-pad layer (GPL-3.0, Ayman)`.

### Task 3: Mount the root layer and rework Back

**Files:**
- Modify: `lib/main.dart` (builder), `lib/shell/app_shell.dart`, `lib/shell/app_shell_scope.dart`
- Delete: `lib/shell/skip_page_shell_focus.dart`; `lib/shell/shell_back_guard.dart` and the 5 `claimBack` call sites if the root layer's Back rule covers them
- Test: `test/dpad/shell_journeys_test.dart`

**Interfaces:**
- Consumes: `DpadRoot(onBack:)`. `onBack` receives the presses nothing on top closed by itself: it pops the page, or from a root tab goes to the rail, then Home.
- Produces: Back semantics: one press closes one thing (menu/dialog/keyboard, then page, then rail, then Home). No page registers its own Back claim anymore.

- [ ] **Step 1: Write the failing test** `shell_back_steps_out_one_level`: open a page from Home, open a dialog on it; Back closes the dialog (page remains), Back again pops the page, Back again lands on the rail.
- [ ] **Step 2:** Run it, expect FAIL (old shell logic).
- [ ] **Step 3:** In `main.dart`'s `MaterialApp.builder`, wrap `child` in `InputModeTracker` then `DpadRoot(onBack: …)`; implement `onBack` as above; remove `SkipPageShellFocus` from every slot and delete the file; delete the claim-back machinery and fix the five call sites in search/player/etc. to rely on route-level closing.
- [ ] **Step 4:** Run the test (PASS) and `flutter analyze` (clean).
- [ ] **Step 5: Commit** `feat(shell): root D-pad layer owns arrows and Back`.

### Task 4: Shell rail

**Files:**
- Modify: `lib/shell/shell_rail.dart` (1107 lines; expect it to shrink)
- Test: `test/dpad/shell_rail_journeys_test.dart`; delete `test/shell_rail_tv_test.dart`, `test/tv_shell_focus_test.dart`, `test/tv_home_chrome_reachability_test.dart` once the new test covers them.

**Interfaces:** Rail items become `FocusableWrapper(railEntry: true, onSelect: …)`. Tabs change on select, not while focus passes over (VyseTV rule); coming back up from content lands on the current tab.

- [ ] **Step 1: Write the failing tests:** `right_from_rail_enters_content`, `left_from_first_card_returns_to_current_tab`, `moving_focus_over_tabs_does_not_switch_page`.
- [ ] **Step 2:** Run, expect FAIL.
- [ ] **Step 3:** Rewire the rail to `FocusableWrapper`; delete the per-rail key handlers.
- [ ] **Step 4:** Run tests, expect PASS; run the probe on the emulator (`sh tool/tv_dpad_sequence.sh out/rail`) and read `identity_trace.txt` to confirm each key's focus rect.
- [ ] **Step 5: Commit** `feat(shell): rail on FocusableWrapper`.

### Task 5: Search and the on-screen keyboard (the reported bug)

**Files:**
- Modify: `lib/pages/search/search_page.dart` (remove `_handedOver`, `_fieldBox` card workaround, back-claim, post-frame focus juggling), `lib/widgets/search/tv_on_screen_keyboard.dart` (remove `_firstKeyNode` post-frame `requestFocus` on every mount; focus enters once when opened)
- Test: `test/dpad/search_keyboard_journeys_test.dart`; delete the old search TV tests under `test/pages` that encode the old workarounds.

**Interfaces:** `TvOnScreenKeyboard` keeps its public API; it takes focus only on open (`openedBy` select) and never again on rebuild. Platform IME stays suppressed on TV via `TvTextInput`.

- [ ] **Step 1: Write the failing test** `results_arriving_do_not_steal_focus_from_results`: open the keyboard, type, push result rows in repeatedly, move focus down to a result row, and assert primary focus stays in that row across ten further result updates.
- [ ] **Step 2:** Run, expect FAIL.
- [ ] **Step 3:** Remove the workarounds above; keep the field as a `FocusableWrapper` whose select opens the keyboard.
- [ ] **Step 4:** Run, expect PASS. Add `down_from_keyboard_action_row_moves_to_results` and `back_closes_keyboard_then_returns_to_field`; both PASS.
- [ ] **Step 5:** Emulator: type a query via keyevents, wait for results, step down; check `identity_trace.txt` for no jumps back to the keyboard.
- [ ] **Step 6: Commit** `fix(search): keyboard no longer steals focus from results`.

### Task 6: Watch Sources (streams list)

**Files:** Modify `lib/pages/player/watch_screen.dart`. Test: `test/dpad/watch_sources_journeys_test.dart`; delete `test/tv_watch_sources_focus_test.dart` after.

- [ ] **Step 1: Write the failing test** `sources_list_keeps_ring_and_navigation_while_probing`: rows re-rank as probe results arrive (the existing health re-ranking); the focused row keeps its ring, arrows keep working, and focus moves once to the first verified source only if the user has not moved.
- [ ] **Step 2:** Run, expect FAIL. **Step 3:** Move rows to `FocusableWrapper`. **Step 4:** PASS. **Step 5:** Emulator probe. **Step 6: Commit** `fix(sources): list keeps focus ring and nav`.

### Task 7: Details, Home, Browse, My List, Library

**Files:** `lib/pages/details/details_page.dart`, `lib/pages/home/home_page.dart`, `lib/pages/browse/*`, `lib/pages/my_list/*`, `lib/pages/library/*`, `lib/widgets/common/hover_scroll_rail.dart`, `lib/widgets/movie/movie_card.dart`, hero slider widgets.

**Interfaces:** Cards become `FocusableWrapper(onSelect, onLongPress)`; Continue Watching removal opens via `onLongPress` (holding OK) and the Menu key. `CardFocusExpansion` (details panel on focus) is kept as-is for now and revisited in Stage 2.

- [ ] **Step 1: Write failing journey tests, one file per page:** `home_up_from_first_rail_reaches_hero_then_rail`, `details_down_from_play_reaches_episodes`, `remove_continue_watching_card_focuses_neighbour` (Review Focus 2), `grid_cells_show_ring_only`.
- [ ] **Step 2:** Run, expect FAIL. **Step 3:** Migrate page by page, deleting `autofocus` hacks and per-page key handlers. **Step 4:** PASS. **Step 5:** Emulator probe per page. **Step 6: Commit** per page.

### Task 8: Settings, dialogs and sheets, and the remaining pages

**Files:** `lib/pages/settings/*`, `lib/widgets/settings/*`, `lib/widgets/common/zplay_sheet.dart`, `lib/widgets/p2p/p2p_warning_dialog.dart`, IPTV, music, books, manga, audiobooks, downloads, calendar, collections, anime, adult, AI quiz, multinutz pages.

- [ ] **Step 1: Write failing tests** `dialog_traps_arrows_and_back_closes_only_it`, `sheet_returns_focus_to_opener` (Review Focus 3), `settings_rows_reachable_with_ring`.
- [ ] **Step 2:** Run, expect FAIL. **Step 3:** Migrate every remaining `FocusableCard` / `CardFocusRing` call site (about 172 `FocusableCard(` call sites and 86 files using the ring or ink well, per grep at planning time); delete the old widgets when the last call site moves. **Step 4:** PASS. **Step 5: Commit** per area.

### Task 9: Player remote keys

**Files:** `lib/widgets/player/player_remote_keys.dart`, `player_transport.dart`, `player_seek_bar.dart`, `player_glass.dart` (`FocusableInkWell`), `lib/pages/player/player_screen.dart`, `lib/pages/iptv/iptv_player_page.dart`. Test: `test/dpad/player_journeys_test.dart`; replace `player_transport_focus_test.dart`, `player_menu_overlay_focus_test.dart`.

**Interfaces:** Behaviour from VyseTV README: Left/Right seek while controls are hidden; Up/Down/Enter reveal controls with ring on Play; Enter takes Skip intro or Next episode when shown; Back hides controls; media keys work.

- [ ] **Step 1: Write failing tests** for each behaviour above (`left_right_seek_when_hidden`, `enter_takes_skip_intro`, `back_hides_controls`). **Step 2:** FAIL. **Step 3:** Implement using the ported `dpad_seek.dart` and `transport_keys.dart`. **Step 4:** PASS. **Step 5:** Emulator: play a sample stream, send the key sequences. **Step 6: Commit.**

### Task 10: Delete old focus code, credit, and final audit

**Files:** delete leftover old tests (`tv_focus_navigation_test`, `tv_dpad_focus_regression_test`, `tv_nav_*`, `focus_highlight_mode_test`, `shell_back_press_test`, plus `test/support/tv_nav_harness.dart` if unused); modify `README.md`, About page, `CHANGELOG.md`.

- [ ] **Step 1:** `grep -rn "FocusableCard\|CardFocusRing\|SkipPageShellFocus\|claimBack\|FocusableInkWell" lib` → no results.
- [ ] **Step 2:** `flutter analyze` clean; `flutter test` full suite passes.
- [ ] **Step 3:** Add credit: "TV navigation ported from VyseTV by Ayman, GPL-3.0" in README and About.
- [ ] **Step 4:** Record lines of focus-related code before (`git diff --stat main...HEAD` plus a grep count) and after in the commit message; the net must be a reduction.
- [ ] **Step 5: Commit** `refactor: remove legacy focus scaffolding`.

### Task 11: Real-TV acceptance (blocked until the TV is reconfigured)

- [ ] **Step 1:** Install the debug build on the TV with `tool/tv_deploy.sh` (`TV_SERIAL` set).
- [ ] **Step 2:** Run `tool/tv_dpad_sequence.sh` and manually: search a movie, type, move through results; pick a stream; start playback; Back out step by step. Pass criteria: no focus jumps, the ring never disappears, each Back press undoes exactly one level.
- [ ] **Step 3:** Fix anything found with a failing test first, then commit.
