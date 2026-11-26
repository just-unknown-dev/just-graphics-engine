import 'dart:math' as math;
import 'dart:typed_data';

/// The built-in decals, each a cell of [DecalAtlasData]: marks laid on
/// surfaces when a decal names no image of its own.
enum DecalSprite {
  /// A bullet's hole in stone or plaster: a dark hole, a chipped crater, a
  /// sooty ring.
  bulletHole,

  /// A second bullet hole, chipped another way.
  bulletHole2,

  /// A bullet's hole punched in metal: a bright raised rim, a scorched ring.
  bulletHoleMetal,

  /// A dent in metal, scuffed bright at its middle.
  dent,

  /// Cracks running out from a point.
  crack,

  /// Cracks running out another way.
  crack2,

  /// A burn's soft black.
  scorch,

  /// A splash of paint (tint it with the decal's colour).
  splat,

  /// A stain of dirt.
  grime,

  /// A second stain of dirt.
  grime2,

  /// A puddle: dark and glossy.
  puddle,

  /// Fine scratches.
  scratches,

  /// A boot's print.
  footprint,

  /// A streak where something ran down a wall: rust, water.
  leak,

  /// A road marking's arrow, pointing up the decal (-v).
  arrow,

  /// A road marking's stripe, along the decal.
  stripe,
}

/// The built-in decals by the names decal files use: each name's cells
/// (several for one chosen at random per decal, as `bulletHole`).
abstract final class DecalSprites {
  /// Every name, with its cells.
  static final Map<String, List<DecalSprite>> byName = {
    'bulletHole': const [DecalSprite.bulletHole, DecalSprite.bulletHole2],
    'bulletHoleMetal': const [DecalSprite.bulletHoleMetal],
    'dent': const [DecalSprite.dent],
    'crack': const [DecalSprite.crack, DecalSprite.crack2],
    'scorch': const [DecalSprite.scorch],
    'splat': const [DecalSprite.splat],
    'grime': const [DecalSprite.grime, DecalSprite.grime2],
    'puddle': const [DecalSprite.puddle],
    'scratches': const [DecalSprite.scratches],
    'footprint': const [DecalSprite.footprint],
    'leak': const [DecalSprite.leak],
    'arrow': const [DecalSprite.arrow],
    'stripe': const [DecalSprite.stripe],
  };

  /// [name]'s cells; a bullet hole for a name it doesn't know.
  static List<DecalSprite> cellsOf(String name) =>
      byName[name] ?? const [DecalSprite.bulletHole];
}

/// The built-in decals drawn as three images of [cells] × [cells] cells of
/// [cellSize] pixels, each with its mip levels — what a lit material reads:
///
/// - [color]: sRGB colour, the shape in alpha (straight);
/// - [normal]: tangent-space normals (x right along u, y up against v, z
///   out), from each decal's own relief;
/// - [surface]: glTF's metal-rough layout — roughness in green, metal in
///   blue (red, occlusion, is 1).
///
/// Made in code (no file to ship), the same on every platform; every decal
/// on them shares one material and so one draw call.
final class DecalAtlasData {
  DecalAtlasData._(this.cellSize, this.color, this.normal, this.surface);

  /// Cells across (and down).
  static const int cells = 4;

  /// Makes the atlas with cells of [cellSize] pixels (a power of two), and
  /// mip levels down to [maxLevels] (all of them when null).
  factory DecalAtlasData.build({int cellSize = 128, int? maxLevels}) {
    final size = cellSize * cells;
    final color = Uint8List(size * size * 4);
    final normal = Uint8List(size * size * 4);
    final surface = Uint8List(size * size * 4);
    final cell = _Cell(cellSize);
    for (final sprite in DecalSprite.values) {
      cell.clear();
      _draw(sprite, cell);
      cell.writeInto(
        sprite.index % cells * cellSize,
        sprite.index ~/ cells * cellSize,
        size,
        color,
        normal,
        surface,
      );
    }
    final most = maxLevels ?? 1 + (math.log(size) / math.ln2).floor();
    List<Uint8List> chain(Uint8List top, _Halve halve) {
      final levels = [top];
      var w = size;
      while (w > 1 && levels.length < most) {
        levels.add(halve(levels.last, w));
        w ~/= 2;
      }
      return levels;
    }

    return DecalAtlasData._(
      cellSize,
      chain(color, _halveColor),
      chain(normal, _halveNormal),
      chain(surface, _halvePlain),
    );
  }

