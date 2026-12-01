import 'package:senpwai/downloads/torrent_search.dart';
import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/extensions/js/js_extension.dart';
import 'package:senpwai/sources/shared/shared.dart';

/// An anime as an extension source lists it. [id] must stay stable across
/// sessions; it is saved to refresh expired links later.
class ExtensionAnime {
  final String id;
  final String title;
  final List<String> altTitles;

  /// Release year and season (`winter`, `spring`, `summer`, `fall`). They
  /// rank matches whose titles score alike, e.g. a remake and its original.
  final int? year;
  final String? season;

  /// Opaque JSON the extension gets back unchanged.
  final Object? data;

  const ExtensionAnime({
    required this.id,
    required this.title,
    this.altTitles = const [],
    this.year,
    this.season,
    this.data,
  });

  List<String> get titles => [title, ...altTitles];

  ExtensionAnime withAltTitles(List<String> altTitles) => ExtensionAnime(
    id: id,
    title: title,
    altTitles: altTitles,
    year: year,
    season: season,
    data: data,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'altTitles': altTitles,
    'year': year,
    'season': season,
    'data': data,
  };

  factory ExtensionAnime._fromJson(Object? value) {
    final json = _object(value, 'anime');
    final season = _optional<String>(json, 'season');
    if (season != null && !_seasons.contains(season)) {
      throw _invalid('anime', 'season must be one of $_seasons');
    }
    return ExtensionAnime(
      id: _id(json),
      title: _required<String>(json, 'title'),
      altTitles: _list<String>(json, 'altTitles'),
      year: _optional<int>(json, 'year'),
      season: season,
      data: json['data'],
    );
  }

  @override
  String toString() => 'ExtensionAnime(id: $id, title: $title)';
}

class ExtensionEpisode {
  /// Fractional numbers are recaps or specials.
  final num number;
  final String id;
  final Object? data;

  const ExtensionEpisode({required this.number, required this.id, this.data});

  Map<String, Object?> toJson() => {'number': number, 'id': id, 'data': data};

  factory ExtensionEpisode._fromJson(Object? value) {
    final json = _object(value, 'episode');
    return ExtensionEpisode(
      number: _required<num>(json, 'number'),
      id: _id(json),
      data: json['data'],
    );
  }
}

/// One downloadable variant of an episode. Without a [url] it must go
/// through the source's `resolveLink`.
class ExtensionLink {
  final String id;
  final String? url;
  final String? fileName;
  final Resolution? resolution;
  final Language? audio;
  final int? sizeBytes;
  final Map<String, String> headers;
  final Object? data;

  const ExtensionLink({
    required this.id,
    this.url,
    this.fileName,
    this.resolution,
    this.audio,
    this.sizeBytes,
    this.headers = const {},
    this.data,
  });

  Map<String, Object?> toJson() => {
    'id': id,
    'url': url,
    'fileName': fileName,
    'resolution': resolution?.value,
    'audio': audio == null ? null : _audioCodes[audio],
    'sizeBytes': sizeBytes,
    'headers': headers,
    'data': data,
  };

  factory ExtensionLink._fromJson(Object? value) {
    final json = _object(value, 'link');
    final height = json['resolution'];
    final resolution = height == null
        ? null
        : Resolution.fromInt(_required<int>(json, 'resolution'));
    if (height != null && resolution == null) {
      throw _invalid('link', 'resolution $height is not a known height');
    }
    final code = json['audio'];
    final audio = _audioCodes.entries
        .where((entry) => entry.value == code)
        .firstOrNull
        ?.key;
    if (code != null && audio == null) {
      throw _invalid('link', 'audio must be one of ${_audioCodes.values}');
    }
    return ExtensionLink(
      id: _id(json),
      url: _optional<String>(json, 'url'),
      fileName: _optional<String>(json, 'fileName'),
      resolution: resolution,
      audio: audio,
      sizeBytes: _optional<int>(json, 'sizeBytes'),
      headers: _headers(json),
      data: json['data'],
    );
  }
}

class DirectLink {
  final String url;
  final Map<String, String> headers;

  const DirectLink({required this.url, this.headers = const {}});
}

const _audioCodes = {Language.japanese: 'ja', Language.english: 'en'};

const _seasons = {'winter', 'spring', 'summer', 'fall'};

/// Typed access to one source of a [JsExtension], validating everything the
/// extension returns.
class ExtensionSourceClient {
  final JsExtension extension;
  final ExtensionSourceManifest source;

  const ExtensionSourceClient(this.extension, this.source);

  String get name => source.name;

  /// `<extension>/<source>`, saved with jobs so the same source refreshes
  /// them.
  String get key => '${extension.manifest.id}/${source.id}';

  /// Default source order: manifest priority, highest first, then key.
  static int compare(ExtensionSourceClient a, ExtensionSourceClient b) =>
      compareSourceDefaults(a.source.priority, a.key, b.source.priority, b.key);

