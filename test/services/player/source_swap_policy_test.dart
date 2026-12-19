import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/services/player/source_swap_policy.dart';

StreamSource _source({
  String? name,
  String? title,
  String? url,
  String? externalUrl,
  String? providerId,
  String addonName = 'Torrentio',
  String? infoHash,
}) {
  return StreamSource(
    name: name,
    title: title,
    url: url,
    externalUrl: externalUrl,
    providerId: providerId,
    addonName: addonName,
    infoHash: infoHash,
  );
}

StreamSource _debridSource({
  String name = '[RD+] 1080p',
  String? providerId,
  String addonName = 'Torrentio',
}) {
  return _source(
    name: name,
    title: '1080p',
    url: 'https://example.com/movie.mkv',
    providerId: providerId,
    addonName: addonName,
  );
}

void main() {
  group('isDebridStream', () {
    test('covers [RD+] tag, debrid URL host, debridReady magnet, non-debrid HTTP', () {
      final tagged = _source(name: '[RD+] 1080p', url: 'https://example.com/v.mkv');
      final urlHost = _source(
        name: 'cached',
        url: 'https://fps.real-debrid.com/download/abc',
      );
      final externalHost = _source(
        name: 'cached',
        externalUrl: 'https://api.alldebrid.com/files/1',
      );
      final magnet = _source(
        name: 'magnet link',
        url: 'magnet:?xt=urn:btih:abc',
      );
      final plainHttp = _source(
        name: 'Direct HTTP',
        title: '720p',
        url: 'https://example.com/stream.mp4',
      );

      expect(isDebridStream(tagged), isTrue);
      expect(isDebridStream(urlHost), isTrue);
      expect(isDebridStream(externalHost), isTrue);
      expect(isDebridStream(magnet, debridReady: true), isTrue);
      expect(isDebridStream(magnet), isFalse);
      expect(isDebridStream(plainHttp), isFalse);
      expect(isDebridStream(plainHttp, debridReady: true), isFalse);
    });

    test('matches every debrid tag marker with trailing punctuation', () {
      for (final tag in ['[TB+]', '[AD]', '[PM ]', '[DL-'] ) {
        expect(
          isDebridStream(_source(name: 'Movie $tag 1080p')),
          isTrue,
          reason: 'expected $tag to be detected',
        );
      }
    });
  });

  group('start timeout', () {
    test('1080p source promises quality and counts one swap', () {
      final policy = SourceSwapPolicy();
      final source = _source(
        name: 'Source',
        title: '1080p',
        url: 'https://example.com/v.mkv',
      );

      final decision = policy.onStartTimeout(source, currentHeight: 1080);

      expect(decision.isNext, isTrue);
      expect(decision.isStop, isFalse);
      expect(decision.preferQuality, isTrue);
      expect(decision.wholeProvider, isFalse);
      expect(decision.keepPosition, isFalse);
      expect(decision.skipDebrid, isFalse);
      expect(decision.notice, SourceSwapPolicy.tryingAnotherNotice);
      expect(policy.swaps, 1);
    });

    test('unknown quality and zero height do not prefer quality', () {
      final policy = SourceSwapPolicy();
      final source = _source(
        name: 'Source',
        title: 'SD',
        url: 'https://example.com/v.mkv',
      );

      final withoutHeight = policy.onStartTimeout(source);
      expect(withoutHeight.isNext, isTrue);
      expect(withoutHeight.preferQuality, isFalse);
      expect(withoutHeight.notice, SourceSwapPolicy.tryingAnotherNotice);
      expect(policy.swaps, 1);

      final zeroHeight = policy.onStartTimeout(source, currentHeight: 0);
      expect(zeroHeight.isNext, isTrue);
      expect(zeroHeight.preferQuality, isFalse);
      expect(policy.swaps, 2);
    });
  });

  group('stall', () {
    test('swaps whole provider, keeps position, prefers quality', () {
      final policy = SourceSwapPolicy();
      final source = _source(
        name: 'Source',
        title: '1080p',
        url: 'https://example.com/v.mkv',
      );

      final decision = policy.onStall(source, currentHeight: 720);

      expect(decision.isNext, isTrue);
      expect(decision.wholeProvider, isTrue);
      expect(decision.preferQuality, isTrue);
      expect(decision.keepPosition, isTrue);
      expect(decision.skipDebrid, isFalse);
      expect(decision.notice, SourceSwapPolicy.stallNotice);
      expect(policy.swaps, 1);
    });
  });

  group('debrid auth failure', () {
    test('skips debrid once, shows notice first time only, affects matching keys only', () {
      final policy = SourceSwapPolicy();
      final rdA = _debridSource(providerId: 'RD');
      final rdB = _debridSource(providerId: ' rd ');
      final tb = _debridSource(providerId: 'tb');
      final addon = _debridSource(name: '[RD+] 720p', addonName: 'AddonX');
      final direct = _source(
        name: 'Direct HTTP',
        title: '1080p',
        url: 'https://example.com/stream.mp4',
      );

      final first = policy.onDebridAuthFailure(rdA, currentHeight: 1080);

      expect(first.isNext, isTrue);
      expect(first.skipDebrid, isTrue);
      expect(first.preferQuality, isTrue);
      expect(first.notice, SourceSwapPolicy.debridExpiredNotice);
      expect(policy.failedDebridKeys, contains('rd'));
      expect(policy.skips(rdA), isTrue);
      expect(policy.skips(rdB), isTrue);
      expect(policy.skips(addon), isFalse);
      expect(policy.skips(tb), isFalse);
      expect(policy.skips(direct), isFalse);

      final second = policy.onDebridAuthFailure(tb, currentHeight: 1080);
      expect(second.isNext, isTrue);
      expect(second.skipDebrid, isTrue);
      expect(second.notice, isNull);
      expect(policy.failedDebridKeys, containsAll(<String>['rd', 'tb']));
      expect(policy.skips(tb), isTrue);
      expect(policy.skips(addon), isFalse);
    });

    test('providerId absent falls back to addonName', () {
      final policy = SourceSwapPolicy();
      final addonA = _debridSource(name: '[RD+] 1080p', addonName: 'AddonA');
      final addonB = _debridSource(name: '[RD+] 720p', addonName: 'AddonB');

      final decision = policy.onDebridAuthFailure(addonA);

      expect(decision.skipDebrid, isTrue);
      expect(policy.failedDebridKeys, contains('addona'));
      expect(policy.skips(addonA), isTrue);
      expect(policy.skips(addonB), isFalse);
    });

    test('failedDebridKeys is unmodifiable', () {
      final policy = SourceSwapPolicy();
      expect(
        () => policy.failedDebridKeys.add('rd'),
        throwsUnsupportedError,
      );
    });
  });

  group('cap', () {
    test('stops all swap paths once maxSwaps reached', () {
      final policy = SourceSwapPolicy(maxSwaps: 2);
      final source = _source(
        name: 'Source',
        title: '1080p',
        url: 'https://example.com/v.mkv',
      );

      expect(policy.onStartTimeout(source).isNext, isTrue);
      expect(policy.onStall(source).isNext, isTrue);
      expect(policy.swaps, 2);
      expect(policy.capReached, isTrue);

      final timeout = policy.onStartTimeout(source);
      expect(timeout.isStop, isTrue);
      expect(timeout.isNext, isFalse);
      expect(timeout.stopMessage, SourceSwapPolicy.noWorkingSourceMessage);

      final stall = policy.onStall(source);
      expect(stall.isStop, isTrue);
      expect(stall.stopMessage, SourceSwapPolicy.noWorkingSourceMessage);

      final failure = policy.onFailure(source);
      expect(failure.isStop, isTrue);
      expect(failure.stopMessage, SourceSwapPolicy.noWorkingSourceMessage);

      final debrid = policy.onDebridAuthFailure(source);
      expect(debrid.isStop, isTrue);
      expect(debrid.stopMessage, SourceSwapPolicy.noWorkingSourceMessage);
      expect(policy.swaps, 2);
    });

    test('clamps maxSwaps to at least 1', () {
      final policy = SourceSwapPolicy(maxSwaps: 0);
      final source = _source(
        name: 'Source',
        url: 'https://example.com/v.mkv',
      );

      expect(policy.maxSwaps, 1);
      expect(policy.capReached, isFalse);
      expect(policy.onStartTimeout(source).isNext, isTrue);
      expect(policy.capReached, isTrue);
      expect(policy.onStartTimeout(source).isStop, isTrue);
    });

    test('debrid stop on cap does not consume the first-time notice', () {
      final policy = SourceSwapPolicy(maxSwaps: 1);
      final debrid = _debridSource(providerId: 'rd');

      expect(policy.onStartTimeout(debrid).isNext, isTrue);
      final stopped = policy.onDebridAuthFailure(debrid);
      expect(stopped.isStop, isTrue);
      expect(policy.failedDebridKeys, contains('rd'));
      expect(policy.skips(debrid), isTrue);

      final policy2 = SourceSwapPolicy(maxSwaps: 1);
      expect(policy2.onDebridAuthFailure(debrid).isNext, isTrue);
      expect(
        policy2.onDebridAuthFailure(debrid).isStop,
        isTrue,
      );
    });
  });

  group('onFailure', () {
    test('passes through flags and custom notice with quality preference', () {
      final policy = SourceSwapPolicy();
      final source = _source(
        name: 'Source',
        title: '1080p',
        url: 'https://example.com/v.mkv',
      );

      final decision = policy.onFailure(
        source,
        wholeProvider: true,
        keepPosition: true,
        notice: 'Retrying',
      );

      expect(decision.isNext, isTrue);
      expect(decision.wholeProvider, isTrue);
      expect(decision.keepPosition, isTrue);
      expect(decision.preferQuality, isTrue);
      expect(decision.skipDebrid, isFalse);
      expect(decision.notice, 'Retrying');

      final defaulted = policy.onFailure(source);
      expect(defaulted.notice, SourceSwapPolicy.tryingAnotherNotice);
      expect(policy.swaps, 2);
    });
  });
}
