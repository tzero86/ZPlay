# Stage 3d Chapters Data Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> **Model guidance:** implementers and reviewers use **sonnet** by default. Use **haiku** for Task 4 (docs, memory) and the l10n key additions. No opus. No task is flagged complex.

**Goal:** Give the Stage 3a scrub rail real chapter ticks and captions, and use chapter titles to classify intro/credits when IntroDB has nothing. mpv files (the torrent path) get the container's own chapters; Media3 files get synthetic Intro/Outro ticks from `SkipSegmentsService`. A file or engine without chapters behaves exactly as today.

**Architecture:** Four small units. (1) `chapter_markers.dart` (`lib/services/player/`) is pure Dart: `EngineChapter` (raw start, title), `ChapterKind`, `classifyChapterTitle`, `sanitizeChapters` (sort, dedupe, clamp, cap), `chaptersToRail` (to the existing `PlayerChapter` in `lib/models/player/player_chapter.dart`), `syntheticChapters` (from `MediaSkipSegment`s) and `chapterSkipSegments` (chapters to `MediaSkipSegment`s). (2) `VideoEngine` gains `Stream<List<EngineChapter>> get chapters` with a default empty stream, so `ExoPlayerEngine` needs no change in this stage (decision (a) below). The mpv path has no `VideoEngine` (`_engine == null`, `_player` is media_kit and is reached as `_player.platform as dynamic`), so `MpvChapterReader` (`lib/services/player/mpv_chapter_reader.dart`) wraps `getProperty('chapter-list/count')`, `chapter-list/N/time`, `chapter-list/N/title` behind an injectable `Future<String> Function(String)` getter. (3) `player_screen.dart` holds `List<EngineChapter> _rawChapters`, recomputes `_railChapters` and merges chapter-derived skip segments into `_skipSegments` (IntroDB always wins), and clears both where `_skipSegments = []` is cleared on episode/source change. (4) `PlayerTransport(chapters: _railChapters)` replaces `const []`, and the existing `_creditsStart` getter picks up a chapter-derived credits segment for the Up Next window with no change to `upNextWindow`.

**Media3 decision.** Media3 exposes no general chapter API. MP4 `chpl` and QuickTime chapter tracks and Matroska `Chapters` are not surfaced in `Metadata` for video, ID3 `CHAP` only appears for audio/HLS timed metadata, and HLS has none. So: **(a) now**: Exo gets synthetic ticks from IntroDB segments only (titles Intro, Outro, Credits, Recap, Preview). **(b) deferred**: a Kotlin container prober (`getChapters` on `ExoPlayerBridge`, ranged reads of the head and tail for the Matroska `Chapters` element and MP4 `chpl`) is optional. It needs HTTP range access with the stream's own headers, covers only two containers, adds native code with no test harness, and files with real chapters mostly come from torrents that already play on mpv. Revisit only if the owner sees missing ticks on Exo titles that have no IntroDB data.

**Tech Stack:** Flutter (`./flutter/bin/flutter`), `media_kit` `NativePlayer` (`getProperty`), `PlayerChapter`, `MediaSkipSegment` (`lib/models/player/skip_segment_model.dart`), `up_next_logic.dart`, `flutter gen-l10n` (`lib/l10n/app_en.arb`, `app_ar.arb`).

**Spec:** `docs/superpowers/specs/2026-11-26-stage3-player-ui-design.md` (goal 4, "3d Chapters data"). Builds on 3a to 3c (reports in `.superpowers/sdd/`).

## Global Constraints

