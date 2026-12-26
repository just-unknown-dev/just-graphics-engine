// The atmosphere's tables, the light taken from them, and the noise the
// clouds and the water are drawn from.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/assets.dart';

import '../renderer/look_out.dart' if (dart.library.js_interop) '../renderer/look_out_web.dart';

void main() {
  final clear = AtmosphereTables.buildNow(1);

  (double, double, double) toward(double degrees) {
    final a = degrees * math.pi / 180;
    return (math.cos(a), -math.sin(a), 0);
  }

  test('the sun reddens as it sinks and is gone below the horizon', () {
    (double, double, double) at(double degrees) {
      final (x, y, z) = toward(degrees);
      return clear.sunlight(x, y, z);
    }

    final (nr, ng, nb) = at(90);
    expect(nr, inInclusiveRange(0.85, 1));
    expect(nb, inInclusiveRange(0.6, 0.85));
    expect(ng, inInclusiveRange(nb, nr));
    final (lr, lg, lb) = at(4);
    expect(lr, lessThan(nr));
    expect(lb / lr, lessThan(0.25));
    expect(lg / lr, lessThan(0.75));
    expect(at(-2), (0, 0, 0));
  });

  test('the sky is blue by day, red round a low sun, dark at night', () {
    Float32List sky(double x, double y, double z, double sun) {
      final n = math.sqrt(x * x + y * y + z * z);
      final out = Float32List(3);
      clear.radianceInto(x / n, y / n, z / n, toward(sun), out);
      return out;
    }

    final noon = sky(0, -1, 0.3, 60);
    expect(noon[2], greaterThan(noon[0] * 2.5));
    expect(noon[2], inInclusiveRange(0.02, 0.2));
    final horizon = sky(0, -0.05, 1, 60);
    expect(horizon[1], greaterThan(noon[1]), reason: 'paler toward the horizon');
    final dusk = sky(1, -0.05, 0, 1);
    expect(dusk[0], greaterThan(dusk[2] * 2));
    final night = sky(0, -1, 0, -20);
    expect(night[2], lessThan(noon[2] / 1000));
  });

  test('haze whitens the horizon and dims the sun', () {
    final hazy = AtmosphereTables.buildNow(5);
    final (x, y, z) = toward(20);
    expect(hazy.sunlight(x, y, z).$2, lessThan(clear.sunlight(x, y, z).$2 * 0.92));
  });

  test('the light taken from it comes from above, under clouds evenly', () {
    SkyLight light(double cover) => (
      sun: toward(50),
      sunLight: (4, 4, 4),
      moon: (0, 1, 0),
      moonLight: (0, 0, 0),
      brightness: 1,
      night: (0, 0, 0),
      cloudCover: cover,
      cloudLight: (0.4, 0.4, 0.4),
      ground: (0.05, 0.05, 0.05),
    );
    final clock = Stopwatch()..start();
    final open = AtmosphereTables.environmentNow(clear, light(0));
    final ms = clock.elapsedMilliseconds;
    // sh[1] is the light's leaning along y: below 0 it comes from above.
    expect(open.sh[1 * 3 + 2], lessThan(0));
    expect(open.sh[2], greaterThan(open.sh[0]), reason: 'blue');
    final closed = AtmosphereTables.environmentNow(clear, light(1));
    expect(closed.sh[2], closeTo(closed.sh[0], closed.sh[0] * 0.05));
    expect(ms, lessThan(1500));
  });

  test('a share of the clouds lies above its threshold; both tile', () {
    final noise = WorldNoiseData.buildNow();
    expect(noise.sky, hasLength(9));
    const n = WorldNoiseData.size;
    final sky = noise.sky.first, water = noise.water.first;
    for (final c in [0, 2, 3]) {
      for (final share in [0.25, 0.5, 0.8]) {
        var above = 0;
        for (var i = c; i < sky.length; i += 4) {
          if (sky[i] > (1 - share) * 255) above++;
        }
        expect(above / (n * n), closeTo(share, 0.02));
      }
    }
    for (final (image, c) in [(sky, 0), (sky, 1), (sky, 2), (sky, 3), (water, 0), (water, 2)]) {
      var inside = 0.0, across = 0.0;
      for (var y = 0; y < n; y++) {
        int at(int x) => image[(y * n + x) * 4 + c];
        across += (at(0) - at(n - 1)).abs();
        inside += (at(100) - at(99)).abs();
      }
      expect(across, lessThan(inside * 2 + 300), reason: 'channel $c');
    }
    keepRgba('noise_sky', sky, n);
    keepRgba('noise_water', water, n);
  });
}
