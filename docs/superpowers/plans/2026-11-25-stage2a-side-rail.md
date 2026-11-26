# Stage 2a: Left Icon Rail Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the floating top capsule/bar (tablet, desktop, TV) with a left icon rail that is collapsed by default, expands on TV focus or desktop hover, and takes no vertical space.

**Architecture:** A new `SideRail` widget; `AppShell` lays out `Row[rail space, content]` for every non-compact form factor and floats the expanded rail over the content (no reflow). Two `DpadRegion`s (rail, page) with exits give TV Left/Right crossing. The phone bottom bar is untouched. The top-bar code in `shell_rail.dart` is deleted.

**Tech Stack:** Flutter 3.47.4, the root D-pad layer (`lib/dpad`), `flutter_test`, the Android TV emulator (`tool/emu_deploy.sh`).

**Spec:** `docs/superpowers/specs/2026-11-25-stage2-vyse-look-design.md` (goal 1) and the parent `...vysetv-experience-port-design.md`.

## Global Constraints

- Branch `feat/zplay-2.0` only. Delete the old top-bar code rather than keeping both.
- Phones (`FormFactor.compact`) keep today's bottom bar, unchanged.
- Rail widths: collapsed 72 dp, expanded 280 dp. The expanded rail overlays content; page layout never reflows when it expands.
- Nothing the top bar carries is lost: Home, Browse, Live TV, Search, Library, Settings, page actions (`ShellPageAction`, e.g. AI quiz, calendar), and the fullscreen toggle (desktop).
- RTL: ZPlay ships Arabic. The rail sits on the reading-start side (right in RTL); TV exits use physical directions, so they flip with `Directionality`.
- Never run `dart format` over `lib`; check with `flutter analyze lib 2>&1 | grep -E "warning -|error -"`.
- Verify on the emulator `zplay_tv_1080p` (960x540 dp). The real TV is not available yet.

## Review Focus

1. The rail expanding/collapsing must not move or resize page content (hero, rails, grids).
2. Page actions (quiz, calendar) and fullscreen stay reachable by remote and mouse.
3. Starting a page on TV: focus starts in the page, not the rail; the first Left from the page's left edge enters the rail on the current section.
4. RTL layout and Left/Right crossing.
5. Phone/compact layout is byte-for-byte unaffected (bottom bar, safe areas).

---

## File Structure