  /// Pixels across a cell.
  final int cellSize;

  /// Width (and height) of each image, pixels.
  int get size => cellSize * cells;

  /// Colour (sRGB) and shape (alpha), largest level first.
  final List<Uint8List> color;

  /// Tangent-space normals, largest level first.
  final List<Uint8List> normal;

  /// Roughness (green) and metal (blue), largest level first.
  final List<Uint8List> surface;

  /// The texture coordinates of [sprite]'s cell: (u0, v0, u1, v1), a texel
  /// in from its edges.
  (double, double, double, double) uvOf(DecalSprite sprite) =>
      uvOfSprite(sprite, cellSize: cellSize);

  /// [sprite]'s cell in an atlas of [cellSize] cells, as [uvOf] gives it —
  /// without making the atlas.
  static (double, double, double, double) uvOfSprite(
    DecalSprite sprite, {
    int cellSize = 128,
  }) {
    final size = cellSize * cells;
    final i = sprite.index;
    final x = i % cells, y = i ~/ cells;
    final inset = 1 / size;
    return (
      x / cells + inset,
      y / cells + inset,
      (x + 1) / cells - inset,
      (y + 1) / cells - inset,
    );
  }

  // ── The decals

  static void _draw(DecalSprite sprite, _Cell c) {
    final seed = sprite.index * 7919 + 17;
    switch (sprite) {
      case DecalSprite.bulletHole:
      case DecalSprite.bulletHole2:
        final wobble = sprite == DecalSprite.bulletHole ? 0.12 : 0.2;
        c.each((x, y, r, a) {
          final n = _fbm(x * 3, y * 3, seed, 3);
          final rr = r + (n - 0.5) * wobble;
          // The hole: dark and deep.
          if (rr < 0.17) {
            c.set(0.05, 0.05, 0.05, 1, height: -1, roughness: 1);
            return;
          }
          // The crater: chipped, paler stone, rising to its rim.
          if (rr < 0.46) {
            final t = (rr - 0.17) / 0.29;
            final shade = 0.55 + 0.25 * n;
            c.set(
              shade,
              shade * 0.97,
              shade * 0.93,
              1,
              height: -1 + t * 1.1 + (n - 0.5) * 0.3,
              roughness: 0.95,
            );
            return;
          }
          // Soot and dust, fading out; a few fine cracks.
          final crack = _rays(a, seed, 7) * _smooth(0.85, 0.5, rr);
          final soot = _smooth(0.92, 0.46, rr) * (0.45 + 0.4 * n);
          final alpha = math.max(soot, crack * 0.9);
          if (alpha <= 0.004) return;
          c.set(0.12, 0.11, 0.1, alpha, height: -crack * 0.6, roughness: 0.95);
        });
      case DecalSprite.bulletHoleMetal:
        c.each((x, y, r, a) {
          final n = _fbm(x * 4, y * 4, seed, 2);
          if (r < 0.16) {
            c.set(0.03, 0.03, 0.03, 1, height: -1, roughness: 0.6);
            return;
          }
          if (r < 0.34) {
            // The rim, pushed out and torn bright.
            final t = (r - 0.16) / 0.18;
            final lift = math.sin(t * math.pi);
            final shade = 0.55 + 0.35 * lift + 0.1 * n;
            c.set(
              shade,
              shade,
              shade * 0.98,
              1,
              height: lift * 0.9,
              roughness: 0.3,
              metallic: 1,
            );
            return;
          }
          // A scorched ring of bluing and soot.
          final ring = _smooth(0.75, 0.34, r) * (0.5 + 0.4 * n);
          if (ring <= 0.004) return;
          c.set(
            0.14,
            0.12,
            0.13,
            ring,
            height: 0,
            roughness: 0.5,
            metallic: 0.6,
          );
        });
      case DecalSprite.dent:
        c.each((x, y, r, a) {
          if (r >= 0.9) return;
          final n = _fbm(x * 6, y * 6, seed, 2);
          final scuff = _smooth(0.45, 0, r);
          final alpha = _smooth(0.9, 0.6, r) * (0.35 + 0.5 * scuff);
          final shade = 0.45 + 0.4 * scuff * (0.6 + 0.4 * n);
          c.set(
            shade,
            shade,
            shade,
            alpha,
            height: -(1 - r * r / 0.81) * 0.9,
            roughness: 0.35 + 0.3 * (1 - scuff),
            metallic: 0.8,
          );
        });
      case DecalSprite.crack:
      case DecalSprite.crack2:
        final lines = _crackLines(seed, sprite == DecalSprite.crack ? 6 : 9);
        c.each((x, y, r, a) {
          var d = 1.0;
          for (final l in lines) {
            d = math.min(d, l.distance(x, y));
          }
          final width = 0.025 + 0.02 * _fbm(x * 5, y * 5, seed, 2);
          final line = _smooth(width, width * 0.3, d) * _smooth(0.95, 0.6, r);
          if (line <= 0.004) return;
          c.set(0.06, 0.06, 0.06, line, height: -line, roughness: 1);
        });
      case DecalSprite.scorch:
        c.each((x, y, r, a) {
          final n = _fbm(x * 2.5, y * 2.5, seed, 4);
          final alpha =
              _smooth(1, 0.15, r + (n - 0.5) * 0.45) * (0.7 + 0.3 * n);
          if (alpha <= 0.004) return;
          final shade = 0.03 + 0.06 * n;
          c.set(shade, shade * 0.95, shade * 0.9, alpha, roughness: 1);
        });
      case DecalSprite.splat:
        c.each((x, y, r, a) {
          final n = _fbm(x * 2, y * 2, seed, 3);
          final edge = 0.55 + 0.25 * math.sin(a * 5 + n * 4) * n;
          var alpha = _smooth(edge, edge - 0.05, r);
          // Droplets thrown wide.
          final dx = x * 6, dy = y * 6;
          final cx = dx.floorToDouble() + 0.5, cy = dy.floorToDouble() + 0.5;
          final drop = _hash(cx.toInt(), cy.toInt(), seed);
          if (drop > 0.86 && r > 0.6 && r < 0.95) {
            final dd = math.sqrt((dx - cx) * (dx - cx) + (dy - cy) * (dy - cy));
            alpha = math.max(alpha, _smooth(0.3, 0.2, dd));
          }
          if (alpha <= 0.004) return;
          c.set(0.95, 0.95, 0.95, alpha, height: alpha * 0.4, roughness: 0.35);
        });
      case DecalSprite.grime:
      case DecalSprite.grime2:
        c.each((x, y, r, a) {
          final n = _fbm(x * 3.2, y * 3.2, seed, 5);
          final alpha =
              _smooth(1, 0.2, r + (n - 0.5) * 0.6) * math.pow(n, 1.6) * 1.4;
          if (alpha <= 0.004) return;
          c.set(0.18, 0.14, 0.1, alpha.clamp(0.0, 1.0), roughness: 0.95);
        });
      case DecalSprite.puddle:
        c.each((x, y, r, a) {
          final n = _fbm(x * 1.6, y * 1.6, seed, 3);
          final alpha = _smooth(0.85, 0.65, r + (n - 0.5) * 0.4);
          if (alpha <= 0.004) return;
          c.set(0.08, 0.08, 0.09, alpha * 0.85, roughness: 0.04);
        });
      case DecalSprite.scratches:
        final lines = [
          for (var i = 0; i < 14; i++)
            _Segment(
              _hash(i, 1, seed) * 1.6 - 0.8,
              _hash(i, 2, seed) * 1.6 - 0.8,
              _hash(i, 3, seed) * 1.6 - 0.8,
              _hash(i, 4, seed) * 1.6 - 0.8,
            ),
        ];
        c.each((x, y, r, a) {
          var d = 1.0;
          for (final l in lines) {
            d = math.min(d, l.distance(x, y));
          }
          final line = _smooth(0.012, 0.003, d) * _smooth(0.95, 0.7, r);
          if (line <= 0.004) return;
          c.set(
            0.75,
            0.75,
            0.75,
            line,
            height: -line * 0.5,
            roughness: 0.4,
            metallic: 0.5,
          );
        });
      case DecalSprite.footprint:
        c.each((x, y, r, a) {
          // A sole (front, up the decal) and a heel.
          final sole = _ellipse(x, y + 0.28, 0.34, 0.5);
          final heel = _ellipse(x, y - 0.55, 0.28, 0.24);
          final inside = math.max(sole, heel);
          if (inside <= 0) return;
          // Tread: bars across.
          final tread = (math.sin(y * 42) > 0.2) ? 1.0 : 0.45;
          final n = _fbm(x * 5, y * 5, seed, 2);
          final alpha = inside * tread * (0.55 + 0.35 * n);
          c.set(0.12, 0.09, 0.07, alpha, height: -alpha * 0.4, roughness: 0.95);
        });
      case DecalSprite.leak:
        c.each((x, y, r, a) {
          // Runs down from the top (v grows down), narrowing as it goes.
          final t = (y + 1) / 2;
          final n = _fbm(x * 4, y * 1.5, seed, 4);
          final width = 0.55 * (1 - t * 0.6) * (0.6 + 0.6 * n);
          final across = _smooth(width, width * 0.3, x.abs());
          final alpha = across * _smooth(1, 0.7, t) * (0.4 + 0.5 * n);
          if (alpha <= 0.004) return;
          c.set(0.35, 0.2, 0.1, alpha, roughness: 0.8);
        });
      case DecalSprite.arrow:
        c.each((x, y, r, a) {
          final shaft = x.abs() < 0.13 && y > -0.2 && y < 0.85;
          final head = y <= -0.2 && y > -0.85 && x.abs() < (y + 0.85) * 0.75;
          if (!shaft && !head) return;
          final wear = _fbm(x * 9, y * 9, seed, 3);
          final alpha = wear > 0.3 ? 1.0 : wear / 0.3;
          c.set(0.92, 0.92, 0.9, alpha, height: 0.1, roughness: 0.6);
        });
      case DecalSprite.stripe:
        c.each((x, y, r, a) {
          if (x.abs() > 0.4) return;
          final wear = _fbm(x * 9, y * 9, seed, 3);
          final alpha =
              (wear > 0.28 ? 1.0 : wear / 0.28) * _smooth(0.4, 0.36, x.abs());
          c.set(0.92, 0.92, 0.9, alpha, height: 0.1, roughness: 0.6);
        });
    }
  }

