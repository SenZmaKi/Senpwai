import 'dart:isolate';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/tracking/coordinator.dart';

void main() {
  tearDown(() {
    IsolateNameServer.removePortNameMapping(TrackingCoordinator.uiPortName);
    IsolateNameServer.removePortNameMapping(
      TrackingCoordinator.headlessPortName,
    );
  });

  test('hands the check to a live UI', () async {
    var runs = 0;
    final port = TrackingCoordinator.serveUi(
      run: () async => runs++,
      changed: () async {},
    );
    addTearDown(
      () => TrackingCoordinator.close(TrackingCoordinator.uiPortName, port),
    );

    final handled = await TrackingCoordinator.runInUi(
      timeout: const Duration(seconds: 5),
    );

    expect(handled, isTrue);
    expect(runs, 1);
  });

  test('drops a UI name whose engine is gone', () async {
    // A port nobody listens to stands in for a dead engine's mapping.
    final dead = RawReceivePort();
    addTearDown(dead.close);
    IsolateNameServer.registerPortWithName(
      dead.sendPort,
      TrackingCoordinator.uiPortName,
    );

    final handled = await TrackingCoordinator.runInUi(
      timeout: const Duration(seconds: 5),
    );

    expect(handled, isFalse);
    expect(
      IsolateNameServer.lookupPortByName(TrackingCoordinator.uiPortName),
      isNull,
    );
  });

  test('only one background run holds the claim', () async {
    final claim = await TrackingCoordinator.claimHeadless();
    expect(claim, isNotNull);
    expect(await TrackingCoordinator.claimHeadless(), isNull);
    claim!.release();
    final next = await TrackingCoordinator.claimHeadless();
    expect(next, isNotNull);
    next!.release();
  });

  test('the UI waits for a background run to finish', () async {
    final claim = (await TrackingCoordinator.claimHeadless())!;
    var finished = false;
    final waiting =
        TrackingCoordinator.awaitHeadless(
          timeout: const Duration(seconds: 5),
        ).then((waited) {
          finished = true;
          return waited;
        });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(finished, isFalse);

    claim.release();

    expect(await waiting, isTrue);
    expect(
      await TrackingCoordinator.awaitHeadless(
        timeout: const Duration(seconds: 5),
      ),
      isFalse,
    );
  });
}
