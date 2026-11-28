export 'source_resolver/shared.dart';

import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver/extension.dart';
import 'package:senpwai/downloads/source_resolver/shared.dart';
import 'package:senpwai/downloads/source_resolver/torrent.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/performance_trace.dart';

/// How each installed source matched an anime. A matched episode source
/// carries its `ExtensionAnime`; a matched torrent index carries `true`.
class ResolvedSourceMatches {
  final Map<SourceId, SourceMatchState<Object>> bySource;

  const ResolvedSourceMatches(this.bySource);

  static const empty = ResolvedSourceMatches({});

  SourceMatchState<Object> operator [](SourceId source) =>
      bySource[source] ??
      const SourceMatchState.failed('Source not installed', noMatch: true);

  Iterable<SourceId> get sources => bySource.keys;
}

/// Matches anime against the installed sources. Runs in the extension worker.
class DownloadSourceResolver {
  final SourcePreferences settings;
  final List<ExtensionSourceClient> sources;

  const DownloadSourceResolver({
    this.settings = const SourcePreferences(),
    this.sources = const [],
  });

  Future<SourceMatchState<Object>> resolveSource(
    AnilistAnimeBase anime,
    SourceId source,
  ) async {
    if (!settings.isEnabled(source)) {
      return const SourceMatchState.failed('Source disabled');
    }
    final client = sources
        .where((client) => SourceId(client.key) == source)
        .firstOrNull;
    if (client == null) {
      return const SourceMatchState.failed(
        'Source not installed',
        noMatch: true,
      );
    }
    return client.source.searchesTorrents
        ? TorrentDownloadSourceResolver(
            source: ExtensionTorrentSearch(client),
          ).resolve(anime)
        : ExtensionSourceResolver(client).resolve(anime);
  }

  /// Every installed source, disabled ones included as failed.
  Future<ResolvedSourceMatches> resolveAll(AnilistAnimeBase anime) async {
    final ids = [for (final client in sources) SourceId(client.key)];
    final states = await Future.wait([
      for (final id in ids)
        traceAsync(
          'anime_sources.resolve',
          () => resolveSource(anime, id),
          arguments: {'anilistId': anime.id, 'source': id.value},
        ),
    ]);
    return ResolvedSourceMatches({
      for (var index = 0; index < ids.length; index++)
        ids[index]: states[index],
    });
  }
}

/// Picks a source from resolved matches. Pure, so the UI isolate can apply it
/// to matches resolved by the extension runtime.
class SourceSelection {
  final SourcePreferences settings;

  const SourceSelection(this.settings);

  SourceId? selectPreferredSource({
    required ResolvedSourceMatches matches,
    required bool sourceSelectedByUser,
    required SourceId? selectedSource,
    bool lockSelectedSource = false,
  }) {
    if (lockSelectedSource) {
      return selectedSource != null &&
              settings.isEnabled(selectedSource) &&
              isSourceAvailable(matches, selectedSource)
          ? selectedSource
          : null;
    }
    if (sourceSelectedByUser &&
        selectedSource != null &&
        isSourceAvailable(matches, selectedSource)) {
      return selectedSource;
    }
    for (final source in settings.ordered(matches.sources)) {
      if (settings.isEnabled(source) && isSourceAvailable(matches, source)) {
        return source;
      }
    }
    return null;
  }

  bool isSourceAvailable(ResolvedSourceMatches matches, SourceId source) =>
      matches[source].isMatched;
}
