import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:senpwai/anitomy/anitomy.dart' as anitomy;
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/browser_transport/routing.dart';
import 'package:senpwai/shared/net/interceptors/cookie_manager.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/net/net_config.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';
import 'package:senpwai/sources/shared/shared.dart';

/// Parsed documents and selected elements of one call. JS holds only their
/// ids; they are released when the call ends.
class HtmlHandles {
  final _nodes = <Node>[];

  int _add(Node node) {
    if (_nodes.length >= _maxHtmlNodesPerCall) {
      throw const ExtensionHostException(
        'Too many HTML nodes held by one call',
      );
    }
    _nodes.add(node);
    return _nodes.length - 1;
  }

  void clear() => _nodes.clear();

  Node _get(Object? id) {
    if (id is int && id >= 0 && id < _nodes.length) return _nodes[id];
    throw ArgumentError('Unknown HTML node $id');
  }
}

/// The primitives an extension reaches through `ctx`. Each runs in the
/// request cancellation scope of the call that issued it.
const _maxRedirects = 5;

/// Bounds Dart-side memory an extension can hold outside its JS heap.
const _maxHtmlNodesPerCall = 100000;

/// How long form sessions outlive the extension's last call, so a planner
/// resolving links one after another keeps reusing them.
const _formSessionGrace = Duration(seconds: 5);

/// Statuses a CDN answers when the site behind it is down.
const _siteDownStatuses = {502, 504, 521, 522, 523, 530};

class JsHostApi {
  /// Told when a request suggests the extension's site moved or went down.
  static void Function(String extensionId)? onUnreachable;

  final ExtensionManifest manifest;
  final Dio Function() _dio;

  /// Browser form sessions are pooled per host while the extension is busy.
  final _formBatches = <String, BrowserFormSessionBatch>{};
  Timer? _formBatchRelease;

  JsHostApi(this.manifest, {Dio Function()? dio})
    : _dio = dio ?? GlobalDio.getInstance;

  /// The extension started a call; pooled form sessions stay open.
  void busy() {
    _formBatchRelease?.cancel();
    _formBatchRelease = null;
  }

  /// The extension has no calls left; pooled form sessions close soon.
  void idle() {
    if (_formBatches.isEmpty) return;
    _formBatchRelease?.cancel();
    _formBatchRelease = Timer(_formSessionGrace, releaseFormSessions);
  }

  void releaseFormSessions() {
    _formBatchRelease?.cancel();
    _formBatchRelease = null;
    final batches = [..._formBatches.values];
    _formBatches.clear();
    for (final batch in batches) {
      unawaited(batch.close());
    }
  }

  Future<Object?> handle(
    HtmlHandles handles,
    String op,
    Map<String, Object?> args,
  ) async => switch (op) {
    'http' => _http(args),
    'html.parse' => handles._add(html.parse(args['text'] as String)),
    'html.select' => _select(handles, args),
    'crypto.digest' => _digest(args),
    'crypto.aesDecrypt' => _aesDecrypt(args),
    'media.parseFileNames' => _parseFileNames(args),
    'sleep' => _sleep(args['milliseconds'] as int),
    _ => throw ExtensionHostException('Unknown host operation "$op"'),
  };

  Future<Map<String, Object?>> _http(Map<String, Object?> args) async {
    try {
      final response = await _request(args);
      if (_siteDownStatuses.contains(response['status'])) _reportUnreachable();
      return response;
    } on DioException catch (error) {
      // Dio wraps adapter failures; callers retry on the unwrapped one.
      if (error.error case final BrowserUnavailableException unavailable) {
        throw unavailable;
      }
      // Offline requests wait in the connectivity interceptor, so these
      // failures happened with a working connection.
      if (_siteDownStatuses.contains(error.response?.statusCode) ||
          (error.response == null &&
              (error.type == DioExceptionType.connectionError ||
                  error.type == DioExceptionType.connectionTimeout ||
                  error.type == DioExceptionType.badCertificate))) {
        _reportUnreachable();
      }
      rethrow;
    }
  }

