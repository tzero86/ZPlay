// Chapter handling inspired by VyseTV (GPL-3.0, Ayman); word lists are original
import '../../models/player/player_chapter.dart';
import '../../models/player/skip_segment_model.dart';

/// A chapter as the engine reports it: where it starts and its raw title.
class EngineChapter {
  const EngineChapter(this.start, this.title);

  final Duration start;
  final String title;

  @override
  bool operator ==(Object other) =>
      other is EngineChapter && other.start == start && other.title == title;

  @override
  int get hashCode => Object.hash(start, title);

  @override
  String toString() => 'EngineChapter($start, $title)';
}

enum ChapterKind { intro, outro, recap, preview, credits, other }

const Duration _minMarkerDuration = Duration(seconds: 5);
const Duration _maxIntroDuration = Duration(minutes: 3);
const Duration _dedupeWindow = Duration(milliseconds: 500);
const int _maxRailChapters = 200;
const int _maxTitleLength = 80;

final RegExp _shortOpEd = RegExp(r'^(op|ed)\s?\d{0,2}$');
final RegExp _recapRe = RegExp(r'\b(recap|previously)\b');
final RegExp _previewRe =
    RegExp(r'\b(preview|next time|next episode|coming up)\b');
final RegExp _introRe =
    RegExp(r'\b(opening(?!\s+(night|scene|act|shot|day|weekend))|intro|introduction|title sequence)\b');
final RegExp _creditsRe = RegExp(r'\bcredits\b');
final RegExp _outroRe = RegExp(r'\b(ending|outro)\b');
final RegExp _genericRe = RegExp(
  r'^(chapter|chapitre|capitulo|capítulo|kapitel|scene|part|track|الفصل|فصل)\s*\d+$',
);
final RegExp _timestampRe = RegExp(r'^\d{1,2}:\d{2}(:\d{2})?([.,]\d+)?$');
final RegExp _controlRe = RegExp('[\u0000-\u001F\u007F-\u009F�]');
final RegExp _spaceRe = RegExp(r'\s+');

ChapterKind classifyChapterTitle(String title) {
  final t = title.trim().toLowerCase();
  if (t.isEmpty) return ChapterKind.other;
  if (_shortOpEd.hasMatch(t)) {
    return t.startsWith('op') ? ChapterKind.intro : ChapterKind.outro;
  }
  if (_recapRe.hasMatch(t)) return ChapterKind.recap;
  if (_previewRe.hasMatch(t)) return ChapterKind.preview;
  if (_introRe.hasMatch(t)) return ChapterKind.intro;
  if (_creditsRe.hasMatch(t)) return ChapterKind.credits;
  if (_outroRe.hasMatch(t)) return ChapterKind.outro;
  return ChapterKind.other;
}

String cleanChapterTitle(String? raw) {
  if (raw == null) return '';
  var t = raw.replaceAll(_controlRe, ' ').replaceAll(_spaceRe, ' ').trim();
  if (_genericRe.hasMatch(t.toLowerCase()) || _timestampRe.hasMatch(t)) {
    return '';
  }
  if (t.length > _maxTitleLength) {
    t = t.substring(0, _maxTitleLength).trimRight();
  }
  return t;
}

List<EngineChapter> sanitizeChapters(
  List<EngineChapter> raw,
  Duration duration,
) {
  final known = duration > Duration.zero;
  final sorted = [
    for (final c in raw)
      if (c.start >= Duration.zero && (!known || c.start < duration)) c,
  ]..sort((a, b) => a.start.compareTo(b.start));

  var out = <EngineChapter>[];
  for (final c in sorted) {
    if (out.isNotEmpty && c.start - out.last.start < _dedupeWindow) {
      if (out.last.title.isEmpty && c.title.isNotEmpty) {
        out[out.length - 1] = EngineChapter(out.last.start, c.title);
      }
      continue;
    }
    out.add(c);
  }

  if (out.length > _maxRailChapters) {
    final keep = <int>{0, out.length - 1};
    for (var i = 0; i < out.length; i++) {
      if (classifyChapterTitle(out[i].title) != ChapterKind.other) keep.add(i);
    }
    final others = [
      for (var i = 0; i < out.length; i++)
        if (!keep.contains(i)) i,
    ];
    final slots = _maxRailChapters - keep.length;
    if (slots > 0 && others.isNotEmpty) {
      final step = others.length / slots;
      for (var k = 0; k < slots && k * step < others.length; k++) {
        keep.add(others[(k * step).floor()]);
      }
    }
    final idx = keep.toList()..sort();
    final src = out;
    out = [for (final i in idx.take(_maxRailChapters)) src[i]];
  }
  return out.length < 2 ? const [] : out;
}

List<PlayerChapter> chaptersToRail(List<EngineChapter> sanitized) =>
    [for (final c in sanitized) PlayerChapter(c.start, c.title)];