  // ── Helpers

  static double _ellipse(double x, double y, double rx, double ry) {
    final d = (x * x) / (rx * rx) + (y * y) / (ry * ry);
    return _smooth(1, 0.8, d);
  }

  /// How close [angle] is to one of [count] random rays out from the middle.
  static double _rays(double angle, int seed, int count) {
    var best = 0.0;
    for (var i = 0; i < count; i++) {
      final ray = _hash(i, 9, seed) * 2 * math.pi;
      var d = (angle - ray).abs() % (2 * math.pi);
      if (d > math.pi) d = 2 * math.pi - d;
      best = math.max(best, _smooth(0.06, 0.01, d));
    }
    return best;
  }

  static List<_Segment> _crackLines(int seed, int count) {
    final out = <_Segment>[];
    for (var i = 0; i < count; i++) {
      // Each crack walks out from near the middle, turning as it goes.
      var x = (_hash(i, 1, seed) - 0.5) * 0.1;
      var y = (_hash(i, 2, seed) - 0.5) * 0.1;
      var angle = _hash(i, 3, seed) * 2 * math.pi;
      for (var k = 0; k < 5; k++) {
        final step = 0.12 + _hash(i, k + 10, seed) * 0.08;
        angle += (_hash(i, k + 20, seed) - 0.5) * 0.9;
        final nx = x + math.cos(angle) * step, ny = y + math.sin(angle) * step;
        out.add(_Segment(x, y, nx, ny));
        x = nx;
        y = ny;
        if (x * x + y * y > 0.8) break;
      }
    }
    return out;
  }