  void _reportUnreachable() => onUnreachable?.call(manifest.id);

  Future<Map<String, Object?>> _request(Map<String, Object?> args) async {
    final url = Uri.parse(args['url'] as String);
    final query = (args['query'] as Map?)?.map(
      (key, value) => MapEntry('$key', '$value'),
    );
    var uri = query == null || query.isEmpty
        ? url
        : url.replace(queryParameters: {...url.queryParameters, ...query});
    _checkRequestUri(uri);
    final form = args['form'] as Map?;
    final json = args['json'] as String?;
    final config = NetConfig.getInstance();
    final cache = switch (args['cache'] as String? ?? 'none') {
      'none' => config.buildCacheOptions(policy: CachePolicy.noCache),
      'liveSearch' => _forceCache(config.liveSearchCacheTtl),
      'catalogue' => _forceCache(config.catalogueCacheTtl),
      'reference' => _forceCache(config.referenceCacheTtl),
      final other => throw ExtensionHostException('Unknown cache "$other"'),
    };
    final allowErrorStatus = args['allowErrorStatus'] == true;
    var method = (args['method'] as String? ?? 'GET').toUpperCase();
    final mode = _browserMode(args, uri, method);
    final capture = args['captureNavigation'] as String?;
    if (mode == BrowserExecutionMode.submitForm) {
      _formBatches.putIfAbsent(
        uri.host,
        () => GlobalDio.browserTransport!.openFormSessionBatch(uri.host),
      );
    }
    Object? data = form ?? json ?? args['body'];
    for (var redirects = 0; ; redirects++) {
      // The WebView follows redirects itself and cannot expose them, so only
      // its final URL can be checked. Native requests check every hop, and a
      // hop can move to a browser host.
      final browser =
          GlobalDio.browserTransport != null &&
          GlobalDio.browserRoutingPolicy.browserOriginFor(uri.host) != null;
      final response = await _dio().requestUri<String>(
        uri,
        data: data,
        options: Options(
          method: method,
          headers: (args['headers'] as Map?)?.cast<String, Object?>(),
          contentType: data == null
              ? null
              : form != null
              ? Headers.formUrlEncodedContentType
              : json != null
              ? Headers.jsonContentType
              : null,
          responseType: ResponseType.plain,
          followRedirects: browser && mode == BrowserExecutionMode.fetch,
          // Failing statuses must still reach the interceptors' onError,
          // which retries rate limits. A captured navigation answers 302.
          validateStatus: (status) =>
              allowErrorStatus ||
              (status != null &&
                  status >= 200 &&
                  status <
                      (browser && mode == BrowserExecutionMode.fetch
                          ? 300
                          : 400)),
          extra: {
            ...cache.toExtra(),
            if (args['cookies'] == false) skipCookieManagerExtraKey: true,
            if (mode != BrowserExecutionMode.fetch)
              browserExecutionModeExtraKey: mode,
            if (capture != null)
              browserNavigationPolicyExtraKey: BrowserNavigationPolicy(
                accepts: _navigationCapture(capture),
              ),
          },
        ),
      );
      final status = response.statusCode ?? 0;
      final location = response.headers.value('location');
      if (!browser && status >= 300 && status < 400 && location != null) {
        if (redirects >= _maxRedirects) {
          throw ExtensionHostException('Too many redirects from $url');
        }
        uri = uri.resolve(location);
        _checkRedirect(uri);
        if (status == 303 ||
            ((status == 301 || status == 302) && method == 'POST')) {
          method = 'GET';
          data = null;
        }
        continue;
      }
      // A captured navigation leaves for a file host; the extension hands
      // that URL back as a download, which is checked as one.
      if (mode != BrowserExecutionMode.submitForm) {
        _checkRedirect(response.realUri);
      }
      return {
        'status': status,
        'ok': status >= 200 && status < 300,
        'url': response.realUri.toString(),
        'headers': {
          for (final MapEntry(:key, :value) in response.headers.map.entries)
            key: value.join(', '),
        },
        'body': response.data ?? '',
      };
    }
  }

