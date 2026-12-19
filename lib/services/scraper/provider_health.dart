import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tracks how each built-in provider has been doing over recent titles so the
/// automatic search can rank healthy providers first and pause dead ones.
///
/// A provider is benched when it failed (no streams found, or none of the
/// found streams were playable) on its last 5 consecutive titles. Benching
/// expires after 24 hours, after which the provider is tried again. A forced
/// provider (one the user explicitly asked to keep) is never benched.
abstract final class ProviderHealth {
  static const String _prefsKey = 'provider_health_v1';
  static const int _failureThreshold = 5;
  static const Duration _benchDuration = Duration(hours: 24);
  static const int _maxRecentOutcomes = 20;
  static const int _maxLatencySamples = 10;
  static const int _maxEntries = 100;

  static final Map<String, _ProviderRecord> _records = <String, _ProviderRecord>{};
  static final Set<String> _forced = <String>{};
  static final _HealthChanges _changes = _HealthChanges();
  static bool _saveScheduled = false;

  /// Notifies listeners when health state changes (results, bench clears, load).
  static Listenable get changes => _changes;

  /// Records the outcome of a provider for one title.
  ///
  /// [foundStreams] is whether the scrape returned at least one source for the
  /// title. [playable] is whether at least one of those sources was confirmed
  /// playable; until playability has been probed, pass `true` when streams were
  /// found so only the scrape result decides. A title counts as a failure when
  /// no streams were found or when found streams were not playable.
  static void recordResult(
    String providerId, {
    required bool foundStreams,
    required bool playable,
    Duration? latency,
  }) {
    final id = _normalize(providerId);
    if (id.isEmpty) return;

    final now = clock.now();
    final record = _records.putIfAbsent(id, _ProviderRecord.new);
    final succeeded = foundStreams && playable;

    record.recent.add(succeeded);
    if (record.recent.length > _maxRecentOutcomes) {
      record.recent.removeRange(0, record.recent.length - _maxRecentOutcomes);
    }

    if (latency != null && !latency.isNegative) {
      record.latencies.add(latency.inMicroseconds);
      if (record.latencies.length > _maxLatencySamples) {
        record.latencies.removeRange(0, record.latencies.length - _maxLatencySamples);
      }
    }

    if (succeeded) {
      record.consecutiveFailures = 0;
      record.benchedUntilMs = null;
    } else {
      record.consecutiveFailures += 1;
      if (record.consecutiveFailures >= _failureThreshold) {
        record.benchedUntilMs = now.add(_benchDuration).millisecondsSinceEpoch;
      }
    }

    record.lastActivityMs = now.millisecondsSinceEpoch;
    _capRecords();
    _scheduleSave();
    _changes.notify();
  }

  /// Whether the provider is currently paused (benched and not expired).
  static bool isBenched(String providerId) {
    final id = _normalize(providerId);
    if (id.isEmpty || _forced.contains(id)) return false;
    final record = _records[id];
    final until = record?.benchedUntilMs;
    if (until == null) return false;
    return clock.now().millisecondsSinceEpoch < until;
  }

  /// Orders [ids] by recent success rate, then median latency, with benched
  /// providers last. Ties keep the caller's order.
  static List<String> rankedProviders(Iterable<String> ids) {
    final input = ids.toList();
    final nowMs = clock.now().millisecondsSinceEpoch;

    final ranked = <_RankedProvider>[];
    for (var i = 0; i < input.length; i++) {
      final raw = input[i];
      final id = _normalize(raw);
      final record = _records[id];
      final until = record?.benchedUntilMs;
      final benched = !_forced.contains(id) && until != null && nowMs < until;

      int successes = 0;
      int total = 0;
      if (record != null && record.recent.isNotEmpty) {
        total = record.recent.length;
        for (final ok in record.recent) {
          if (ok) successes += 1;
        }
      } else {
        // No history yet: treat as neutral (1/2) so untested providers do not
        // outrank proven ones but still outrank known-bad ones.
        successes = 1;
        total = 2;
      }

      ranked.add(_RankedProvider(
        id: raw,
        inputIndex: i,
        benched: benched,
        successes: successes,
        total: total,
        medianLatencyMicros: _medianLatency(record),
      ));
    }

    ranked.sort((a, b) {
      if (a.benched != b.benched) return a.benched ? 1 : -1;

      final lhs = a.successes * b.total;
      final rhs = b.successes * a.total;
      if (lhs != rhs) return rhs.compareTo(lhs);

      final latencyA = a.medianLatencyMicros;
      final latencyB = b.medianLatencyMicros;
      if (latencyA != latencyB) {
        if (latencyA == null) return 1;
        if (latencyB == null) return -1;
        return latencyA.compareTo(latencyB);
      }

      return a.inputIndex.compareTo(b.inputIndex);
    });

    return [for (final item in ranked) item.id];
  }

  /// Attempts a paused provider again: clears its bench and resets the failure
  /// streak so it needs 5 fresh consecutive failures to be paused again.
  static void clearBench(String providerId) {
    final id = _normalize(providerId);
    if (id.isEmpty) return;
    final record = _records[id];
    if (record == null) return;
    if (record.benchedUntilMs == null && record.consecutiveFailures == 0) return;

    record.benchedUntilMs = null;
    record.consecutiveFailures = 0;
    _scheduleSave();
    _changes.notify();
  }

