import 'package:logging/logging.dart';
import 'package:senpwai/anilist/enums.dart';
import 'package:senpwai/anitomy/anitomy.dart' as anitomy_parser;
import 'package:senpwai/sources/shared/fuzzy.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/source_resolver/shared.dart';
import 'package:senpwai/downloads/torrent_search.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/sources/shared/matcher/torrent.dart';
import 'package:senpwai/sources/shared/shared.dart';

final _log = Logger('senpwai.downloads.source_resolver.torrent');

class TorrentDownloadSourceResolver {
  final TorrentMatcher _matcher;
  final TorrentSearch _source;

  TorrentDownloadSourceResolver({
    required TorrentSearch source,
    TorrentMatcher? matcher,
  }) : _source = source,
       _matcher =
           matcher ?? TorrentMatcher(source: source, strictSearchErrors: true);

  Future<SourceMatchState<bool>> resolve(AnilistAnimeBase anime) async {
    try {
      if (anime.format == AnilistFormat.movie) {
        final matches = await _matcher.matchMovie(
          anime,
          const TorrentMatchParams(
            preferredResolution: Resolution.res1080p,
            preferredLanguage: Language.japanese,
          ),
        );
        if (matches.isEmpty) {
          return const SourceMatchState.failed(
            'No movie match found',
            noMatch: true,
          );
        }
        return const SourceMatchState.matched(true);
      }

      final expandedCandidates = expandTorrentTitleCandidates(
        anime.title.toTitleCandidates(),
      );
      if (expandedCandidates.isEmpty) {
        return const SourceMatchState.failed(
          'No title candidates',
          noMatch: true,
        );
      }
      final resultPages = await Future.wait(
        expandedCandidates.take(4).map((term) => _source.search(term)),
      );
      final titleCandidates = anime.title.toTitleCandidates();
      final hasMatch = resultPages.any(
        (results) => results.any((result) {
          final title = anitomy_parser.parseFilename(result.title).title;
          return title != null &&
              titleCandidates.any(
                (candidate) =>
                    titleSimilarity(candidate, title) >=
                    Constants.minMatchScore,
              );
        }),
      );
      if (!hasMatch) {
        return const SourceMatchState.failed('No results found', noMatch: true);
      }
      return const SourceMatchState.matched(true);
    } catch (error, stackTrace) {
      _log.warningWithMetadata(
        'Torrent matching failed',
        metadata: {'error': error.toString(), 'stack': stackTrace.toString()},
      );
      return SourceMatchState.failed(error.toString());
    }
  }
}