  /// GLSL's smoothstep from [edge0] to [edge1] (either way round).
  static double _smooth(double edge0, double edge1, double v) {
    final t = ((v - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Fractal value noise, 0..1.
  static double _fbm(double x, double y, int seed, int octaves) {
    var sum = 0.0, amplitude = 0.5, total = 0.0, f = 1.0;
    for (var o = 0; o < octaves; o++) {
      sum += _noise(x * f, y * f, seed + o * 131) * amplitude;
      total += amplitude;
      amplitude *= 0.5;
      f *= 2;
    }
    return sum / total;
  }

  static double _noise(double x, double y, int seed) {
    final xi = x.floor(), yi = y.floor();
    final fx = x - xi, fy = y - yi;
    final u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy);
    final a = _hash(xi, yi, seed), b = _hash(xi + 1, yi, seed);
    final c = _hash(xi, yi + 1, seed), d = _hash(xi + 1, yi + 1, seed);
    final top = a + (b - a) * u, bottom = c + (d - c) * u;
    return top + (bottom - top) * v;
  }

  static double _hash(int x, int y, int seed) {
    var h = (x * 374761393 + y * 668265263 + seed * 2147483647) & 0x7fffffff;
    h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff;
    return (h & 0xffff) / 0xffff;
  }

  // ── Mips

  static Uint8List _halveColor(Uint8List src, int w) {
    final h = w ~/ 2;
    final out = Uint8List(h * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < h; x++) {
        final a = (y * 2 * w + x * 2) * 4;
        final b = a + 4, c = a + w * 4, d = c + 4;
        final o = (y * h + x) * 4;
        // Colour weighted by alpha, so the clear around a decal doesn't
        // darken its edge.
        final wa = src[a + 3],
            wb = src[b + 3],
            wc = src[c + 3],
            wd = src[d + 3];
        final sum = wa + wb + wc + wd;
        for (var k = 0; k < 3; k++) {
          out[o + k] = sum == 0
              ? (src[a + k] + src[b + k] + src[c + k] + src[d + k]) ~/ 4
              : ((src[a + k] * wa +
                            src[b + k] * wb +
                            src[c + k] * wc +
                            src[d + k] * wd) /
                        sum)
                    .round();
        }
        out[o + 3] = (sum / 4).round();
      }
    }
    return out;
  }

  static Uint8List _halveNormal(Uint8List src, int w) {
    final h = w ~/ 2;
    final out = Uint8List(h * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < h; x++) {
        final a = (y * 2 * w + x * 2) * 4;
        final b = a + 4, c = a + w * 4, d = c + 4;
        final o = (y * h + x) * 4;
        var nx = 0.0, ny = 0.0, nz = 0.0;
        for (final i in [a, b, c, d]) {
          nx += src[i] / 127.5 - 1;
          ny += src[i + 1] / 127.5 - 1;
          nz += src[i + 2] / 127.5 - 1;
        }
        final l = math.sqrt(nx * nx + ny * ny + nz * nz);
        if (l < 1e-6) {
          nx = 0;
          ny = 0;
          nz = 1;
        } else {
          nx /= l;
          ny /= l;
          nz /= l;
        }
        out
          ..[o] = ((nx * 0.5 + 0.5) * 255).round()
          ..[o + 1] = ((ny * 0.5 + 0.5) * 255).round()
          ..[o + 2] = ((nz * 0.5 + 0.5) * 255).round()
          ..[o + 3] = 255;
      }
    }
    return out;
  }

