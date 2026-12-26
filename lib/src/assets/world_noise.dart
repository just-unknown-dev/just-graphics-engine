import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

/// The two tiling pictures the weather is drawn from, made in code once:
/// [sky] (clouds, and where rain gathers) and [water] (ripples and foam).
final class WorldNoiseData {
  WorldNoiseData._(this.sky, this.water);

  /// Made on another isolate, with at most [maxLevels] levels each.
  static Future<WorldNoiseData> build({int maxLevels = 9}) =>
      compute(buildNow, maxLevels);

  /// [build] on this isolate.
  static WorldNoiseData buildNow([int maxLevels = 9]) => WorldNoiseData._(
    _levels(_sky(), maxLevels),
    _levels(_water(), maxLevels),
  );

  /// Width and height, pixels.
  static const int size = 256;

  /// RGBA8 levels, largest first: r how thick a cloud is (spread so that a
  /// share s of the picture lies above 1 - s), g what frays its edges, b
  /// high wisps (spread as r), a where water stands (spread as r).
  final List<Uint8List> sky;

  /// RGBA8 levels: rg the slope of a rippled surface (0.5 is flat), b its
  /// height, a the pattern of foam.
  final List<Uint8List> water;

  static Uint8List _sky() {
    const n = size;
    final base = Float64List(n * n), wisp = Float64List(n * n);
    final pool = Float64List(n * n), fray = Float64List(n * n);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final u = x / n, v = y / n, o = y * n + x;
        // Heaped: soft lumps with rounded cells cut into them.
        final soft = _fbm(u, v, 4, 5, 11);
        final cells =
            0.6 * _cells(u, v, 6, 23) +
            0.28 * _cells(u, v, 13, 29) +
            0.12 * _cells(u, v, 27, 31);
        base[o] = soft * 0.62 + cells * 0.55;
        fray[o] = 0.6 * _cells(u, v, 18, 37) + 0.4 * _cells(u, v, 40, 41);
        // Drawn out along u and bent.
        final bend = _fbm(u, v, 3, 3, 43) * 0.12;
        wisp[o] = _fbm(u, v + bend, 3, 5, 47, stretch: 5);
        pool[o] = _fbm(u, v, 5, 4, 53);
      }
    }
    _spread(base);
    _spread(wisp);
    _spread(pool);
    final out = Uint8List(n * n * 4);
    for (var i = 0; i < n * n; i++) {
      out[i * 4] = (base[i] * 255).round();
      out[i * 4 + 1] = (fray[i].clamp(0.0, 1.0) * 255).round();
      out[i * 4 + 2] = (wisp[i] * 255).round();
      out[i * 4 + 3] = (pool[i] * 255).round();
    }
    return out;
  }

  static Uint8List _water() {
    const n = size;
    final height = Float64List(n * n);
    final random = math.Random(7);
    // Ripples every way, more and steeper the shorter they are.
    final waves = [
      for (var i = 0; i < 34; i++)
        (
          fx: random.nextInt(25) - 12,
          fy: random.nextInt(25) - 12,
          at: random.nextDouble() * math.pi * 2,
        ),
    ].where((w) => w.fx * w.fx + w.fy * w.fy > 4);
    for (final w in waves) {
      final f = math.sqrt((w.fx * w.fx + w.fy * w.fy).toDouble());
      for (var y = 0; y < n; y++) {
        for (var x = 0; x < n; x++) {
          height[y * n + x] +=
              math.sin(math.pi * 2 * (w.fx * x + w.fy * y) / n + w.at) / f;
        }
      }
    }
    var least = double.infinity, most = -double.infinity;
    for (final h in height) {
      least = math.min(least, h);
      most = math.max(most, h);
    }
    final out = Uint8List(n * n * 4);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final o = (y * n + x) * 4;
        double at(int x, int y) => height[((y + n) % n) * n + (x + n) % n];
        final dx = (at(x + 1, y) - at(x - 1, y)) * 2.2;
        final dy = (at(x, y + 1) - at(x, y - 1)) * 2.2;
        out[o] = ((dx * 0.5 + 0.5).clamp(0.0, 1.0) * 255).round();
        out[o + 1] = ((dy * 0.5 + 0.5).clamp(0.0, 1.0) * 255).round();
        out[o + 2] = ((height[y * n + x] - least) / (most - least) * 255)
            .round();
        final u = x / n, v = y / n;
        final lace =
            0.65 * (1 - _cells(u, v, 11, 61)) +
            0.35 * (1 - _cells(u, v, 25, 67));
        out[o + 3] = ((lace * lace * 1.9).clamp(0.0, 1.0) * 255).round();
      }
    }
    return out;
  }

  /// Rewrites [values] so they are spread evenly over 0–1.
  static void _spread(Float64List values) {
    const bins = 4096;
    var least = double.infinity, most = -double.infinity;
    for (final v in values) {
      least = math.min(least, v);
      most = math.max(most, v);
    }
    final count = Int32List(bins + 1);
    int bin(double v) => ((v - least) / (most - least) * (bins - 1)).floor();
    for (final v in values) {
      count[bin(v) + 1]++;
    }
    for (var i = 1; i <= bins; i++) {
      count[i] += count[i - 1];
    }
    for (var i = 0; i < values.length; i++) {
      final b = bin(values[i]);
      values[i] = (count[b] + count[b + 1]) / 2 / values.length;
    }
  }

  static int _hash(int x, int y, int seed) {
    var h = (x * 374761 + y * 668265 + seed * 9176) & 0x3FFFFFF;
    h = ((h ^ (h >> 13)) * 12741) & 0x3FFFFFF;
    h = ((h ^ (h >> 11)) * 15731) & 0x3FFFFFF;
    return h ^ (h >> 14);
  }

  static double _unit(int x, int y, int seed) =>
      (_hash(x, y, seed) & 0xFFFF) / 65535;

  /// Smooth noise 0–1 of [cells] cells across, tiling.
  static double _smooth(double u, double v, int cellsX, int cellsY, int seed) {
    final x = u * cellsX, y = v * cellsY;
    final x0 = x.floor(), y0 = y.floor();
    final fx = x - x0, fy = y - y0;
    double corner(int dx, int dy) {
      final a =
          _unit((x0 + dx) % cellsX, (y0 + dy) % cellsY, seed) * math.pi * 2;
      return math.cos(a) * (fx - dx) + math.sin(a) * (fy - dy);
    }

    final sx = fx * fx * fx * (fx * (fx * 6 - 15) + 10);
    final sy = fy * fy * fy * (fy * (fy * 6 - 15) + 10);
    final a = corner(0, 0) + (corner(1, 0) - corner(0, 0)) * sx;
    final b = corner(0, 1) + (corner(1, 1) - corner(0, 1)) * sx;
    return (a + (b - a) * sy) * 0.7071 + 0.5;
  }

  static double _fbm(
    double u,
    double v,
    int cells,
    int octaves,
    int seed, {
    int stretch = 1,
  }) {
    var sum = 0.0, weight = 0.5, total = 0.0, across = cells;
    for (var i = 0; i < octaves; i++) {
      sum += _smooth(u, v, across, across * stretch, seed + i) * weight;
      total += weight;
      weight *= 0.5;
      across *= 2;
    }
    return sum / total;
  }

  /// 1 at the middle of scattered cells falling to 0 between them, tiling.
  static double _cells(double u, double v, int cells, int seed) {
    final x = u * cells, y = v * cells;
    final x0 = x.floor(), y0 = y.floor();
    var nearest = 9.0;
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        final cx = x0 + dx, cy = y0 + dy;
        final wx = (cx + cells) % cells, wy = (cy + cells) % cells;
        final px = cx + _unit(wx, wy, seed) - x;
        final py = cy + _unit(wx, wy, seed + 1) - y;
        nearest = math.min(nearest, px * px + py * py);
      }
    }
    return (1 - math.sqrt(nearest)).clamp(0.0, 1.0);
  }

  static List<Uint8List> _levels(Uint8List first, int most) {
    final out = [first];
    for (var n = size ~/ 2; n >= 1 && out.length < most; n ~/= 2) {
      final from = out.last, to = Uint8List(n * n * 4);
      final wide = n * 2;
      for (var y = 0; y < n; y++) {
        for (var x = 0; x < n; x++) {
          final a = (y * 2 * wide + x * 2) * 4, b = a + wide * 4;
          for (var c = 0; c < 4; c++) {
            to[(y * n + x) * 4 + c] =
                (from[a + c] +
                    from[a + 4 + c] +
                    from[b + c] +
                    from[b + 4 + c] +
                    2) >>
                2;
          }
        }
      }
      out.add(to);
    }
    return out;
  }
}
