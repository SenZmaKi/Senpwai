import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/source_resolver/shared.dart';
import 'package:senpwai/sources/shared/matcher/animepahe.dart';
import 'package:senpwai/sources/shared/matcher/shared.dart';

final _log = Logger('senpwai.downloads.source_resolver.animepahe');

/// An `ExtensionAnime` when an extension replaces the built-in source,
/// otherwise its `AnimeResult`. Planning dispatches on the type.
typedef AnimepaheSourceMatch = SourceMatch<Object>;

class AnimepaheDownloadSourceResolver {
  final AnimepaheMatcher _matcher;

  AnimepaheDownloadSourceResolver({AnimepaheMatcher? matcher})
    : _matcher = matcher ?? AnimepaheMatcher();

  Future<SourceMatchState<AnimepaheSourceMatch>> resolve(
    AnilistAnimeBase anime,
  ) {
    return resolveScoredSourceMatch(
      sourceName: 'AnimePahe',
      logger: _log,
      loadMatches: () => _matcher.match(anime),
    );
  }
}
