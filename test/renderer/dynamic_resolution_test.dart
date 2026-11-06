// Dynamic resolution: fewer pixels while frames run slow, more again with
// time to spare, once a second, between its limits.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/renderer.dart';

void main() {
  /// A second of frames that each took [seconds].
  void second(DynamicResolution d, double seconds) {
    for (var t = 0.0; t < 1.0001; t += seconds) {
      d.frame(seconds);
    }
  }

  test('off, it stays at full scale whatever the frames take', () {
    final d = DynamicResolution();
    second(d, 1 / 20);
    expect(d.scale, 1);
  });

  test('slow frames lower the scale a step a second, to its floor', () {
    final d = DynamicResolution(enabled: true, minScale: 0.6);
    second(d, 1 / 30);
    expect(d.scale, closeTo(0.9, 1e-9));
    for (var i = 0; i < 10; i++) {
      second(d, 1 / 30);
    }
    expect(d.scale, 0.6);
  });

  test('frames with time to spare raise it again, to its ceiling', () {
    final d = DynamicResolution(enabled: true, minScale: 0.5);
    for (var i = 0; i < 3; i++) {
      second(d, 1 / 30);
    }
    expect(d.scale, closeTo(0.7, 1e-9));
    second(d, 1 / 120);
    expect(d.scale, closeTo(0.8, 1e-9));
    for (var i = 0; i < 10; i++) {
      second(d, 1 / 120);
    }
    expect(d.scale, 1);
  });

  test('frames near the target leave it where it is', () {
    final d = DynamicResolution(enabled: true);
    for (var i = 0; i < 3; i++) {
      second(d, 1 / 30);
    }
    final held = d.scale;
    second(d, 1 / 60);
    expect(d.scale, held);
  });

  test('a stall (a frame over half a second) is not counted', () {
    final d = DynamicResolution(enabled: true);
    for (var i = 0; i < 5; i++) {
      d.frame(2);
    }
    expect(d.scale, 1);
  });

  test('reset goes back to full scale and forgets the window', () {
    final d = DynamicResolution(enabled: true);
    for (var i = 0; i < 3; i++) {
      second(d, 1 / 30);
    }
    d.reset();
    expect(d.scale, 1);
    // Half a second of slow frames is not a full window.
    for (var i = 0; i < 15; i++) {
      d.frame(1 / 30);
    }
    expect(d.scale, 1);
  });
}
