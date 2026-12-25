// When Android's OpenGL ES may be drawn with (GlContextGate), and on which
// devices never (dropsContextBetweenFrames). No GPU: what makes the raster
// thread's context current is a stand-in.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/src/gpu/backends/android_gles.dart';
import 'package:just_graphics_engine/src/gpu/gl_context_gate.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  void app(AppLifecycleState state) =>
      binding.handleAppLifecycleStateChanged(state);
  void toBackground() {
    app(AppLifecycleState.inactive);
    app(AppLifecycleState.hidden);
    app(AppLifecycleState.paused);
  }

  setUp(() => app(AppLifecycleState.resumed));

  test(
    'opens once the raster thread holds its context, and only once',
    () async {
      final bound = Completer<void>();
      var binds = 0;
      final gate = GlContextGate(() {
        binds++;
        return bound.future;
      });
      expect(gate.isOpen, isFalse);
      var opened = 0;
      unawaited(gate.open().then((_) => opened++));
      unawaited(gate.open().then((_) => opened++));
      await pumpEventQueue();
      expect((binds, opened), (1, 0));
      expect(gate.isOpen, isFalse);

      bound.complete();
      await pumpEventQueue();
      expect((binds, opened), (1, 2));
      expect(gate.isOpen, isTrue);
      await gate.open();
      expect(binds, 1);
    },
  );

  test('closes with the app hidden, and opens again when it is back', () async {
    var binds = 0;
    final gate = GlContextGate(() async => binds++);
    await gate.open();
    expect(gate.isOpen, isTrue);

    toBackground();
    expect(gate.isOpen, isFalse);
    var opened = false;
    unawaited(gate.open().then((_) => opened = true));
    await pumpEventQueue();
    expect((binds, opened), (1, false), reason: 'nothing to bind to yet');

    app(AppLifecycleState.hidden);
    expect(gate.isOpen, isFalse);
    app(AppLifecycleState.inactive);
    expect(gate.isOpen, isFalse, reason: 'the context is not bound yet');
    await pumpEventQueue();
    expect((binds, opened), (2, true));
    expect(gate.isOpen, isTrue);
  });

  test('stays open under a dialog: inactive is not hidden', () async {
    final gate = GlContextGate(() async {});
    await gate.open();
    app(AppLifecycleState.inactive);
    expect(gate.isOpen, isTrue);
  });

  test('hidden while it binds: not open until bound again', () async {
    final first = Completer<void>();
    var binds = 0;
    final gate = GlContextGate(
      () => ++binds == 1 ? first.future : Future.value(),
    );
    unawaited(gate.open());
    await pumpEventQueue();
    toBackground();
    first.complete();
    await pumpEventQueue();
    expect(gate.isOpen, isFalse);
    expect(binds, 1);

    app(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(gate.isOpen, isTrue);
    expect(binds, 2);
  });

  test('hidden and back while it binds: bound once more', () async {
    final first = Completer<void>();
    var binds = 0;
    final gate = GlContextGate(
      () => ++binds == 1 ? first.future : Future.value(),
    );
    unawaited(gate.open());
    await pumpEventQueue();
    toBackground();
    app(AppLifecycleState.resumed);
    first.complete();
    await pumpEventQueue();
    expect(gate.isOpen, isTrue);
    expect(binds, 2);
  });

  test('a failed bind is told, and tried again when next asked', () async {
    var binds = 0;
    final gate = GlContextGate(() async {
      if (++binds == 1) throw StateError('no context');
    });
    await expectLater(gate.open(), throwsStateError);
    expect(gate.isOpen, isFalse);
    await pumpEventQueue();
    expect(gate.isOpen, isTrue);
  });

  group('devices that give the context up between frames', () {
    bool drops(Map<String, String> properties) =>
        dropsContextBetweenFrames((name) => properties[name] ?? '');

    test('Android 10 and older on MT6762 and MT6765', () {
      for (final chip in ['mt6762', 'MT6765', 'mt6765v']) {
        expect(
          drops({'ro.build.version.sdk': '29', 'ro.board.platform': chip}),
          isTrue,
        );
        expect(
          drops({
            'ro.build.version.sdk': '28',
            'ro.vendor.mediatek.platform': chip,
          }),
          isTrue,
        );
        expect(
          drops({'ro.build.version.sdk': '30', 'ro.board.platform': chip}),
          isFalse,
        );
      }
    });

    test('no others, nor where the properties cannot be read', () {
      expect(
        drops({'ro.build.version.sdk': '29', 'ro.board.platform': 'sm8250'}),
        isFalse,
      );
      expect(drops({'ro.board.platform': 'mt6765'}), isFalse);
      expect(drops({}), isFalse);
      expect(dropsContextBetweenFrames(), isFalse, reason: 'not Android');
    });
  });
}