- GPL-3.0: the classifier file starts with `// Adapted from VyseTV (GPL-3.0, Ayman): lib/media_servers/media/chapter_marker_classifier.dart (title word lists only)` and the reader with `// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_page.dart (chapter-list/* reads)`. VyseTV's classifier is a bundled learned model (asset-backed, feature vectors); we do NOT port the model or its asset. We lift only its word lists (`_introWords`, `_creditsWords`, generic-title idea) and its limits (`minMarkerDuration` 5 s, `maxIntroDuration` 3 min).
- Degrade, never break: any exception, null, empty or unparsable chapter data yields `const []`. A chapter read failure must not touch playback, tracks, the watchdog or the Exo bridge. No Kotlin change in this stage.
- Precedence: IntroDB segments beat chapter-derived segments of the same type; chapter-derived are added only for types IntroDB did not supply. A chapter-derived credits start counts for Up Next under the same rule as IntroDB credits in `_creditsStart` (after 50% of the duration).
- D-pad contract and `player_remote_keys.dart` untouched. Chapters add no focus stops; the rail keeps its Stage 3a focus behaviour.
- Rail input is always sanitized: sorted; duplicates (starts within 500 ms) collapsed keeping the first non-empty title; starts `< 0` or (when duration is known) `>= duration` dropped; capped at 200 (evenly thinned, always keeping the first, the last and intro/credits kinds); fewer than 2 survivors returns empty (a single chapter is no information).
- Titles: trimmed, whitespace-collapsed, control characters and U+FFFD removed, truncated at 80 chars; empty or generic titles (`Chapter 3`, `Chapitre 3`, `00:12:30`) become empty, so the caption shows nothing for them.
- Every new string through l10n (en and ar). Never run `dart format` over `lib`. Tests: `./flutter/bin/flutter test <path>`. `PlayerScreen` cannot be pumped; wiring is tested through the pure helpers composed as the screen composes them.

## Review Focus

The five likeliest real-world failures; the final whole-branch review should check these first.

1. **Stale chapters after an episode or source change.** `_rawChapters` and `_railChapters` must clear in the same block as `_skipSegments = []`, and the mpv read must be discarded if the open (media URL or open token captured when the read began) changed, so chapters for episode N never apply to N+1.
2. **Bad times.** Duplicate or zero-time chapters (two at 0 is common), chapters at or beyond duration (an end marker, or duration read late), unsorted lists, and chapters read before duration is known: `_rebuildChapters` must re-run when duration first becomes known, not only at file-loaded.
3. **Huge counts.** Anime and music-video rips with 100+ chapters: the rail stays legible (cap 200, thinned) and the reader never issues hundreds of platform calls in one frame (count capped at 500, yields to the event loop every 25 entries).
4. **Odd encodings and titles.** Mojibake, U+FFFD, control characters, right-to-left titles (Arabic locale), 1000-char titles, empty or missing property values from mpv (`getProperty` returns empty or throws). Must never throw and never overflow the caption.
5. **Chapter-derived skip being wrong.** An `Opening` at 55% in a movie, an `Ending` at 40%, a generic `Recap`. Title kind is a heuristic: intro candidates must start in the first 40% and span 5 s to 3 min; credits candidates must start after 50%; anything else is ignored. Chapter-derived segments never override IntroDB and never exist for live streams.

---

## Task 1: Chapter model, classifier, sanitizer and synthetic chapters (pure Dart)

**Files:**
- Create: `lib/services/player/chapter_markers.dart`
- Create: `test/services/player/chapter_markers_test.dart`

**Interfaces:**
- Consumes: `PlayerChapter`, `MediaSkipSegment`.
- Produces:
  - `class EngineChapter { const EngineChapter(this.start, this.title); final Duration start; final String title; }` with `==`, `hashCode`, `toString`.
  - `enum ChapterKind { intro, outro, recap, preview, credits, other }`
  - `ChapterKind classifyChapterTitle(String title)`: word lists only, case-insensitive; handles `OP`, `OP2`, `ED 1`, `Opening`, `Intro`, `Introduction`, `Outro`, `Ending`, `Credits`, `End Credits`, `Recap`, `Previously`, `Preview`, `Next Time`; `other` for everything else including empty.
  - `String cleanChapterTitle(String? raw)`: rules in Global Constraints.
  - `List<EngineChapter> sanitizeChapters(List<EngineChapter> raw, Duration duration)`; a zero duration means unknown (sort and dedupe only, no upper clamp).
  - `List<PlayerChapter> chaptersToRail(List<EngineChapter> sanitized)`
  - `List<EngineChapter> syntheticChapters(List<MediaSkipSegment> segments, Duration duration)`: one tick per segment start titled Intro/Outro/Credits/Recap/Preview; a tick at the segment end only when the end is before the duration; null `startMs` and zero-length segments skipped; the result goes through `sanitizeChapters`.
  - `List<MediaSkipSegment> chapterSkipSegments(List<EngineChapter> sanitized, Duration duration, {required Set<String> haveTypes})`: a chapter span runs to the next chapter start, or to `duration` for the last; apply the window rules from Review Focus 5; intro and outro-kind map to segment types `intro` and `credits`, recap and preview map to themselves; skip types in `haveTypes`; spans under 5 s dropped; duration zero returns empty.

