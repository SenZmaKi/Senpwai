import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/source_resolver/extension.dart';
import 'package:senpwai/downloads/source_resolver/shared.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/sources/shared/matcher/animeheaven.dart';
import 'package:senpwai/sources/shared/matcher/shared.dart';

final _log = Logger('senpwai.downloads.source_resolver.animeheaven');

/// An [ExtensionAnime] when the AnimeHeaven extension is installed, otherwise
/// the built-in source's `AnimeResult`. Planning dispatches on the type.
typedef AnimeheavenSourceMatch = SourceMatch<Object>;

class AnimeheavenDownloadSourceResolver {
  final AnimeheavenMatcher _matcher;

  /// Replaces the built-in source when installed.
  final ExtensionSourceClient? extension;

  AnimeheavenDownloadSourceResolver({
    AnimeheavenMatcher? matcher,
    this.extension,
  }) : _matcher = matcher ?? AnimeheavenMatcher();

  Future<SourceMatchState<AnimeheavenSourceMatch>> resolve(
    AnilistAnimeBase anime,
  ) {
    if (extension case final client?) {
      return ExtensionSourceResolver(client).resolve(anime);
    }
    return resolveScoredSourceMatch(
      sourceName: 'AnimeHeaven',
      logger: _log,
      loadMatches: () => _matcher.match(anime),
    );
  }
}
