import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/source_catalog.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/ui/pages/settings_page/tracked_source_control.dart';

const _episodes = SourceInfo(
  id: SourceId('example/episodes'),
  name: 'Episodes',
  kind: SourceKind.episodes,
  extensionName: 'Example',
  extensionVersion: '1.0.0',
);
const _torrents = SourceInfo(
  id: SourceId('example/torrents'),
  name: 'Torrents',
  kind: SourceKind.torrents,
  extensionName: 'Example',
  extensionVersion: '1.0.0',
);

void main() {
  testWidgets(
    'failed checks keep selection and retry; stale results are ignored',
    (tester) async {
      final requests = <Completer<SourceMatchState<Object>>>[];
      final saved = <SourceId?>[];
      final now = DateTime.utc(2026);
      final tracked = TrackedAnime(
        anilistId: 1,
        animeSnapshot: const AnilistAnime(
          id: 1,
          title: AnilistTitle(romaji: 'Example'),
          genres: [],
        ),
        downloadFolder: '/anime',
        resolution: Resolution.res1080p,
        language: Language.japanese,
        createdAt: now,
        updatedAt: now,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TrackedSourceControl(
              tracked: tracked,
              sources: const [_episodes, _torrents],
              checkSource: (_) {
                final request = Completer<SourceMatchState<Object>>();
                requests.add(request);
                return request.future;
              },
              onChanged: (source) async => saved.add(source),
            ),
          ),
        ),
      );
      Future<void> choose(String label) async {
        await tester.tap(find.byType(DropdownButton<String>));
        // A pending check deliberately keeps its progress animation running.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.widgetWithText(DropdownMenuItem<String>, label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      await choose(_torrents.name);
      expect(find.text('Checking Torrents…'), findsOneWidget);
      expect(saved, isEmpty);
      requests.last.complete(
        const SourceMatchState.failed('No match found', noMatch: true),
      );
      await tester.pumpAndSettle();
      expect(find.text('Not found on Torrents'), findsOneWidget);
      expect(saved, isEmpty);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      requests.last.complete(const SourceMatchState.failed('Network failure'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t check Torrents'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      final stale = requests.last;
      await choose(_episodes.name);
      stale.complete(const SourceMatchState.matched(true));
      await tester.pump();
      expect(saved, isEmpty);
      requests.last.complete(const SourceMatchState.matched(true));
      await tester.pumpAndSettle();
      expect(saved, [_episodes.id]);
      expect(find.text('Found · locked to Episodes'), findsOneWidget);
      await choose(_torrents.name);
      final cancelled = requests.last;
      await choose('Auto');
      cancelled.complete(const SourceMatchState.matched(true));
      await tester.pumpAndSettle();
      expect(saved, [_episodes.id, null]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('source menu locks a source and returns to automatic', (
    tester,
  ) async {
    SourceId? selected;
    var calls = 0;
    final now = DateTime.utc(2026);
    final tracked = TrackedAnime(
      anilistId: 1,
      animeSnapshot: const AnilistAnime(
        id: 1,
        title: AnilistTitle(romaji: 'Example'),
        genres: [],
      ),
      downloadFolder: '/anime',
      resolution: Resolution.res1080p,
      language: Language.japanese,
      createdAt: now,
      updatedAt: now,
    );
    Future<void> show(TrackedAnime item) => tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: TrackedSourceControl(
            tracked: item,
            sources: const [_episodes, _torrents],
            disabledSources: {_episodes.id},
            checkSource: (_) async => const SourceMatchState.matched(true),
            onChanged: (source) async {
              selected = source;
              calls++;
            },
          ),
        ),
      ),
    );
    await show(tracked);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester
          .widget<DropdownMenuItem<String>>(
            find.widgetWithText(DropdownMenuItem<String>, _episodes.name),
          )
          .enabled,
      isFalse,
    );
    await tester.tap(
      find.widgetWithText(DropdownMenuItem<String>, _torrents.name),
    );
    await tester.pumpAndSettle();
    expect(selected, const SourceId('example/torrents'));
    await show(
      tracked.copyWith(
        preferredSource: const SourceId('example/torrents'),
        sourceSelectedByUser: true,
      ),
    );
    expect(find.text(_torrents.name), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.widgetWithText(DropdownMenuItem<String>, 'Auto'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(calls, 2);
  });
}