- [ ] Step 1: Write failing tests: `classifyChapterTitle recognises opening and ending words`, `classifyChapterTitle returns other for generic and empty titles`, `cleanChapterTitle strips control chars and U+FFFD and truncates at 80`, `cleanChapterTitle blanks generic numbered and timestamp titles`, `sanitizeChapters sorts and collapses duplicates within 500ms`, `sanitizeChapters drops starts at or beyond duration and negatives`, `sanitizeChapters returns empty for a single chapter`, `sanitizeChapters caps at 200 keeping first last and marker kinds`, `sanitizeChapters with unknown duration only sorts and dedupes`, `syntheticChapters maps intro and credits segments to titled ticks`, `syntheticChapters skips null starts and zero length`, `chapterSkipSegments finds intro in the first 40 percent`, `chapterSkipSegments ignores an Opening at 55 percent`, `chapterSkipSegments finds credits after 50 percent`, `chapterSkipSegments respects haveTypes so IntroDB wins`, `chaptersToRail maps start and title one to one`.
- [ ] Step 2: Run `./flutter/bin/flutter test test/services/player/chapter_markers_test.dart` and confirm it fails (file missing).
- [ ] Step 3: Implement the file with the signatures above.
- [ ] Step 4: Re-run the test (all pass) and `./flutter/bin/flutter analyze lib/services/player/chapter_markers.dart`.
- [ ] Step 5: Commit `feat(player): chapter model, title classifier and sanitizer`.

## Task 2: Chapter sources (mpv reader, engine seam)

**Files:**
- Create: `lib/services/player/mpv_chapter_reader.dart`
- Modify: `lib/services/player/engine/video_engine.dart` (non-abstract `Stream<List<EngineChapter>> get chapters` defaulting to an empty stream, documented as "Media3 has no chapter API, see the 3d plan"; add import)
- Create: `test/services/player/mpv_chapter_reader_test.dart`

**Interfaces:**
- Consumes: `EngineChapter`, `cleanChapterTitle` (Task 1).
- Produces:
  - `typedef MpvPropertyGetter = Future<String> Function(String name);`
  - `class MpvChapterReader { MpvChapterReader(MpvPropertyGetter get, {int maxCount = 500}); Future<List<EngineChapter>> read(); }`. Reads `chapter-list/count`, then per index `chapter-list/$i/time` (seconds, double) and `chapter-list/$i/title`. A non-numeric time or a throw skips that entry; a throw or non-numeric on count returns `[]`. Yields to the event loop every 25 entries. Returns unsanitized entries with cleaned titles.
  - `VideoEngine.chapters` default empty stream (`ExoPlayerEngine` inherits it).

- [ ] Step 1: Write failing tests: `read returns entries with times and cleaned titles`, `read returns empty when count is zero or non-numeric`, `read skips an entry whose time is not a number`, `read skips an entry whose getter throws and keeps the rest`, `read returns empty when the count getter throws`, `read caps at maxCount`, `read tolerates empty titles`.
- [ ] Step 2: Run the test file; confirm failure.
- [ ] Step 3: Implement the reader and the engine default.
- [ ] Step 4: Run `./flutter/bin/flutter test test/services/player/` and `./flutter/bin/flutter analyze` on the touched files (engine files must still compile for `ExoPlayerEngine`).
- [ ] Step 5: Commit `feat(player): mpv chapter-list reader and engine chapters seam`.