  static Uint8List _halvePlain(Uint8List src, int w) {
    final h = w ~/ 2;
    final out = Uint8List(h * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < h; x++) {
        final a = (y * 2 * w + x * 2) * 4;
        final b = a + 4, c = a + w * 4, d = c + 4;
        final o = (y * h + x) * 4;
        for (var k = 0; k < 4; k++) {
          out[o + k] = (src[a + k] + src[b + k] + src[c + k] + src[d + k]) ~/ 4;
        }
      }
    }
    return out;
  }
}

typedef _Halve = Uint8List Function(Uint8List src, int width);

/// A line from (x0, y0) to (x1, y1), -1..1 across a cell.
final class _Segment {
  const _Segment(this.x0, this.y0, this.x1, this.y1);
  final double x0, y0, x1, y1;

  double distance(double x, double y) {
    final dx = x1 - x0, dy = y1 - y0;
    final l2 = dx * dx + dy * dy;
    final t = l2 < 1e-12
        ? 0.0
        : (((x - x0) * dx + (y - y0) * dy) / l2).clamp(0.0, 1.0);
    final px = x0 + dx * t - x, py = y0 + dy * t - y;
    return math.sqrt(px * px + py * py);
  }
}

/// One cell being drawn: colour, alpha, relief, roughness and metal per
/// pixel, then written into the three images (normals from the relief).
final class _Cell {
  _Cell(this.size)
    : rgba = Float32List(size * size * 4),
      height = Float32List(size * size),
      rough = Float32List(size * size),
      metal = Float32List(size * size);

