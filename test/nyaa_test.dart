@Tags(['network'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/sources/nyaa.dart' as nyaa;

import 'support/support.dart';

void testParseSearchIncludesTrustedAndRemakeRows() {
  const html = '''
<html>
  <body>
    <table>
      <tbody>
        <tr class="success">
          <td><a title="Anime - English-translated">Anime - English-translated</a></td>
          <td><a href="/view/1">ignored</a><a href="/view/1">[SubsPlease] Tongari Boushi no Atelier - 01 (1080p) [0D8AE311].mkv</a></td>
          <td><a href="/download/1.torrent">torrent</a><a href="magnet:?xt=urn:btih:1">magnet</a></td>
          <td>1.3 GiB</td>
          <td data-timestamp="1712412136">date</td>
          <td>1013</td>
          <td>4</td>
          <td>31248</td>
        </tr>
        <tr class="danger">
          <td><a title="Anime - English-translated">Anime - English-translated</a></td>
          <td><a href="/view/2">ignored</a><a href="/view/2">[ASW] Tongari Boushi no Atelier - 01 [1080p HEVC x265 10Bit][AAC]</a></td>
          <td><a href="/download/2.torrent">torrent</a><a href="magnet:?xt=urn:btih:2">magnet</a></td>
          <td>363.1 MiB</td>
          <td data-timestamp="1712412030">date</td>
          <td>213</td>
          <td>0</td>
          <td>7426</td>
        </tr>
      </tbody>
    </table>
  </body>
</html>
''';

  final results = nyaa.parseSearchResultsHtml(html);

  expect(results, hasLength(2));
  expect(results.first.title, contains('Tongari Boushi no Atelier - 01'));
  expect(results.first.seeders, 1013);
  expect(results.last.title, contains('[ASW]'));
  expect(results.last.torrentUrl, 'https://nyaa.si/download/2.torrent');
}

Future<void> testSearch() async {
  final results = await nyaa.Source.getInstance().search("My Hero Academia");

  expect(results.length, greaterThan(0));
  final firstResult = results.first;
  expect(firstResult.title, isNotEmpty);
  expect(firstResult.torrentUrl, isNotEmpty);
  expect(firstResult.magnetUrl, isNotEmpty);
  expect(firstResult.sizeBytes, greaterThan(0));
  expect(firstResult.seeders, greaterThanOrEqualTo(0));
  expect(firstResult.leechers, greaterThanOrEqualTo(0));
  expect(firstResult.downloads, greaterThanOrEqualTo(0));
}

Future<void> testSearchNoResults() async {
  final results = await nyaa.Source.getInstance().search(
    "xyznonexistentanimexyz12345",
  );

  // Should return empty list, not throw
  expect(results, isEmpty);
}

void main() {
  setUpAll(() async {
    await setupTestApp();
  });

  test(
    "nyaa.parseSearchIncludesTrustedAndRemakeRows",
    testParseSearchIncludesTrustedAndRemakeRows,
  );
  test("nyaa.search", testSearch);
  test("nyaa.searchNoResults", testSearchNoResults);
}