String? _syntheticTitle(String type) => switch (type.toLowerCase()) {
      'intro' => 'Intro',
      'credits' => 'Credits',
      'recap' => 'Recap',
      'preview' => 'Preview',
      'outro' => 'Outro',
      _ => null,
    };

List<EngineChapter> syntheticChapters(
  List<MediaSkipSegment> segments,
  Duration duration,
) {
  final out = <EngineChapter>[];
  for (final s in segments) {
    final startMs = s.startMs;
    final title = _syntheticTitle(s.type);
    if (startMs == null || title == null) continue;
    final endMs = s.endMs;
    if (endMs != null && endMs <= startMs) continue;
    out.add(EngineChapter(Duration(milliseconds: startMs), title));
    if (endMs != null &&
        duration > Duration.zero &&
        endMs < duration.inMilliseconds) {
      out.add(EngineChapter(Duration(milliseconds: endMs), ''));
    }
  }
  return sanitizeChapters(out, duration);
}

const Duration _endSlack = Duration(seconds: 10);
const Duration _maxMidTail = Duration(minutes: 6);

/// A tail marker must be at most a quarter of the file, and either reach the
/// end of the file or be at most six minutes long.
bool _plausibleTail(Duration start, Duration end, Duration duration) {
  final span = end - start;
  if (span.inMilliseconds > duration.inMilliseconds * 0.25) return false;
  return end >= duration - _endSlack || span <= _maxMidTail;
}

/// True when [oldDuration] -> [newDuration] is the first time it is known.
bool durationFirstKnown(Duration oldDuration, Duration newDuration) =>
    oldDuration <= Duration.zero && newDuration > Duration.zero;

/// True when a chapter read started at ([epoch], [url]) still belongs to the
/// current open ([currentEpoch], [currentUrl]).
bool chapterReadStillValid(
  int epoch,
  String? url,
  int currentEpoch,
  String? currentUrl,
) => epoch == currentEpoch && url == currentUrl;

List<MediaSkipSegment> chapterSkipSegments(
  List<EngineChapter> sanitized,
  Duration duration, {
  required Set<String> haveTypes,
}) {
  if (duration <= Duration.zero) return const [];
  final have = {...haveTypes};
  final out = <MediaSkipSegment>[];
  final early = duration.inMilliseconds * 0.4;
  final late = duration.inMilliseconds * 0.5;
  for (var i = 0; i < sanitized.length; i++) {
    final start = sanitized[i].start;
    final end = i + 1 < sanitized.length ? sanitized[i + 1].start : duration;
    final span = end - start;
    if (span < _minMarkerDuration) continue;
    final inEarly = start.inMilliseconds < early && span <= _maxIntroDuration;
    final inLate = start.inMilliseconds > late && _plausibleTail(start, end, duration);
    final String? type = switch (classifyChapterTitle(sanitized[i].title)) {
      ChapterKind.intro => inEarly ? 'intro' : null,
      ChapterKind.recap => inEarly ? 'recap' : null,
      ChapterKind.credits => inLate ? 'credits' : null,
      // Ending/ED/Outro are also story words ("The Ending"): only trust them
      // when they run to the end of the file.
      ChapterKind.outro =>
        inLate && end >= duration - _endSlack ? 'credits' : null,
      ChapterKind.preview => inLate ? 'preview' : null,
      ChapterKind.other => null,
    };
    if (type == null || have.contains(type)) continue;
    have.add(type);
    out.add(MediaSkipSegment(
      type: type,
      startMs: start.inMilliseconds,
      endMs: end.inMilliseconds,
    ));
  }
  return out;
}

/// What the screen shows for chapters: the rail ticks and the skip segments
/// derived from them (never of a type IntroDB already supplied).
class ChapterPlan {
  const ChapterPlan(this.rail, this.derivedSegments);

  static const empty = ChapterPlan([], []);

  final List<PlayerChapter> rail;
  final List<MediaSkipSegment> derivedSegments;
}

/// Composes the sanitizer, synthetic ticks and chapter-derived skips the way
/// the player screen uses them. Live streams and unknown durations get nothing.
ChapterPlan buildChapterPlan({
  required List<EngineChapter> raw,
  required List<MediaSkipSegment> dbSegments,
  required Duration duration,
  required bool isLive,
}) {
  if (isLive || duration <= Duration.zero) return ChapterPlan.empty;
  final real = sanitizeChapters(raw, duration);
  final chapters = real.isNotEmpty ? real : syntheticChapters(dbSegments, duration);
  if (chapters.isEmpty) return ChapterPlan.empty;
  final derived = real.isEmpty
      ? const <MediaSkipSegment>[]
      : chapterSkipSegments(
          real,
          duration,
          haveTypes: {for (final s in dbSegments) s.type.toLowerCase()},
        );
  return ChapterPlan(chaptersToRail(chapters), derived);
}
