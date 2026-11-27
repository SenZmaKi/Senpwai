import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:senpwai/anilist/anilist.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/extension_protocol.dart';
import 'package:senpwai/extensions/isolate_extension_host.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/application_identity.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/download/download.dart';
import 'package:senpwai/shared/net/download/download_dio.dart';
import 'package:senpwai/shared/net/download/download_state.dart';
import 'package:senpwai/shared/net/download/shared.dart';
import 'package:senpwai/shared/net/net_config.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/shared/source_directory/source_directory.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/ui/components/browser_transport_host.dart';
import 'package:window_manager/window_manager.dart';

// Runs an installed browser-routed extension through the production worker
// with real WebViews, beside the built-in source it replaces. The sandboxed
// app can only read its own container, so install the extension into the
// app's data directory first:
//   ../senpwai-extensions/install.sh tokyoinsider
//   flutter test integration_test/browser_extension_test.dart -d macos
// Cloudflare may ask for verification in the test window; complete it there.
// Progress and failures go to integration_test.log in the app's support
// directory, since macOS runs do not forward the app's output.

const _source = AnimeSource.tokyoinsider;
const _extensionId = 'tokyoinsider';
const _anilistId = 21856; // My Hero Academia Season 2

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'extension matches, plans, refreshes and downloads like the built-in source',
    timeout: const Timeout(Duration(minutes: 30)),
    (tester) async {
      try {
        await _run(tester);
      } catch (error, stackTrace) {
        // macOS integration runs do not forward the app's output.
        await _report('FAILED: $error\n$stackTrace');
        rethrow;
      }
    },
  );
}

Future<void> _run(WidgetTester tester) async {
  setupLogger();
  final root = await Directory.systemTemp.createTemp('senpwai-it-');
  await _report('root: ${root.path}');
  await _install(root);
  await AppPersistence.initialize(rootDirectory: root);
  await configureFileLogging(AppPersistence.paths.logsDirectory);
  await _report('persistence ready');
  await tester.pumpWidget(
    const MaterialApp(home: BrowserTransportHost(child: SizedBox())),
  );
  // The window starts hidden until the app's main() reveals it, and
  // browser verification needs it visible.
  await windowManager.ensureInitialized();
  await windowManager.show();
  await windowManager.focus();
  await _report('browser host mounted');

  // A second worker with no extensions runs the built-in source.
  final builtIn = IsolateExtensionHost(
    config: ExtensionWorkerConfig(
      appDataRootPath: (await root.createTemp('builtin-')).path,
      userAgent: NetConfig.getInstance().userAgent,
    ),
    browserTransport: BrowserTransportService.instance,
    readSettings: () async => ExtensionWorkerSettings.from(
      SourceDirectory.instance,
      AppPersistence.settings,
    ),
  );
  addTearDown(builtIn.dispose);
  final extension = ExtensionHost.instance;

  final anime = (await AnilistUnauthenticatedClient().getAnimeById(
    _anilistId,
  ))!;
  await _report('anime: ${anime.title.display}');
  Future<Object> match(ExtensionHost host) async {
    final state = await host.resolveSource(
      anime,
      _source,
      const SourcePreferences(enabledSources: {_source}),
    );
    expect(state.isMatched, isTrue, reason: state.error);
    return (state.result! as TokyoinsiderSourceMatch).result;
  }

  final builtInMatch = await match(builtIn);
  await _report('built-in match: $builtInMatch');
  final extensionMatch = await match(extension) as ExtensionAnime;
  await _report('extension: $extensionMatch, built-in: $builtInMatch');
  expect('$builtInMatch', contains('/anime/${extensionMatch.id}'));

  final downloads = await root.createTemp('downloads-');
  DownloadRequest request(List<int> episodes) => DownloadRequest(
    anime: anime,
    source: _source,
    startEpisode: episodes.first,
    endEpisode: episodes.last,
    episodeNumbers: episodes,
    downloadFolder: downloads.path,
    fileTitle: 'MHA S2',
    resolution: Resolution.res1080p,
    language: Language.japanese,
  );
  final episodes = [24, 25, 999];
  final planned = await extension.plan(
    request: request(episodes),
    tokyoinsiderMatch: extensionMatch,
  );
  final expected = await builtIn.plan(
    request: request(episodes),
    tokyoinsiderMatch: builtInMatch,
  );
  List<String> describe(PreparedDownloadBatch batch) => [
    for (final job in batch.jobs.cast<PreparedHttpDownloadJob>())
      '${job.episodeNumber} ${job.fileName} ${job.totalBytes} '
          '${job.recovery?.sourceFileName} ${job.recovery?.resolution} '
          '${job.recovery?.language}',
  ];
  await _report('extension plan: ${describe(planned)}');
  expect(describe(planned), describe(expected));
  expect(planned.unavailableEpisodeNumbers, [999]);
  final job = planned.jobs.first as PreparedHttpDownloadJob;
  expect(job.recovery?.extensionSource, '$_extensionId/$_extensionId');

  final refreshed = await extension.refreshHttp(job);
  expect(refreshed.recovery?.sourceFileName, job.recovery?.sourceFileName);
  expect(refreshed.totalBytes, job.totalBytes);

  final download = Download(
    dio: createDownloadDio(userAgent: NetConfig.getInstance().userAgent),
    params: DownloadParams(
      url: refreshed.resolvedUrl,
      targetFile: File(refreshed.targetFilePath),
      sizeBytes: refreshed.totalBytes,
      numberOfParts: 8,
      headers: refreshed.headers,
    ),
  );
  await download.startAndWait();
  expect(download.state.status, DownloadStatus.completed);
  expect(await File(refreshed.targetFilePath).length(), refreshed.totalBytes);
  await _report('downloaded ${refreshed.fileName}');
  // Kept on failure for its logs.
  await root.delete(recursive: true);
}

/// Appends to `integration_test.log` in the app's support directory.
Future<void> _report(String message) async {
  final support = await getApplicationSupportDirectory();
  await File(
    path.join(support.path, 'integration_test.log'),
  ).writeAsString('$message\n', mode: FileMode.append);
}

/// Copies the extension from the app's real data directory.
Future<void> _install(Directory root) async {
  final support = await getApplicationSupportDirectory();
  final source = path.join(
    support.path,
    ApplicationIdentity.dataDirectory,
    'extensions',
    _extensionId,
  );
  final target = Directory(path.join(root.path, 'extensions', _extensionId));
  await target.create(recursive: true);
  for (final file in ['manifest.json', 'index.js']) {
    await File(path.join(source, file)).copy(path.join(target.path, file));
  }
}