- Create `lib/shell/side_rail.dart`: `SideRail` and its item widgets (one responsibility: draw the rail and report taps).
- Modify `lib/shell/app_shell.dart`: layout branch for non-compact, regions and exits, expansion state, autofocus change.
- Modify `lib/shell/shell_rail.dart`: delete the TV top bar and capsule bar and `topBarHeightFor`; keep the compact bottom bar.
- Modify `lib/widgets/common/segmented_tabs.dart` (uses `topBarHeightFor`) and any page that reserved the bar (Home's `_GlassAppBar` band).
- Tests: create `test/shell/side_rail_test.dart`, rewrite `test/dpad/shell_rail_journeys_test.dart`; update or delete the top-bar tests listed in Task 5.

---

### Task 1: The `SideRail` widget

**Files:** Create `lib/shell/side_rail.dart`; Test `test/shell/side_rail_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class SideRail extends StatelessWidget {
    const SideRail({super.key, required this.current, required this.liveTvSelected,
      required this.onSelect, required this.onLiveTv, required this.pageActions,
      required this.expanded, this.region});
    final ShellSlot current; final bool liveTvSelected;
    final ValueChanged<ShellSlot> onSelect; final VoidCallback onLiveTv;
    final ValueListenable<List<ShellPageAction>> pageActions;
    final bool expanded;            // 280 dp with labels vs 72 dp icons
    final DpadRegionNode? region;   // wraps the rail in a DpadRegion when given
    static const double collapsedWidth = 72, expandedWidth = 280;
  }
  ```
  Items top to bottom: brand mark, Home, Browse, Live TV, Search, Library, then a spacer, then page actions, fullscreen (desktop only), Settings. Each item is a `FocusableCard` (so it wears the ring), exposes `Semantics(label)`, and a `Tooltip` while collapsed. The selected item shows a filled pill; Live TV is selected when `liveTvSelected`.

- [ ] **Step 1: Write the failing tests** in `side_rail_test.dart` (pump `SideRail` inside `dpadHost`): `collapsed_rail_is_72_wide_and_shows_icons_only` (width 72, `find.text('Home')` finds nothing), `expanded_rail_is_280_wide_and_shows_labels`, `selected_slot_is_marked` (the Home item has the pill, Browse does not; with `liveTvSelected` Live TV has it and Browse does not), `tapping_an_item_reports_its_slot` (taps Browse → `onSelect(ShellSlot.browse)`; Live TV → `onLiveTv`), `page_actions_render_and_fire` (two `ShellPageAction`s from a `ValueNotifier`, tap fires `onTap`), `rtl_puts_the_rail_on_the_right` (under `Directionality.rtl` the rail's right edge equals the window width).
- [ ] **Step 2:** `flutter test test/shell/side_rail_test.dart` → Expected: FAIL (file missing).
- [ ] **Step 3: Implement** `SideRail`. Width via `AnimatedContainer`/`AnimatedSize` using `ZplayMotion` (no animation when reduced motion). Colours from `context.tokens`; the pill uses the accent at the overlay-hover opacity. Alignment with `AlignmentDirectional.centerStart`. Fullscreen item only when `WindowService.instance.isDesktop`, reading `isFullscreenNotifier` as today's `_CapsuleItem` does (copy its handlers, then delete the old ones in Task 5).
- [ ] **Step 4:** run the file → Expected: PASS.
- [ ] **Step 5: Commit** `feat(shell): SideRail widget`.

### Task 2: AppShell lays out the rail

**Files:** Modify `lib/shell/app_shell.dart`; Test `test/shell/side_rail_layout_test.dart`

**Interfaces:** Consumes `SideRail`. Produces: for `formFactor != compact`, the shell body is `Stack[ Row[ SizedBox(collapsedWidth), Expanded(content + now-playing bar) ], Positioned.directional(start: 0, SideRail(expanded: _railExpanded)) ]`; pages receive `MediaQuery.padding.top` = the real status inset only (the bar no longer spends it).

- [ ] **Step 1: Write the failing tests** (real `AppShell` via `test/dpad/support/tv_shell_harness.dart`, both TV and a 1440x1080 desktop): `rail_is_on_the_left_and_pages_start_after_it` (the Home page's left edge ≥ 72, the rail's width is 72), `expanding_the_rail_does_not_move_the_page` (set expanded via the harness-visible hook: focus a rail item on TV; the page's `getRect` is identical before and after), `pages_no_longer_reserve_a_top_bar` (`MediaQuery.paddingOf(pageContext).top == 0`), `compact_keeps_the_bottom_bar` (360x800: no `SideRail`, a bottom bar exists).
- [ ] **Step 2:** run → Expected: FAIL.
- [ ] **Step 3: Implement** the layout branch; `_railExpanded` is a `ValueNotifier<bool>`; hover over the rail (desktop, `MouseRegion`) or focus inside the rail region (TV, Task 3) sets it. Remove `_slotScrollOffset`, `_navBlend*`, `_nav(blend:)` and the `MediaQuery` top-padding override for non-compact. Keep the compact branch exactly as is.
- [ ] **Step 4:** run → Expected: PASS; `flutter analyze lib/shell` clean.
- [ ] **Step 5: Commit** `feat(shell): left rail layout; pages start after it`.

### Task 3: TV focus crossing and expansion

**Files:** Modify `lib/shell/app_shell.dart`; Test `test/dpad/shell_rail_journeys_test.dart` (rewrite)

**Interfaces:** `_navRegion = DpadRegionNode(debugLabel: 'rail', onExit: _leaveRail)`, `_pageRegion = DpadRegionNode(debugLabel: 'page', onExit: _leavePage)`. `_leavePage(d)`: Left (Right in RTL) → `Dpad.enter(_navRegion, prefer: <current item's node>)`. `_leaveRail(d)`: Right (Left in RTL) → `Dpad.enter(_pageRegion)`. The rail expands while focus is inside `_navRegion` and collapses when it leaves.

- [ ] **Step 1: Write the failing tests** (TV harness): `tv_starts_in_the_page_not_the_rail`, `left_from_the_pages_first_column_enters_the_rail_on_the_current_section` (from Home content, Left reaches the Home item; from Browse it reaches the Browse item), `rail_is_expanded_only_while_focus_is_in_it`, `right_from_the_rail_returns_to_the_page`, `select_on_an_item_switches_slot_and_focus_stays_in_the_rail`, `moving_over_items_does_not_switch_slot`, `rtl_swaps_the_crossing_keys`, plus keep `escape_*` journeys green (`shell_journeys_test`).
- [ ] **Step 2:** run → Expected: FAIL.
- [ ] **Step 3: Implement** regions and exits; change `autofocus: formFactor == television` so the page, not the rail, starts focused (the rail item autofocus is removed); wire the expansion notifier to the region's focus.
- [ ] **Step 4:** run → Expected: PASS (all of `test/dpad`, `test/shell` that still apply).
- [ ] **Step 5: Commit** `feat(shell): rail and page regions; TV crossing and expansion`.

### Task 4: Page actions, fullscreen, and Back

**Files:** Modify `lib/shell/side_rail.dart`, `lib/shell/shell_back_guard.dart` if needed; Test `test/shell/side_rail_test.dart`, `test/dpad/shell_journeys_test.dart`

- [ ] **Step 1: Write the failing tests:** `home_publishes_quiz_and_calendar_into_the_rail` (real shell: both tooltips present in the rail, tapping the calendar opens its page), `fullscreen_item_only_on_desktop` (present at 1440x1080 desktop, absent on TV), `back_from_a_page_goes_home_then_arms_exit` (existing policy unchanged: `shell_back_press_test` stays green).
- [ ] **Step 2:** run → FAIL (where not already satisfied by Task 1/2).
- [ ] **Step 3:** make them pass; do not change the Back policy.
- [ ] **Step 4:** run → PASS. **Step 5: Commit** `feat(shell): page actions and fullscreen in the rail`.

### Task 5: Delete the top bar and migrate tests

**Files:** Modify `lib/shell/shell_rail.dart`, `lib/widgets/common/segmented_tabs.dart`, `lib/pages/home/home_page.dart` (the `_GlassAppBar` band on non-compact), tests below.

- [ ] **Step 1:** In `shell_rail.dart` delete `_topBar`, `_capsuleBar`, `_CapsuleItem`, the TV row widgets and `topBarHeightFor`, keeping `_bottomBar` and its items; fix `segmented_tabs.dart` and every caller of `topBarHeightFor` (it returns 0 off-phone now, or the call is removed).
- [ ] **Step 2:** On non-compact, Home no longer draws its own top band (the rail carries the brand). Confirm Home, Browse, Library and Settings headers sit at the page top with no stranded gap.
- [ ] **Step 3:** Triage each top-bar test: `test/shell/top_bar_traversal_test.dart`, `shell_nav_pitch_test.dart`, `rail_row_geometry_test.dart`, `page_controls_stay_focusable_test.dart`, `live_tv_chrome_test.dart`, `live_tv_shortcut_test.dart`, `phone_layout_fit_test.dart` (must stay green), `test/shell_rail_tv_test.dart`, `test/tv_chrome_density_test.dart`, `test/tv_shell_focus_test.dart`, `test/pages/library_switcher_width_test.dart`. For each: keep if it tests behaviour that still exists (adapt its harness), delete if it tests the removed top bar, and write one line in the commit message per deletion naming the new test that covers the behaviour.
- [ ] **Step 4:** `flutter analyze lib test 2>&1 | grep -E "warning -|error -"` → empty; `flutter test -j 1 test/shell test/dpad test/pages` → all pass.
- [ ] **Step 5: Commit** `refactor(shell): delete the top bar`.

### Task 6: Emulator verification and record

- [ ] **Step 1:** `sh tool/emu_deploy.sh`, launch, and drive with `adb shell input keyevent` (19/20/21/22/23): Left from Home's first card enters the rail on Home and the rail expands; Down to Search, OK opens Search; Right returns to the page; the hero is not resized by the expansion. Capture screenshots at 1920x1080 under `out/` (git-excluded) for: collapsed rail on Home, expanded rail, Browse, Settings.
- [ ] **Step 2:** Repeat once with `--dart-define=ZPLAY_FORM_FACTOR=phone` to confirm the bottom bar is unchanged.
- [ ] **Step 3:** Run the whole suite (`flutter test --reporter json`, parse failures) → 0 failures.
- [ ] **Step 4:** Add a CHANGELOG line under Unreleased and update `docs/REDESIGN_DIRECTION.md` status (the top bar is replaced by the rail). **Commit** `docs: stage 2a rail`.
