import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/downloads/isolate_runtime.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/repository.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/ui/components/app.dart';
import 'package:senpwai/ui/components/toast.dart';
import 'package:senpwai/updates/models.dart';
import 'package:senpwai/updates/update_transfer.dart';

class DownloadManagerNotifier extends Notifier<DownloadManagerState> {
  static final provider =
      NotifierProvider<DownloadManagerNotifier, DownloadManagerState>(
        DownloadManagerNotifier.new,
      );

  late final DownloadIsolateRuntime _runtime;
  StreamSubscription<DownloadManagerState>? _stateSubscription;
  Future<void>? _resumingWaitingForApp;

  @override
  DownloadManagerState build() {
    final settings = ref.read(AppSettingsNotifier.provider);
    _runtime = DownloadIsolateRuntime(
      initialMaxDownloadBytesPerSecond:
          settings.downloads.maxDownloadBytesPerSecond,
      initialMaxActiveHttpDownloads: settings.downloads.maxActiveDownloads,
      initialHttpConnectionsPerDownload:
          settings.downloads.connectionsPerDownload,
      downloadUserAgent: _downloadUserAgent,
      initialTorrentSettings: settings.torrent,
      appDataRootPath: AppPersistence.paths.rootDirectory.path,
      onError: _showGlobalError,
      // Starting resumes the saved queue; Android's download service decides
      // when that is allowed.
      startNow: !Platform.isAndroid,
    );
    _stateSubscription = _runtime.stateStream.listen((next) {
      state = next;
      _resumeWaitingForApp();
    });
    final browserAttached = BrowserTransportService.instance.hostAttached;
    browserAttached.addListener(_resumeWaitingForApp);
    ref.listen(AppSettingsNotifier.provider.select((s) => s.torrent), (
      _,
      next,
    ) {
      _runtime.updateTorrentSettings(next);
    });
    ref.listen(
      AppSettingsNotifier.provider.select(
        (s) => (
          maxBytesPerSecond: s.downloads.maxDownloadBytesPerSecond,
          maxActiveDownloads: s.downloads.maxActiveDownloads,
          connectionsPerDownload: s.downloads.connectionsPerDownload,
        ),
      ),
      (_, next) {
        _runtime.updateHttpDownloadSettings(
          maxBytesPerSecond: next.maxBytesPerSecond,
          maxActiveDownloads: next.maxActiveDownloads,
          connectionsPerDownload: next.connectionsPerDownload,
          userAgent: _downloadUserAgent,
        );
      },
    );
    ref.onDispose(() {
      browserAttached.removeListener(_resumeWaitingForApp);
      unawaited(_stateSubscription?.cancel());
      unawaited(_runtime.dispose());
    });
    return _runtime.currentState;
  }

  /// Downloads whose source needs the app's browser park until it is back;
  /// this resumes them once it is.
  void _resumeWaitingForApp() {
    if (_resumingWaitingForApp != null ||
        !BrowserTransportService.instance.hostAttached.value ||
        !state.items.any(
          (item) => item.status == DownloadQueueStatus.waitingForApp,
        )) {
      return;
    }
    _resumingWaitingForApp = _runtime
        .resumeWaitingForApp()
        .catchError((Object _) {})
        .whenComplete(() => _resumingWaitingForApp = null);
  }

  String get _downloadUserAgent =>
      GlobalDio.getInstance().options.headers['User-Agent']?.toString() ?? '';

  /// On Android, starts the download service first and throws
  /// [DownloadServiceStartNotAllowed] when Android refuses.
  Future<EnqueuedDownloadsResult> enqueueBatch(PreparedDownloadBatch batch) =>
      _protected(() => _runtime.enqueueBatch(batch));

  /// Starts the download isolate, which resumes the saved queue.
  void startRuntime() => _runtime.start();

  /// The queue, read from disk while the download isolate hasn't started.
  Future<DownloadManagerState> snapshot() async {
    if (_runtime.started) return _runtime.restoredState();
    final saved = await DownloadRepository(
      AppPersistence.paths.downloadQueueFile,
    ).load();
    return saved.state;
  }

  UpdateTransferState get currentUpdateState => _runtime.currentUpdateState;

  Stream<UpdateTransferState> get updateStateStream =>
      _runtime.updateStateStream;

  /// On Android, starts the download service first, like [enqueueBatch].
  Future<void> downloadUpdate(AppRelease release, UpdateArtifact artifact) =>
      _protected(() => _runtime.downloadUpdate(release, artifact));

  /// Set by [AndroidDownloadService], which listens to this notifier and so
  /// can't be read from it: starts the download service around [action].
  Future<T> Function<T>(Future<T> Function() action)? serviceBarrier;

  Future<T> _protected<T>(Future<T> Function() action) {
    if (!Platform.isAndroid) return action();
    final barrier = serviceBarrier;
    if (barrier == null) {
      throw StateError('The Android download service is not running.');
    }
    return barrier(action);
  }

  Future<void> cancelUpdateDownload() => _runtime.cancelUpdateDownload();

  Future<void> checkpoint() => _runtime.checkpoint();

  Future<void> prepareForExit() =>
      Platform.isAndroid ? _runtime.checkpoint() : _runtime.dispose();

  Future<void> pause(String id) => _runtime.pause(id);

  Future<void> resume(String id) => _runtime.resume(id);

  Future<void> cancel(String id) => _runtime.cancel(id);

  Future<void> pauseBatch(String batchId) => _runtime.pauseBatch(batchId);

  Future<void> resumeBatch(String batchId) => _runtime.resumeBatch(batchId);

  Future<void> cancelBatch(String batchId) => _runtime.cancelBatch(batchId);

  void reorder(int oldIndex, int newIndex) {
    _runtime.reorder(oldIndex, newIndex);
  }

  void reorderBatch(int oldIndex, int newIndex) {
    _runtime.reorderBatch(oldIndex, newIndex);
  }

  void reorderBatchItem(String batchId, int oldIndex, int newIndex) {
    _runtime.reorderBatchItem(batchId, oldIndex, newIndex);
  }

  void clearHistory() {
    _runtime.clearHistory();
  }

  void dismiss(String id) {
    _runtime.dismiss(id);
  }

  void seedMockDownloads() {
    if (!kDebugMode) return;
    _runtime.seedMockDownloads();
  }

  void _showGlobalError({
    required String title,
    required String description,
    String? copyPayload,
  }) {
    final context = App.navigatorKey.currentContext;
    if (context == null) return;
    AppToast.showError(
      context,
      title: title,
      description: description,
      copyPayload: copyPayload,
    );
  }
}
