import 'dart:async';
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

  TrackingService checking({
    required Future<int> Function(TrackingService service) onResolve,
  }) {
    late final TrackingService service;
    service = TrackingService(
      readSettings: () => const AppSettings(),
      downloads: _Downloads(),
      repository: repository,
      trackedAnime: [_tracked(1)],
      tracker: AnimeTracker(
        now: () => DateTime.utc(2026, 6),
        loadAnime: (id) async => AnilistAnime(
          id: id,
          title: const AnilistTitle(romaji: 'Example'),
          episode: 3,
          episodes: 12,
          genres: const [],
        ),
        resolveLastEpisode: (_, _) => onResolve(service),
        prepareBatch: (_, _, _, _, _, _) => throw StateError('unexpected'),
      ),
    );
    addTearDown(service.dispose);
    return service;
  }

  test('a check keeps a preference changed while it ran', () async {
    final tracking = checking(
      onResolve: (service) async {
        await service.updatePreferences(1, skipFillers: true);
        return 2;
      },
    );

    await tracking.checkNow();

    expect((await repository.load()).single.skipFillers, isTrue);
    expect(tracking.current.trackedAnime.single.skipFillers, isTrue);
  });

  test('a check requested while one runs waits for it', () async {
    final release = Completer<void>();
    var resolves = 0;
    final tracking = checking(
      onResolve: (_) async {
        resolves++;
        await release.future;
        return 2;
      },
    );

    final first = tracking.checkNow();
    final second = tracking.checkNow();
    await Future<void>.delayed(Duration.zero);
    release.complete();
    await Future.wait([first, second]);

    expect(resolves, 1);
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
