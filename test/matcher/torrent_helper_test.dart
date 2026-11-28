import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/anitomy/anitomy.dart';
import 'package:senpwai/sources/shared/matcher/torrent.dart';
import 'package:senpwai/sources/shared/shared.dart';

void main() {
  group('expandTorrentTitleCandidates', () {
    test('adds stripped part and cour variants without duplicates', () {
      final variants = expandTorrentTitleCandidates([
        'SPY x FAMILY Part 2',
        'Frieren Cour 2',
        'Dandadan 2nd Season',
      ]);

      expect(variants, contains('SPY x FAMILY Part 2'));
      expect(variants, contains('SPY x FAMILY'));
      expect(variants, contains('Frieren Cour 2'));
      expect(variants, contains('Frieren'));
      expect(variants, contains('Dandadan 2nd Season'));
      expect(variants, contains('Dandadan'));
      expect(variants.toSet().length, variants.length);
    });
  });

  group('matchesPreferredTorrentLanguage', () {
    test('rejects explicit dub-only releases for Japanese preference', () {
      final parsed = parseFilename(
        '[SomeGroup] Series - 01 [English Dub][1080p].mkv',
      );

      expect(
        classifyTorrentLanguageSignal(parsed),
        TorrentLanguageSignal.dubbed,
      );
      expect(
        matchesPreferredTorrentLanguage(parsed, Language.japanese),
        isFalse,
      );
      expect(matchesPreferredTorrentLanguage(parsed, Language.english), isTrue);
    });

    test('accepts dual-audio releases for both preferences', () {
      final parsed = parseFilename(
        '[SomeGroup] Series - 01 [1080p][Dual Audio].mkv',
      );

      expect(
        classifyTorrentLanguageSignal(parsed),
        TorrentLanguageSignal.dualAudio,
      );
      expect(
        matchesPreferredTorrentLanguage(parsed, Language.japanese),
        isTrue,
      );
      expect(matchesPreferredTorrentLanguage(parsed, Language.english), isTrue);
    });

    test('rejects explicit sub-only releases for English preference', () {
      final parsed = parseFilename('[SomeGroup] Series - 01 [Sub][1080p].mkv');

      expect(
        classifyTorrentLanguageSignal(parsed),
        TorrentLanguageSignal.subbed,
      );
      expect(
        matchesPreferredTorrentLanguage(parsed, Language.english),
        isFalse,
      );
      expect(
        matchesPreferredTorrentLanguage(parsed, Language.japanese),
        isTrue,
      );
    });

    test('treats unlabeled releases as unknown instead of assuming audio', () {
      final parsed = parseFilename('[SomeGroup] Series - 01 [1080p].mkv');

      expect(
        classifyTorrentLanguageSignal(parsed),
        TorrentLanguageSignal.unknown,
      );
      expect(matchesPreferredTorrentLanguage(parsed, Language.english), isTrue);
      expect(
        matchesPreferredTorrentLanguage(parsed, Language.japanese),
        isTrue,
      );
    });
  });
}
