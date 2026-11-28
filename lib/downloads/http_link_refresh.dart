import 'dart:async';
import 'package:dio/dio.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/planners/extension.dart';
import 'package:senpwai/extensions/js/extension_registry.dart';
import 'package:senpwai/shared/parallel.dart';

/// Runs in the extension worker; browser-gated requests are forwarded to the
/// UI isolate by its network stack.
/// Recovery never chooses another quality, audio track, or similarly named file.
class HttpLinkRefresh {
  static final _lane = AsyncLimiter(1);

  /// Jobs an extension planned are refreshed by that extension from
  /// [extensions].
  static Future<PreparedHttpDownloadJob> refresh(
    PreparedHttpDownloadJob job, {
    JsExtensionRegistry? extensions,
  }) async {
    final cancel = CancelToken();
    // Nest under the caller's scope so cancelling the call stops the refresh.
    currentRequestCancelToken()?.whenCancel.then((_) {
      if (!cancel.isCancelled) cancel.cancel('Source recovery cancelled');
    });
    final timeout = Timer(
      const Duration(seconds: 100),
      () => cancel.cancel('Source recovery timed out'),
    );
    try {
      return await _lane.run(
        () =>
            runWithRequestCancelToken(cancel, () => _refresh(job, extensions)),
      );
    } finally {
      timeout.cancel();
    }
  }

  static Future<PreparedHttpDownloadJob> _refresh(
    PreparedHttpDownloadJob job,
    JsExtensionRegistry? extensions,
  ) async {
    throwIfRequestScopeCancelled();
    final recipe = job.recovery;
    if (recipe == null) {
      throw const DownloadUserError(
        title: 'Download link expired',
        description:
            'This download has no saved source selection. Choose it again from the anime page.',
      );
    }
    final source = extensions?.source(job.source.value);
    if (source == null) {
      throw const DownloadUserError(
        title: 'Extension missing',
        description:
            'The extension that planned this download is no longer '
            'installed. Reinstall it or choose the episode again from the '
            'anime page.',
      );
    }
    return ExtensionDownloadPlanner(source, jobSource: job.source).refresh(job);
  }
}
