import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/sources/shared/shared.dart';

void main() {
  test('keeps torrent preferences saved under their Nyaa names', () {
    final sources = SourcePreferences.fromJson({
      'nyaaDefaultFilters': {'minSeeders': 5, 'sort': 'seeders'},
      'skipNyaaReviewWhenUnambiguous': true,
      'skipUnavailableNyaaEpisodes': true,
    });
    expect(sources.torrentDefaultFilters.minSeeders, 5);
    expect(sources.torrentDefaultFilters.sort.name, 'seeders');
    expect(sources.skipTorrentReviewWhenUnambiguous, isTrue);
    expect(sources.skipUnavailableTorrentEpisodes, isTrue);
  });

  group('AppSettings', () {
    test('defaults match functional settings plan', () {
      final settings = AppSettings.defaults();

      expect(settings.schemaVersion, AppSettings.currentSchemaVersion);
      expect(settings.content.titleLanguage, TitleLanguagePreference.romaji);
      expect(settings.content.showAdultContent, isFalse);
      expect(settings.content.defaultResolution, Resolution.res1080p);
      expect(settings.content.defaultAudioLanguage, Language.japanese);
      // No sources ship with the app; installed ones start enabled.
      expect(settings.sources.disabledSources, isEmpty);
      expect(settings.sources.priority, isEmpty);
      expect(settings.storage.imageCacheMaxBytes, 50 * 1024 * 1024);
      expect(settings.anilist.trackerCheckIntervalHours, 1);
      expect(settings.notifications.enabled, isTrue);
      expect(settings.notifications.permissionDenied, isFalse);
      expect(settings.notifications.showWindowsProgressNotification, isFalse);
      expect(
        settings.notifications.downloadStyle,
        DownloadNotificationStyle.batchCompletion,
      );
    });

    test('round trips through json and tolerates unknown fields', () {
      final settings = AppSettings.defaults().copyWith(
        content: const ContentPreferences(
          titleLanguage: TitleLanguagePreference.native,
          showAdultContent: true,
          defaultResolution: Resolution.res720p,
        ),
        sources: const SourcePreferences(
          disabledSources: {SourceId('example/episodes')},
          priority: [SourceId('example/torrents'), SourceId('example/other')],
          extensionSettings: {
            'example': {'mirror': 'backup', 'trusted': true},
          },
        ),
        notifications: const NotificationPreferences(
          enabled: false,
          permissionDenied: true,
          downloadStyle: DownloadNotificationStyle.episodeCompletion,
          showWindowsProgressNotification: true,
        ),
      );
      final json = settings.toJson()..['futureField'] = 'ignored';

      final decoded = AppSettings.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
      );

      expect(decoded.content.titleLanguage, TitleLanguagePreference.native);
      expect(decoded.content.showAdultContent, isTrue);
      expect(decoded.content.defaultResolution, Resolution.res720p);
      expect(decoded.sources.extensionSettings, {
        'example': {'mirror': 'backup', 'trusted': true},
      });
      expect(decoded.sources.disabledSources, {
        const SourceId('example/episodes'),
      });
      expect(
        decoded.sources.priority.first,
        const SourceId('example/torrents'),
      );
      expect(decoded.notifications.enabled, isFalse);
      expect(decoded.notifications.permissionDenied, isTrue);
      expect(decoded.notifications.showWindowsProgressNotification, isTrue);
      expect(
        decoded.notifications.downloadStyle,
        DownloadNotificationStyle.episodeCompletion,
      );
    });

    test('preserves zero image cache limit as unlimited', () {
      final settings = AppSettings.fromJson({
        'storage': {'imageCacheMaxBytes': 0},
      });

      expect(settings.storage.imageCacheMaxBytes, 0);
    });
  });
}