  bool get hasDetails => extension.operations(source.id).contains('details');

  Future<List<ExtensionAnime>> search(String query) async =>
      _rows(await _invoke('search', [query]), ExtensionAnime._fromJson);

  /// [anime] with the alternative titles from its detail page.
  Future<ExtensionAnime> details(ExtensionAnime anime) async {
    final json = _object(await _invoke('details', [anime.toJson()]), 'details');
    return anime.withAltTitles(_list<String>(json, 'altTitles'));
  }

  /// The source may return more episodes than [from]–[to].
  Future<List<ExtensionEpisode>> episodes(
    ExtensionAnime anime, {
    required int from,
    required int to,
  }) async => _rows(
    await _invoke('episodes', [
      anime.toJson(),
      {'from': from, 'to': to},
    ]),
    ExtensionEpisode._fromJson,
  );

  Future<List<ExtensionLink>> links(
    ExtensionAnime anime,
    ExtensionEpisode episode,
  ) async => _rows(
    await _invoke('links', [anime.toJson(), episode.toJson()]),
    ExtensionLink._fromJson,
  );

  Future<DirectLink> resolve(ExtensionLink link) async {
    final DirectLink direct;
    if (link.url case final url?) {
      direct = DirectLink(url: url, headers: link.headers);
    } else {
      final json = _object(
        await _invoke('resolveLink', [link.toJson()]),
        'resolved link',
      );
      direct = DirectLink(
        url: _required<String>(json, 'url'),
        headers: {...link.headers, ..._headers(json)},
      );
    }
    final uri = Uri.tryParse(direct.url);
    if (uri == null || !extension.manifest.allowsDownloadUri(uri)) {
      throw _invalid('link', '${direct.url} is not a downloadable URL');
    }
    return direct;
  }

  /// The first page of torrents matching [query]. Torrent URLs must be
  /// downloadable, like any download URL.
  Future<List<TorrentResult>> searchTorrents(String query) async =>
      _rows(await _invoke('searchTorrents', [query]), _torrent);

  TorrentResult _torrent(Object? value) {
    final json = _object(value, 'torrent');
    final url = _required<String>(json, 'torrentUrl');
    final uri = Uri.tryParse(url);
    if (uri == null || !extension.manifest.allowsDownloadUri(uri)) {
      throw _invalid('torrent', '$url is not a downloadable URL');
    }
    final published = _required<num>(json, 'publishedAt');
    return TorrentResult(
      title: _required<String>(json, 'title'),
      torrentUrl: url,
      magnetUrl: _optional<String>(json, 'magnet'),
      sizeBytes: _required<int>(json, 'sizeBytes'),
      publishedAt: DateTime.fromMillisecondsSinceEpoch(published.toInt()),
      seeders: _required<int>(json, 'seeders'),
      leechers: _required<int>(json, 'leechers'),
      downloads: _optional<int>(json, 'downloads'),
    );
  }

  Future<Object?> _invoke(String op, List<Object?> args) =>
      extension.invoke(source.id, op, args);

  List<T> _rows<T>(Object? value, T Function(Object? row) parse) {
    if (value is! List) throw _invalid(source.id, 'expected a list');
    return value.map(parse).toList();
  }
}

/// A torrent index provided by an extension source with the
/// `torrentSearch` capability.
class ExtensionTorrentSearch implements TorrentSearch {
  final ExtensionSourceClient source;

  const ExtensionTorrentSearch(this.source);

  @override
  Future<List<TorrentResult>> search(String query) =>
      source.searchTorrents(query);
}

SourceException _invalid(String what, String problem) => SourceException(
  message: 'Extension returned an invalid $what: $problem',
  metadata: const {},
);

Map<String, Object?> _object(Object? value, String what) => value is Map
    ? value.cast<String, Object?>()
    : throw _invalid(what, 'expected an object');

T _required<T>(Map<String, Object?> json, String key) {
  final value = json[key];
  return value is T ? value : throw _invalid(key, 'expected a $T');
}

T? _optional<T>(Map<String, Object?> json, String key) =>
    json[key] == null ? null : _required<T>(json, key);

String _id(Map<String, Object?> json) {
  final id = json['id'];
  if (id is String && id.isNotEmpty) return id;
  if (id is num) return '$id';
  throw _invalid('id', 'expected a non-empty string');
}

List<T> _list<T>(Map<String, Object?> json, String key) => [
  for (final value in _optional<List<Object?>>(json, key) ?? const [])
    value is T ? value : throw _invalid(key, 'expected a list of $T'),
];

Map<String, String> _headers(Map<String, Object?> json) => {
  for (final MapEntry(:key, :value)
      in (_optional<Map<String, Object?>>(json, 'headers') ?? const {}).entries)
    key: value is String ? value : throw _invalid('headers', 'non-string'),
};
