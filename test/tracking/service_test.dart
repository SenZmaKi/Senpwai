import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/tracking/repository.dart';
import 'package:senpwai/tracking/service.dart';
import 'package:senpwai/tracking/tracker.dart';

import '../support/support.dart';

void main() {
  setUpAll(setupTestApp);

  late Directory folder;
  late TrackingRepository repository;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('tracking-service-');
    repository = TrackingRepository(file: File('${folder.path}/tracked.json'));
    await repository.save([_tracked(1)]);
  });
  tearDown(() => folder.delete(recursive: true));

  TrackingService service() => TrackingService(
    readSettings: () => const AppSettings(),
    downloads: _Downloads(),
    repository: repository,
    trackedAnime: [_tracked(1)],
  );

  test('changes apply on top of what another engine saved', () async {
    final ui = service();
    addTearDown(ui.dispose);
    // A background run adds an anime the UI has not seen yet.
    await repository.save([_tracked(1), _tracked(2)]);

    await ui.updatePreferences(1, language: Language.english);

    final saved = await repository.load();
    expect(saved.map((item) => item.anilistId), [1, 2]);
    expect(saved.first.language, Language.english);
    expect(ui.current.trackedAnime.map((item) => item.anilistId), [1, 2]);
  });

  test('a check keeps preferences another engine saved meanwhile', () async {
    final checkedAt = DateTime.utc(2026, 6);
    final ui = TrackingService(
      readSettings: () => const AppSettings(),
      downloads: _Downloads(),
      repository: repository,
      trackedAnime: [_tracked(1)],
      tracker: AnimeTracker(
        now: () => checkedAt,
        loadAnime: (id) async => AnilistAnime(
          id: id,
          title: const AnilistTitle(romaji: 'Example'),
          episode: 3,
          episodes: 12,
          genres: const [],
        ),
        resolveLastEpisode: (_, _) async {
          // The user changes a preference in another engine mid-check.
          await repository.save([_tracked(1).copyWith(skipFillers: true)]);
          return 2;
        },
        prepareBatch: (_, _, _, _, _, _) => throw StateError('unexpected'),
      ),
    );
    addTearDown(ui.dispose);

    await ui.checkNow();

    expect((await repository.load()).single.skipFillers, isTrue);
  });

  test('reload picks up another engine\'s writes without saving', () async {
    final ui = service();
    addTearDown(ui.dispose);
    await repository.save([_tracked(1), _tracked(2)]);

    await ui.reload();

    expect(ui.current.trackedAnime.map((item) => item.anilistId), [1, 2]);
  });
}

TrackedAnime _tracked(int id) => TrackedAnime(
  anilistId: id,
  animeSnapshot: AnilistAnime(
    id: id,
    title: const AnilistTitle(romaji: 'Example'),
    genres: const [],
  ),
  downloadFolder: '/anime',
  resolution: Resolution.res1080p,
  language: Language.japanese,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

class _Downloads implements TrackingDownloads {
  @override
  Future<DownloadManagerState> snapshot() async => const DownloadManagerState();

  @override
  Future<EnqueuedDownloadsResult> enqueueBatch(
    PreparedDownloadBatch batch,
  ) async => const EnqueuedDownloadsResult(queuedCount: 1);
}