  /// `browserMode` runs a browser-routed request as a page navigation or a
  /// form submission instead of a fetch.
  BrowserExecutionMode _browserMode(
    Map<String, Object?> args,
    Uri uri,
    String method,
  ) {
    final mode = switch (args['browserMode'] as String? ?? 'fetch') {
      'fetch' => BrowserExecutionMode.fetch,
      'navigate' => BrowserExecutionMode.navigate,
      'submitForm' => BrowserExecutionMode.submitForm,
      final other => throw ExtensionHostException(
        'Unknown browserMode "$other"',
      ),
    };
    if (mode == BrowserExecutionMode.fetch) {
      if (args['captureNavigation'] != null) {
        throw const ExtensionHostException(
          'captureNavigation needs browserMode "submitForm"',
        );
      }
      return mode;
    }
    if (GlobalDio.browserTransport == null ||
        GlobalDio.browserRoutingPolicy.browserOriginFor(uri.host) == null) {
      throw ExtensionHostException(
        'browserMode needs ${uri.host} to be one of the manifest\'s '
        'browserHosts',
      );
    }
    final (expected, requiresCapture) = switch (mode) {
      BrowserExecutionMode.submitForm => ('POST', true),
      _ => ('GET', false),
    };
    if (method != expected) {
      throw ExtensionHostException(
        'browserMode "${mode.name}" needs $expected',
      );
    }
    if (requiresCapture && args['captureNavigation'] is! String) {
      throw const ExtensionHostException(
        'browserMode "submitForm" needs captureNavigation',
      );
    }
    return mode;
  }

  /// Runs in the UI isolate, so it captures only the pattern string.
  static bool Function(Uri) _navigationCapture(String pattern) =>
      (uri) => RegExp(pattern).hasMatch(uri.toString());