  /// Marks a provider as user-forced; forced providers are never benched.
  static void setForced(String providerId, bool forced) {
    final id = _normalize(providerId);
    if (id.isEmpty) return;
    final changed = forced ? _forced.add(id) : _forced.remove(id);
    if (!changed) return;
    _scheduleSave();
    _changes.notify();
  }

  /// Whether the provider has been marked as user-forced.
  static bool isForced(String providerId) => _forced.contains(_normalize(providerId));

  /// Loads persisted health state from SharedPreferences, replacing memory.
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      _records.clear();
      _forced.clear();

      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final root = Map<String, dynamic>.from(decoded);
          final providers = root['providers'];
          if (providers is Map) {
            for (final entry in providers.entries) {
              final id = _normalize(entry.key.toString());
              final value = entry.value;
              if (id.isEmpty || value is! Map) continue;
              final record = _ProviderRecord.fromJson(Map<String, dynamic>.from(value));
              if (record != null) _records[id] = record;
            }
          }

          final forced = root['forced'];
          if (forced is List) {
            for (final id in forced) {
              if (id is String) {
                final normalized = _normalize(id);
                if (normalized.isNotEmpty) _forced.add(normalized);
              }
            }
          }
        }
      }

      _capRecords();
    } catch (e) {
      debugPrint('[ProviderHealth] load failed: $e');
    } finally {
      _changes.notify();
    }
  }

  /// Persists current health state to SharedPreferences.
  static Future<void> save() async {
    try {
      _capRecords();
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, dynamic>{
        'version': 1,
        'providers': {
          for (final entry in _records.entries) entry.key: entry.value.toJson(),
        },
        'forced': _forced.toList()..sort(),
      };
      await prefs.setString(_prefsKey, jsonEncode(payload));
    } catch (e) {
      debugPrint('[ProviderHealth] save failed: $e');
    }
  }

  static String _normalize(String providerId) => providerId.trim().toLowerCase();

  static int? _medianLatency(_ProviderRecord? record) {
    final samples = record?.latencies;
    if (samples == null || samples.isEmpty) return null;
    final sorted = List<int>.from(samples)..sort();
    final mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[mid];
    return (sorted[mid - 1] + sorted[mid]) ~/ 2;
  }

  static void _capRecords() {
    if (_records.length <= _maxEntries) return;
    final keys = _records.keys.toList()
      ..sort((a, b) {
        final cmp = _records[a]!.lastActivityMs.compareTo(_records[b]!.lastActivityMs);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
    final drop = _records.length - _maxEntries;
    for (var i = 0; i < drop; i++) {
      _records.remove(keys[i]);
    }
  }

  static void _scheduleSave() {
    if (_saveScheduled) return;
    _saveScheduled = true;
    scheduleMicrotask(() {
      _saveScheduled = false;
      unawaited(save());
    });
  }
}

class _ProviderRecord {
  final List<bool> recent = <bool>[];
  final List<int> latencies = <int>[];
  int consecutiveFailures = 0;
  int? benchedUntilMs;
  int lastActivityMs = 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'recent': recent,
        'latencies': latencies,
        'streak': consecutiveFailures,
        if (benchedUntilMs != null) 'benchedUntil': benchedUntilMs,
        'lastAt': lastActivityMs,
      };

  static _ProviderRecord? fromJson(Map<String, dynamic> json) {
    final record = _ProviderRecord();

    final rawRecent = json['recent'];
    if (rawRecent is List) {
      for (final value in rawRecent) {
        if (value is bool) record.recent.add(value);
      }
      if (record.recent.length > ProviderHealth._maxRecentOutcomes) {
        record.recent.removeRange(
          0,
          record.recent.length - ProviderHealth._maxRecentOutcomes,
        );
      }
    }

    final rawLatencies = json['latencies'];
    if (rawLatencies is List) {
      for (final value in rawLatencies) {
        if (value is int && value >= 0) record.latencies.add(value);
      }
      if (record.latencies.length > ProviderHealth._maxLatencySamples) {
        record.latencies.removeRange(
          0,
          record.latencies.length - ProviderHealth._maxLatencySamples,
        );
      }
    }

    final streak = json['streak'];
    if (streak is int && streak > 0) record.consecutiveFailures = streak;

    final until = json['benchedUntil'];
    if (until is int) record.benchedUntilMs = until;

    final lastAt = json['lastAt'];
    if (lastAt is int) record.lastActivityMs = lastAt;

    if (record.recent.isEmpty &&
        record.latencies.isEmpty &&
        record.consecutiveFailures == 0 &&
        record.benchedUntilMs == null) {
      return null;
    }
    return record;
  }
}

class _RankedProvider {
  final String id;
  final int inputIndex;
  final bool benched;
  final int successes;
  final int total;
  final int? medianLatencyMicros;

  const _RankedProvider({
    required this.id,
    required this.inputIndex,
    required this.benched,
    required this.successes,
    required this.total,
    required this.medianLatencyMicros,
  });
}

class _HealthChanges extends ChangeNotifier {
  void notify() => notifyListeners();
}