## Task 3: Screen wiring (state, rail, skip, Up Next)

**Files:**
- Modify: `lib/pages/player/player_screen.dart` (state next to `_skipSegments` ~L966; `_creditsStart` ~L1039 needs no change if chapter-derived segments are merged into `_skipSegments`; `_fetchSkipSegments` ~L3587 calls `_rebuildChapters` after IntroDB arrives; clear block ~L3567; `PlayerTransport(chapters: ...)` ~L5070)
- Modify: `lib/l10n/app_en.arb`, `lib/l10n/app_ar.arb` only if a new string is required (e.g. a rail tick semantic label); otherwise untouched
- Create: `test/pages/player/chapter_wiring_test.dart`

**Interfaces:**
- Consumes: Task 1 functions, Task 2 `MpvChapterReader`.
- Produces in `player_screen.dart`:
  - `List<EngineChapter> _rawChapters` and `List<PlayerChapter> _railChapters`.
  - `Future<void> _loadMpvChapters()`: only when `_engine == null`; builds `MpvChapterReader` over `(_player.platform as dynamic).getProperty`; captures the open identity first and discards the result if it changed; invoked once duration first becomes known after file load.
  - `void _rebuildChapters()`: uses `sanitizeChapters(_rawChapters, duration)`, or `syntheticChapters(_skipSegments-from-IntroDB, duration)` when raw is empty; sets `_railChapters`; merges `chapterSkipSegments(..., haveTypes: IntroDB types)` into `_skipSegments`. Tracks merged chapter-derived segments by `uniqueKey` so repeated rebuilds remove then re-add instead of duplicating. Live streams (`behaviorHints['isLive'] == true` or zero duration) get an empty rail and no derived segments. Called when raw chapters arrive, when IntroDB segments arrive, and when duration first becomes known.
  - `PlayerTransport(chapters: _railChapters)`.
  - The clear block that sets `_skipSegments = []` also clears `_rawChapters`, `_railChapters` and the merged-key set.

- [ ] Step 1: Write failing tests: `exo path with IntroDB intro and credits yields two synthetic rail ticks`, `mpv path with chapters and no IntroDB yields chapter-derived intro and credits segments`, `IntroDB intro suppresses chapter-derived intro but keeps chapter credits`, `empty chapters and empty segments yield an empty rail`, `rebuild after duration becomes known drops chapters beyond duration`, `credits chapter before 50 percent is not an Up Next start` (via `upNextWindow` in `up_next_logic.dart`).
- [ ] Step 2: Run it; confirm it fails where the composition is missing.
- [ ] Step 3: Implement the wiring.
- [ ] Step 4: Run `./flutter/bin/flutter test test/pages/player test/services/player test/models/player_chapter_test.dart` and `./flutter/bin/flutter analyze lib/pages/player/player_screen.dart`.
- [ ] Step 5: Commit `feat(player): feed chapter ticks and chapter-derived skip into the player`.

## Task 4: Verification, docs, memory

**Files:**
- Modify: `docs/superpowers/specs/2026-11-26-stage3-player-ui-design.md` (mark 3d done; record Media3 decision (a) and deferred (b))
- Modify: memory file `zplay-2-port-branch.md` (stage 3d done, 3e pending)

- [ ] Step 1: Run `./flutter/bin/flutter test` (whole suite) and `./flutter/bin/flutter analyze`; both clean, or list only pre-existing failures.
- [ ] Step 2: Manual matrix on the TV (`zplay-tv-deploy-and-test`) or record as not run: mpv file with chapters (ticks appear), mpv file without chapters (rail unchanged), Exo with IntroDB (Intro/Outro ticks), Exo without IntroDB (no ticks), switch episode mid-play (ticks cleared then replaced), live stream (no ticks, no derived skip).
- [ ] Step 3: Update the spec and memory entries (haiku).
- [ ] Step 4: Commit `docs: stage 3d chapters done`.
