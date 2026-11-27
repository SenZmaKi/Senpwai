import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/source_resolver/shared.dart';
import 'package:senpwai/sources/shared/matcher/shared.dart';
import 'package:senpwai/sources/shared/matcher/tokyoinsider.dart';

final _log = Logger('senpwai.downloads.source_resolver.tokyoinsider');

/// An `ExtensionAnime` when an extension replaces the built-in source,
/// otherwise its `AnimeResult`. Planning dispatches on the type.
typedef TokyoinsiderSourceMatch = SourceMatch<Object>;

class TokyoinsiderDownloadSourceResolver {
  final TokyoinsiderMatcher _matcher;

  TokyoinsiderDownloadSourceResolver({TokyoinsiderMatcher? matcher})
    : _matcher = matcher ?? TokyoinsiderMatcher();

  Future<SourceMatchState<TokyoinsiderSourceMatch>> resolve(
    AnilistAnimeBase anime,
  ) {
    return resolveScoredSourceMatch(
      sourceName: 'TokyoInsider',
      logger: _log,
      loadMatches: () => _matcher.match(anime),
    );
  }
}
