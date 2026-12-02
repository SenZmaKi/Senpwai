import 'package:quickjs/quickjs.dart';
import 'package:test/test.dart';

void main() {
  late QuickJsEngine engine;

  setUp(() => engine = QuickJsEngine());
  tearDown(() => engine.dispose());

  test('posts messages in order and empties the outbox', () {
    engine.eval('__post(JSON.stringify({n: 1})); __post("[2]");');
    expect(engine.takeOutbox(), [
      {'n': 1},
      [2],
    ]);
    expect(engine.takeOutbox(), isEmpty);
  });

  test('runs promise jobs before returning', () {
    engine.eval('''
      globalThis.echo = (text) =>
        Promise.resolve(text).then((value) => __post(JSON.stringify(value)));
    ''');
    engine.call('echo', 'héllo ✓');
    expect(engine.takeOutbox(), ['héllo ✓']);
  });

  test('reports thrown errors with their name and message', () {
    expect(
      () => engine.eval('throw new TypeError("bad input")'),
      throwsA(
        isA<JsError>()
            .having((e) => e.name, 'name', 'TypeError')
            .having((e) => e.message, 'message', 'bad input')
            .having((e) => e.interrupted, 'interrupted', isFalse),
      ),
    );
  });

  test('calling a missing function fails without killing the engine', () {
    expect(() => engine.call('missing', ''), throwsA(isA<JsError>()));
    engine.eval('__post("1")');
    expect(engine.takeOutbox(), [1]);
  });

  test('interrupts a script that exceeds its slice and stays usable', () {
    final limited = QuickJsEngine(sliceLimit: const Duration(milliseconds: 50));
    addTearDown(limited.dispose);
    expect(
      () => limited.eval('for (;;) {}'),
      throwsA(isA<JsError>().having((e) => e.interrupted, 'interrupted', true)),
    );
    limited.eval('__post("2")');
    expect(limited.takeOutbox(), [2]);
  });

  test('enforces the memory limit', () {
    final limited = QuickJsEngine(memoryLimitBytes: 4 << 20);
    addTearDown(limited.dispose);
    expect(
      () => limited.eval('const a = []; for (;;) a.push("x".repeat(1024));'),
      throwsA(isA<JsError>()),
    );
  });

  test('describing an error cannot run past the slice', () {
    final stopwatch = Stopwatch()..start();
    expect(
      () => engine.eval('throw { get message() { for (;;) {} } }'),
      throwsA(isA<JsError>()),
    );
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
    engine.eval('__post("3")');
    expect(engine.takeOutbox(), [3]);
  });

  test('an inherited toJSON cannot hang error reporting', () {
    expect(
      () => engine.eval('''
        Object.prototype.toJSON = function () { for (;;) {} };
        throw new Error("boom");
      '''),
      throwsA(isA<JsError>().having((e) => e.message, 'message', 'boom')),
    );
  });

  test('caps the outbox and keeps earlier messages', () {
    expect(
      () => engine.eval('''
        __post('"first"');
        const big = JSON.stringify('x'.repeat(1 << 20));
        for (let i = 0; i < 64; i++) __post(big);
      '''),
      throwsA(isA<JsError>().having((e) => e.name, 'name', 'RangeError')),
    );
    final messages = engine.takeOutbox();
    expect(messages.first, 'first');
    engine.eval('__post("4")');
    expect(engine.takeOutbox(), [4]);
  });

  test('rejects use after dispose', () {
    engine.dispose();
    expect(engine.isDisposed, isTrue);
    expect(() => engine.eval('1'), throwsStateError);
  });
}