  final int size;
  final Float32List rgba, height, rough, metal;
  int _at = 0;

  void clear() {
    rgba.fillRange(0, rgba.length, 0);
    height.fillRange(0, height.length, 0);
    rough.fillRange(0, rough.length, 0.9);
    metal.fillRange(0, metal.length, 0);
  }

  /// Calls [draw] for every pixel with (x, y) −1..1 across the cell — kept
  /// off its edge — its distance from the middle and its angle.
  void each(void Function(double x, double y, double r, double a) draw) {
    for (var py = 0; py < size; py++) {
      for (var px = 0; px < size; px++) {
        _at = py * size + px;
        final x = ((px + 0.5) / size * 2 - 1) / 0.94;
        final y = ((py + 0.5) / size * 2 - 1) / 0.94;
        draw(x, y, math.sqrt(x * x + y * y), math.atan2(y, x));
      }
    }
  }

  /// The pixel [each] is at: its colour (linear 0–1, written sRGB), alpha,
  /// relief (−1 down into the surface, 1 up out of it), roughness and
  /// metal.
  void set(
    double r,
    double g,
    double b,
    double alpha, {
    double height = 0,
    double roughness = 0.9,
    double metallic = 0,
  }) {
    final o = _at * 4;
    rgba
      ..[o] = r
      ..[o + 1] = g
      ..[o + 2] = b
      ..[o + 3] = alpha.clamp(0.0, 1.0);
    this.height[_at] = height * alpha.clamp(0.0, 1.0);
    rough[_at] = roughness;
    metal[_at] = metallic;
  }

  void writeInto(
    int ox,
    int oy,
    int stride,
    Uint8List color,
    Uint8List normal,
    Uint8List surface,
  ) {
    int srgb(double v) {
      final c = v.clamp(0.0, 1.0);
      final s = c <= 0.0031308
          ? c * 12.92
          : 1.055 * math.pow(c, 1 / 2.4).toDouble() - 0.055;
      return (s * 255).round();
    }

    // How far the relief tilts the normal: a texel's height change over
    // its width, as if the cell were a centimetre or two deep.
    const strength = 2.5;
    double h(int x, int y) =>
        height[y.clamp(0, size - 1) * size + x.clamp(0, size - 1)];
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        final i = y * size + x;
        final o = ((oy + y) * stride + ox + x) * 4;
        color
          ..[o] = srgb(rgba[i * 4])
          ..[o + 1] = srgb(rgba[i * 4 + 1])
          ..[o + 2] = srgb(rgba[i * 4 + 2])
          ..[o + 3] = (rgba[i * 4 + 3] * 255).round();
        // Up the image is -v: the normal's y leans as the height falls
        // toward +v.
        final du = (h(x + 1, y) - h(x - 1, y)) * strength;
        final dv = (h(x, y + 1) - h(x, y - 1)) * strength;
        var nx = -du, ny = dv, nz = 1.0;
        final l = math.sqrt(nx * nx + ny * ny + nz * nz);
        nx /= l;
        ny /= l;
        nz /= l;
        normal
          ..[o] = ((nx * 0.5 + 0.5) * 255).round()
          ..[o + 1] = ((ny * 0.5 + 0.5) * 255).round()
          ..[o + 2] = ((nz * 0.5 + 0.5) * 255).round()
          ..[o + 3] = 255;
        surface
          ..[o] = 255
          ..[o + 1] = (rough[i].clamp(0.0, 1.0) * 255).round()
          ..[o + 2] = (metal[i].clamp(0.0, 1.0) * 255).round()
          ..[o + 3] = 255;
      }
    }
  }
}
