import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' show parse;
import 'package:logging/logging.dart';
import 'package:senpwai/downloads/torrent_search.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/net/net_config.dart';
import 'package:senpwai/shared/source_directory/source_directory.dart';
import 'package:senpwai/shared/shared.dart' as shared;
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/performance_trace.dart';
import 'package:senpwai/sources/shared/shared.dart';

final log = Logger('senpwai.anime.sources.nyaa');

class Constants {
  static String get baseUrl => SourceDirectory.instance.nyaa.baseUrl;
}

class Source implements TorrentSearch {
  final Dio _dio;
  static final Source _instance = Source._internal();

  Source._internal() : _dio = GlobalDio.getInstance();

  static Source getInstance() => _instance;

  /// The first page, most seeded first.
  @override
  Future<List<TorrentResult>> search(String term) async {
    await SourceDirectory.waitForRefresh();
    final response = await _dio.get(
      Constants.baseUrl,
      queryParameters: {"q": term, "s": "seeders", "o": "desc", "p": 1},
      options: Options(
        extra: NetConfig.getInstance()
            .buildCacheOptions(
              policy: CachePolicy.forceCache,
              maxStale: NetConfig.getInstance().liveSearchCacheTtl,
            )
            .toExtra(),
      ),
    );
    final htmlPage = traceSync(
      'nyaa.parse_html',
      () => parseHtml(response.data),
      arguments: {'term': term},
    );
    return traceSync(
      'nyaa.parse_results',
      () => _parseSearchResults(htmlPage),
      arguments: {'term': term},
    );
  }

  static List<TorrentResult> _parseSearchResults(Document htmlPage) {
    final malformedReasons = <String, int>{};

    void recordMalformed(String reason) {
      malformedReasons.update(reason, (count) => count + 1, ifAbsent: () => 1);
    }

    final results = _animeEnglishTranslatedRows(htmlPage)
        .where(
          (el) =>
              el.querySelector("td > a")?.attributes["title"] ==
              "Anime - English-translated",
        )
        .map<TorrentResult?>((el) {
          final tds = el.querySelectorAll("td");
          if (tds.length < 8) {
            recordMalformed('missing columns');
            return null;
          }
          // Column 2 (index 1) - Title
          final aTags = tds[1].querySelectorAll("a");
          if (aTags.isEmpty) {
            recordMalformed('missing title links');
            return null;
          }
          final filename = aTags.last.text;
          // Column 3 (index 2) - Download links
          final downloadLinks = tds[2].querySelectorAll("a");
          if (downloadLinks.length < 2) {
            recordMalformed('missing download links');
            return null;
          }
          final torrentFileResource = downloadLinks[0].attributes["href"];
          final magnetUrl = downloadLinks[1].attributes["href"];
          final dateEpoch = tds[4].attributes["data-timestamp"];
          if (torrentFileResource == null ||
              magnetUrl == null ||
              dateEpoch == null) {
            recordMalformed('missing required attributes');
            return null;
          }
          final torrentFileUrl = '${Constants.baseUrl}$torrentFileResource';
          // Column 4 (index 3) - Size
          final sizeBytesStr = tds[3].text;
          final sizeBytes = _parseSizeBytes(sizeBytesStr);

          // Column 5 (index 4) - Date
          final dateAdded = DateTime.fromMillisecondsSinceEpoch(
            int.parse(dateEpoch) * 1000,
          );

          // Column 6 (index 5) - Seeders
          final seedersStr = tds[5].text;
          final seeders = int.parse(seedersStr);

          // Column 7 (index 6) - Leechers
          final leechersStr = tds[6].text;
          final leechers = int.parse(leechersStr);

          // Column 8 (index 7) - Downloads
          final torrentFileDownloadCountStr = tds[7].text;
          final torrentFileDownloadCount = int.parse(
            torrentFileDownloadCountStr,
          );

          return TorrentResult(
            title: filename,
            torrentUrl: torrentFileUrl,
            magnetUrl: magnetUrl,
            sizeBytes: sizeBytes,
            publishedAt: dateAdded,
            seeders: seeders,
            leechers: leechers,
            downloads: torrentFileDownloadCount,
          );
        })
        .nonNulls
        .toList();
    if (malformedReasons.isNotEmpty) {
      log.warningWithMetadata(
        'Skipped malformed Nyaa rows',
        metadata: {'reasons': malformedReasons},
      );
    }
    return results;
  }

  static int _parseSizeBytes(String sizeStr) {
    final parts = sizeStr.split(" ");
    final unitName = parts[1];
    final unitToBytes = switch (unitName) {
      "TiB" => shared.Constants.teraByte,
      "GiB" => shared.Constants.gigaByte,
      "MiB" => shared.Constants.megaByte,
      "KiB" => shared.Constants.kiloByte,
      "iB" => 1,
      _ => throw SourceException(
        message: "Unsupported bytes format",
        metadata: {"sizeStr": sizeStr},
      ),
    };
    final unitQuantity = double.parse(parts[0]);
    final sizeBytes = (unitQuantity * unitToBytes).round();
    return sizeBytes;
  }
}

Iterable<Element> _animeEnglishTranslatedRows(Document htmlPage) =>
    htmlPage.querySelectorAll("table tbody tr");

List<TorrentResult> parseSearchResultsHtml(String html) =>
    Source._parseSearchResults(parse(html));