  void _checkRequestUri(Uri uri) {
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      throw ExtensionHostException('Unsupported URL scheme in $uri');
    }
    if (!manifest.allowsHost(uri.host)) {
      throw ExtensionHostException(
        '${manifest.id} requested ${uri.host}, which its manifest does not '
        'declare',
      );
    }
  }

  /// A redirect to a host the manifest doesn't declare usually means the
  /// site moved.
  void _checkRedirect(Uri uri) {
    if (!manifest.allowsHost(uri.host)) _reportUnreachable();
    _checkRequestUri(uri);
  }

  CacheOptions _forceCache(Duration ttl) => NetConfig.getInstance()
      .buildCacheOptions(policy: CachePolicy.forceCache, maxStale: ttl);

  List<Map<String, Object?>> _select(
    HtmlHandles handles,
    Map<String, Object?> args,
  ) {
    final node = handles._get(args['node']);
    final selector = args['selector'] as String;
    final List<Element> elements = switch (node) {
      Document() when args['first'] == true => [?node.querySelector(selector)],
      Document() => node.querySelectorAll(selector),
      Element() when args['first'] == true => [?node.querySelector(selector)],
      Element() => node.querySelectorAll(selector),
      _ => throw ArgumentError('HTML node $node cannot be queried'),
    };
    final fields = (args['fields'] as Map? ?? const {}).cast<String, String>();
    final withHtml = args['html'] == true;
    return [
      for (final element in elements)
        {
          'node': handles._add(element),
          'text': element.text.trim(),
          'attrs': {
            for (final MapEntry(:key, :value) in element.attributes.entries)
              '$key': value,
          },
          if (withHtml) 'html': element.outerHtml,
          'fields': {
            for (final MapEntry(:key, :value) in fields.entries)
              key: _field(element, value),
          },
        },
    ];
  }

  /// `sel`, `@attr`, `sel@attr`; `@text` and `@html` read content.
  static String? _field(Element element, String spec) {
    final at = spec.lastIndexOf('@');
    final selector = (at < 0 ? spec : spec.substring(0, at)).trim();
    final attribute = at < 0 ? 'text' : spec.substring(at + 1).trim();
    final target = selector.isEmpty ? element : element.querySelector(selector);
    if (target == null) return null;
    return switch (attribute) {
      'text' => target.text.trim(),
      'html' => target.outerHtml,
      _ => target.attributes[attribute],
    };
  }

  /// What the app itself reads from release file names, so extensions and
  /// the planner agree on quality and audio.
  static List<Map<String, Object?>> _parseFileNames(Map<String, Object?> args) {
    final names = args['names'];
    if (names is! List || names.any((name) => name is! String)) {
      throw const ExtensionHostException('names must be a list of strings');
    }
    return [
      for (final name in names.cast<String>())
        if (anitomy.parseFilename(name) case final parsed)
          {
            'title': parsed.title,
            'season': parsed.season,
            'episode': parsed.episode,
            'resolution': (parsed.resolution ?? parseResolution(name))?.value,
            'audio': switch (parsed.language) {
              Language.japanese => 'ja',
              Language.english => 'en',
              null => null,
            },
          },
    ];
  }

  static String _digest(Map<String, Object?> args) {
    final hash = switch (args['algorithm']) {
      'md5' => crypto.md5,
      'sha1' => crypto.sha1,
      'sha256' => crypto.sha256,
      'sha512' => crypto.sha512,
      final other => throw ExtensionHostException('Unknown digest "$other"'),
    };
    return hash.convert(utf8.encode(args['text'] as String)).toString();
  }

  static Future<String> _aesDecrypt(Map<String, Object?> args) async {
    final key = base64.decode(args['key'] as String);
    final iv = base64.decode(args['iv'] as String);
    final data = base64.decode(args['data'] as String);
    final mode = args['mode'];
    final gcm = mode == 'gcm';
    if (gcm && data.length < 16) {
      throw const ExtensionHostException('AES-GCM data is missing its tag');
    }
    final box = gcm
        ? SecretBox(
            data.sublist(0, data.length - 16),
            nonce: iv,
            mac: Mac(data.sublist(data.length - 16)),
          )
        : SecretBox(data, nonce: iv, mac: Mac.empty);
    final clear = await _aes(
      mode,
      key.length * 8,
    ).decrypt(box, secretKey: SecretKey(key));
    return utf8.decode(clear, allowMalformed: true);
  }

  static Cipher _aes(Object? mode, int bits) {
    const none = MacAlgorithm.empty;
    return switch ((mode, bits)) {
      ('cbc', 128) => AesCbc.with128bits(macAlgorithm: none),
      ('cbc', 192) => AesCbc.with192bits(macAlgorithm: none),
      ('cbc', 256) => AesCbc.with256bits(macAlgorithm: none),
      ('ctr', 128) => AesCtr.with128bits(macAlgorithm: none),
      ('ctr', 192) => AesCtr.with192bits(macAlgorithm: none),
      ('ctr', 256) => AesCtr.with256bits(macAlgorithm: none),
      ('gcm', 128) => AesGcm.with128bits(),
      ('gcm', 192) => AesGcm.with192bits(),
      ('gcm', 256) => AesGcm.with256bits(),
      _ => throw ExtensionHostException('Unsupported AES $mode-$bits'),
    };
  }

  static Future<void> _sleep(int milliseconds) async {
    final token = currentRequestCancelToken();
    final elapsed = Completer<void>();
    final timer = Timer(Duration(milliseconds: milliseconds), elapsed.complete);
    if (token == null) return elapsed.future;
    await Future.any([elapsed.future, token.whenCancel]);
    // A cancelled sleep must not keep its timer until the deadline.
    timer.cancel();
    if (token.isCancelled) throw token.cancelError!;
  }
}
