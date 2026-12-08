import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:senpwai/anilist/exceptions.dart';

/// Keeps the OAuth callback in the container instead of opening a host app.
Future<Uri> authenticateInContainer(Uri authorization, Uri redirect) async {
  final browser = _ContainerAuthBrowser(redirect);
  try {
    unawaited(
      browser
          .openUrlRequest(
            urlRequest: URLRequest(url: WebUri.uri(authorization)),
            settings: InAppBrowserClassSettings(
              webViewSettings: InAppWebViewSettings(
                incognito: true,
                useShouldOverrideUrlLoading: true,
              ),
            ),
          )
          .catchError((Object error, StackTrace stack) {
            if (!browser.result.isCompleted) {
              browser.result.completeError(error, stack);
            }
          }),
    );
    return await browser.result.future;
  } finally {
    if (browser.isOpened()) await browser.close();
  }
}

class _ContainerAuthBrowser extends InAppBrowser {
  final Uri redirect;
  final result = Completer<Uri>();

  _ContainerAuthBrowser(this.redirect);

  bool _accept(WebUri? url) {
    if (url == null) return false;
    final uri = Uri.parse(url.toString());
    if (uri.scheme != redirect.scheme ||
        uri.host != redirect.host ||
        uri.path != redirect.path) {
      return false;
    }
    if (!result.isCompleted) result.complete(uri);
    return true;
  }

  @override
  Future<NavigationActionPolicy> shouldOverrideUrlLoading(
    NavigationAction navigationAction,
  ) async => _accept(navigationAction.request.url)
      ? NavigationActionPolicy.CANCEL
      : NavigationActionPolicy.ALLOW;

  @override
  void onLoadStart(WebUri? url) => _accept(url);

  @override
  void onExit() {
    if (!result.isCompleted) {
      result.completeError(const AnilistException('Sign-in was canceled.'));
    }
  }
}
