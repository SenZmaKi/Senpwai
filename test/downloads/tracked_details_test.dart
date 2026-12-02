import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/anime_download_session.dart';
import 'package:senpwai/downloads/manager.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/extensions/source_catalog.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/tracking/notifier.dart';

import '../support/support.dart';

void main() {
  setUpAll(setupTestApp);

  _sourcesAppearAfterInstall();

  test(
    'details starts from tracking; edits stay local until untrack/retrack',
    () async {
      final folder = await Directory.systemTemp.createTemp('tracked-details-');
      addTearDown(() => folder.delete(recursive: true));
      const anime = AnilistAnime(
        id: 1,
        title: AnilistTitle(romaji: 'Example'),
        genres: [],
        episode: 3,
      );
      final tracked = [
        TrackedAnime(
          anilistId: 1,
          animeSnapshot: anime,
          downloadFolder: folder.path,
          preferredSource: const SourceId('example/torrents'),
          sourceSelectedByUser: true,
          resolution: Resolution.res720p,
          language: Language.english,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ];
      AppPersistence.trackedAnime = tracked;
      await AppPersistence.trackingRepository.save(tracked);
      final provider = AnimeDownloadSessionNotifier.provider(anime);
      final container = ProviderContainer(
        overrides: [
          AnimeDownloadSessionNotifier.provider.overrideWith2(
            (value) => AnimeDownloadSessionNotifier(
              value,
              extensionHost: _Extensions(),
            ),
          ),
          DownloadManagerNotifier.provider.overrideWith(_Downloads.new),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      final initial = container.read(provider);
      expect(initial.selectedResolution, Resolution.res720p);
      expect(initial.selectedLanguage, Language.english);
      expect(initial.selectedSource, const SourceId('example/torrents'));
      expect(initial.downloadFolder, folder.path);
      // Allow location/source initialization to finish before editing.
      for (
        var count = 0;
        count < 100 && !container.read(provider).allSourcesResolved;
        count++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(container.read(provider).allSourcesResolved, isTrue);
      final notifier = container.read(provider.notifier);
      notifier.setResolution(Resolution.res480p);
      notifier.setLanguage(Language.japanese);
      expect(
        container
            .read(TrackingNotifier.provider)
            .trackedAnime
            .single
            .resolution,
        Resolution.res720p,
      );
      expect(
        container.read(TrackingNotifier.provider).trackedAnime.single.language,
        Language.english,
      );
      await notifier.setTrackingEnabled(false);
      await notifier.setTrackingEnabled(true);
      final retracked = container
          .read(TrackingNotifier.provider)
          .trackedAnime
          .single;
      expect(retracked.resolution, Resolution.res480p);
      expect(retracked.language, Language.japanese);
      expect(retracked.preferredSource, const SourceId('example/torrents'));
      expect(retracked.downloadFolder, folder.path);
    },
  );
}

void _sourcesAppearAfterInstall() {
  test('matches sources installed while the anime is open', () async {
    const anime = AnilistAnime(
      id: 2,
      title: AnilistTitle(romaji: 'Other'),
      genres: [],
      episode: 3,
    );
    final extensions = _InstallingExtensions();
    final provider = AnimeDownloadSessionNotifier.provider(anime);
    final container = ProviderContainer(
      overrides: [
        AnimeDownloadSessionNotifier.provider.overrideWith2(
          (value) =>
              AnimeDownloadSessionNotifier(value, extensionHost: extensions),
        ),
        DownloadManagerNotifier.provider.overrideWith(_Downloads.new),
        ExtensionsNotifier.provider.overrideWith(_Catalog.new),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(subscription.close);
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 50));
    await settle();
    expect(container.read(provider).selectedSource, isNull);

    extensions.installed = true;
    (container.read(ExtensionsNotifier.provider.notifier) as _Catalog).reload();
    await settle();

    expect(
      container.read(provider).selectedSource,
      const SourceId('example/torrents'),
    );
  });
}

class _Extensions extends Fake implements ExtensionHost {
  @override
  Future<ResolvedSourceMatches> resolveAll(
    AnilistAnimeBase anime,
    SourcePreferences preferences,
  ) async => const ResolvedSourceMatches({
    SourceId('example/episodes'): SourceMatchState.failed('No match'),
    SourceId('example/torrents'): SourceMatchState.matched(true),
  });
}

class _Downloads extends DownloadManagerNotifier {
  @override
  DownloadManagerState build() => const DownloadManagerState();
}

class _Catalog extends ExtensionsNotifier {
  @override
  ExtensionsState build() =>
      const ExtensionsState(catalog: SourceCatalog.empty);

  // A fresh catalog, as a reload after an install produces.
  void reload() => state = state.copyWith(catalog: SourceCatalog([...[]]));
}

class _InstallingExtensions extends Fake implements ExtensionHost {
  var installed = false;

  @override
  Future<ResolvedSourceMatches> resolveAll(
    AnilistAnimeBase anime,
    SourcePreferences preferences,
  ) async => ResolvedSourceMatches({
    if (installed)
      const SourceId('example/torrents'): const SourceMatchState.matched(true),
  });
}
