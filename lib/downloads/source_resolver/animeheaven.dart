import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/source_resolver/shared.dart';
import 'package:senpwai/sources/shared/matcher/animeheaven.dart';
import 'package:senpwai/sources/shared/matcher/shared.dart';

final _log = Logger('senpwai.downloads.source_resolver.animeheaven');

/// An `ExtensionAnime` when an extension replaces the built-in source,
/// otherwise its `AnimeResult`. Planning dispatches on the type.
typedef AnimeheavenSourceMatch = SourceMatch<Object>;

class AnimeheavenDownloadSourceResolver {
  final AnimeheavenMatcher _matcher;

  AnimeheavenDownloadSourceResolver({AnimeheavenMatcher? matcher})
    : _matcher = matcher ?? AnimeheavenMatcher();

  Future<SourceMatchState<AnimeheavenSourceMatch>> resolve(
    AnilistAnimeBase anime,
  ) {
    return resolveScoredSourceMatch(
      sourceName: 'AnimeHeaven',
      logger: _log,
      loadMatches: () => _matcher.match(anime),
    );
  }
}
