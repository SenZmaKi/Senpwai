import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:senpwai/anilist/constants.dart' as constants;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/anilist/exceptions.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:senpwai/shared/application_distribution.dart';
import 'package:senpwai/anilist/client/container_auth_browser.dart';

final _log = Logger("senpwai.anilist.auth");

class AnilistAuthenticatorClient {
  final _dio = GlobalDio.getInstance();
  String? token;

  Future<String?> restoreToken() async {
    token = await AppPersistence.secureTokenStore.readAnilistToken();
    return token;
  }

  Future<void> clearToken() async {
    token = null;
    await AppPersistence.secureTokenStore.deleteAnilistToken();
  }

  Future<bool> isAuthenticated() async {
    final resolvedToken = token;
    if (resolvedToken == null) {
      return false;
    }
    return isValidToken(token: resolvedToken);
  }

  Future<bool> isValidToken({required String token}) async {
    try {
      await fetchViewer(accessToken: token);
      return true;
    } on DioException {
      return false;
    } on AnilistException {
      return false;
    }
  }

  Future<AnilistViewer> fetchViewer({String? accessToken}) async {
    const query = r'''
      query {
        Viewer {
          id
          name
          avatar { large medium }
        }
      }
    ''';
    final resolvedToken = accessToken ?? token;
    final response = await _dio.post<Map<String, dynamic>>(
      constants.Constants.apiEntryPoint,
      data: {"query": query},
      options: Options(
        headers: resolvedToken == null
            ? null
            : {"Authorization": "Bearer $resolvedToken"},
      ),
    );
    final data = response.data;
    if (data == null) {
      throw const AnilistEmptyResponseException();
    }
    _throwIfGraphqlErrors(data);
    final viewerJson = data['data']?['Viewer'] as Map<String, dynamic>?;
    if (viewerJson == null) {
      throw const AnilistEmptyResponseException();
    }
    return AnilistViewer.fromJson(viewerJson);
  }

  void _throwIfGraphqlErrors(Map<String, dynamic> data) {
    final errorsJson = data["errors"];
    if (errorsJson is! List || errorsJson.isEmpty) {
      return;
    }
    final errors = errorsJson
        .whereType<Map<String, dynamic>>()
        .map(AnilistGraphqlError.fromJson)
        .toList();
    throw AnilistGraphqlException(errors);
  }

  Future<void> setToken(String newToken) async {
    final isValid = await isValidToken(token: newToken);
    if (!isValid) {
      throw const AnilistInvalidTokenException();
    }
    token = newToken;
    await AppPersistence.secureTokenStore.writeAnilistToken(newToken);
  }

  Uri _buildAuthorizationUrl() {
    final query = {
      "client_id": constants.Constants.clientId,
      "response_type": "token",
    };
    return Uri.parse(
      constants.Constants.oauthAuthorizeUrl,
    ).replace(queryParameters: query);
  }

  Future<void> openAuthenticationPage() async {
    final url = _buildAuthorizationUrl();
    if (kIsWeb) {
      final ok = await launchUrl(url, webOnlyWindowName: "_self");
      if (!ok) {
        throw const AnilistAuthUrlOpenException();
      }
      return;
    }
    final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!ok) {
      throw const AnilistAuthUrlOpenException();
    }
  }

  Future<String> authenticate() async {
    _log.infoWithMetadata("Starting AniList auth flow");

    if (kIsWeb) {
      throw UnsupportedError("Web auth flow is not supported");
    }

    if (ApplicationDistribution.isContainer) {
      final uri = await authenticateInContainer(
        _buildAuthorizationUrl(),
        Uri.parse(constants.Constants.authRedirectUri),
      );
      return _storeAuthenticationRedirect(uri);
    }

    final appLinks = AppLinks();
    final completer = Completer<Uri>();

    final subscription = appLinks.uriLinkStream.listen(
      (uri) {
        final redirect = Uri.parse(constants.Constants.authRedirectUri);
        if (uri.scheme == redirect.scheme &&
            uri.host == redirect.host &&
            uri.path == redirect.path) {
          if (!completer.isCompleted) completer.complete(uri);
        }
      },
      onError: (err) {
        if (!completer.isCompleted) completer.completeError(err);
      },
    );

    try {
      await openAuthenticationPage();

      final uri = await completer.future;
      return await _storeAuthenticationRedirect(uri);
    } finally {
      await subscription.cancel();
    }
  }

  Future<String> _storeAuthenticationRedirect(Uri uri) async {
    final params = Uri.splitQueryString(uri.fragment);
    final newToken = params['access_token'];
    if (newToken == null || newToken.isEmpty) {
      throw const AnilistAuthMissingTokenException();
    }
    token = newToken;
    await AppPersistence.secureTokenStore.writeAnilistToken(newToken);
    return newToken;
  }
}
