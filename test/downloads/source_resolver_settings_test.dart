import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/settings/settings.dart';

const _episodes = SourceId('example/episodes');
const _other = SourceId('example/other');
const _torrents = SourceId('example/torrents');

void main() {
  const matches = ResolvedSourceMatches({
    _episodes: SourceMatchState.failed('No match', noMatch: true),
    _other: SourceMatchState.failed('Network unavailable'),
    _torrents: SourceMatchState.matched(true),
  });

  test('installed sources follow priority, then installation order', () {
    const preferences = SourcePreferences(priority: [_torrents, _other]);
    expect(preferences.ordered([_episodes, _other, _torrents]), [
      _torrents,
      _other,
      _episodes,
    ]);
    // Priority entries for sources that are not installed are ignored.
    expect(preferences.ordered([_episodes]), [_episodes]);
  });

  test('enabled but unavailable locked source never falls back', () {
    const selection = SourceSelection(SourcePreferences());
    expect(
      selection.selectPreferredSource(
        matches: matches,
        sourceSelectedByUser: true,
        selectedSource: _other,
        lockSelectedSource: true,
      ),
      isNull,
    );
    expect(
      selection.selectPreferredSource(
        matches: matches,
        sourceSelectedByUser: false,
        selectedSource: _other,
      ),
      _torrents,
    );
  });

  for (final locked in [false, true]) {
    test('unavailable selected source: locked=$locked', () {
      const selection = SourceSelection(SourcePreferences());
      expect(
        selection.selectPreferredSource(
          matches: matches,
          sourceSelectedByUser: true,
          selectedSource: _other,
          lockSelectedSource: locked,
        ),
        locked ? isNull : _torrents,
      );
      expect(
        selection.selectPreferredSource(
          matches: matches,
          sourceSelectedByUser: true,
          selectedSource: _torrents,
          lockSelectedSource: true,
        ),
        _torrents,
      );
    });
  }

  test('disabled sources are never selected', () {
    const selection = SourceSelection(
      SourcePreferences(disabledSources: {_torrents}),
    );
    expect(
      selection.selectPreferredSource(
        matches: matches,
        sourceSelectedByUser: false,
        selectedSource: null,
      ),
      isNull,
    );
    expect(
      selection.selectPreferredSource(
        matches: matches,
        sourceSelectedByUser: true,
        selectedSource: _torrents,
        lockSelectedSource: true,
      ),
      isNull,
    );
  });

  test('a source that is not installed reads as not installed', () {
    final state = matches[const SourceId('missing/source')];
    expect(state.isFailed, isTrue);
    expect(state.noMatch, isTrue);
  });

  test('preferences round-trip through JSON', () {
    const preferences = SourcePreferences(
      disabledSources: {_episodes},
      priority: [_torrents, _other],
      requestConcurrency: {_other: 3},
    );
    final restored = SourcePreferences.fromJson(preferences.toJson());
    expect(restored.disabledSources, {_episodes});
    expect(restored.priority, [_torrents, _other]);
    expect(restored.requestConcurrency, {_other: 3});
  });
}
