import 'dart:math' as math;
import 'dart:typed_data';

/// The built-in particle sprites, each a cell of [ParticleAtlasData]: the
/// shapes particle effects are drawn with when they name no image of their
/// own. White, their shape in alpha (smoke and dust shaded a little), so a
/// particle's colour tints them.
enum ParticleSprite {
  /// A soft round glow: embers, glows, generic particles.
  softDot,

  /// A hard round disc.
  dot,

  /// A thin ring.
  ring,

  /// A streak along v, soft at both ends: sparks, tracers, rain.
  spark,

  /// A four-pointed flash: a muzzle seen from the front, a glint.
  star,

  /// A six-pointed flash.
  star6,

  /// A flame along v, wide at v = 0 and tapering to v = 1: a muzzle's
  /// blast seen from the side, stretched along the barrel.
  flame,

  /// A glow with a streak across: a lens flare, a bright light.
  flare,

  /// Puffs of smoke (four variants, chosen at random per particle).
  smoke0,

  /// A second puff of smoke.
  smoke1,

  /// A third puff of smoke.
  smoke2,

  /// A fourth puff of smoke.
  smoke3,

  /// Thin, wispy dust.
  dust,

  /// A chip of something broken: debris.
  debris,

  /// A soft-edged square.
  square,

  /// A wide soft ring: a shockwave, laid flat.
  shockwave,
}

/// The built-in sprites by the names effect files use: each name's cells
/// (several for one chosen at random per particle, as `smoke`).
abstract final class ParticleSprites {
  /// Every name, with its cells.
  static final Map<String, List<ParticleSprite>> byName = {
    'softDot': const [ParticleSprite.softDot],
    'dot': const [ParticleSprite.dot],
    'ring': const [ParticleSprite.ring],
    'spark': const [ParticleSprite.spark],
    'star': const [ParticleSprite.star],
    'star6': const [ParticleSprite.star6],
    'flame': const [ParticleSprite.flame],
    'flare': const [ParticleSprite.flare],
    'smoke': const [
      ParticleSprite.smoke0,
      ParticleSprite.smoke1,
      ParticleSprite.smoke2,
      ParticleSprite.smoke3,
    ],
    'dust': const [ParticleSprite.dust],
    'debris': const [ParticleSprite.debris],
    'square': const [ParticleSprite.square],
    'shockwave': const [ParticleSprite.shockwave],
  };

  /// [name]'s cells; a soft dot for a name it doesn't know.
  static List<ParticleSprite> cellsOf(String name) =>
      byName[name] ?? const [ParticleSprite.softDot];
}

/// The built-in sprites drawn into one RGBA8 image ([cells] × [cells] cells
/// of [cellSize] pixels), with its mip levels: one texture for every
/// particle drawn with them, so they share a draw call.
///
/// Made in code (no file to ship), the same on every platform.
final class ParticleAtlasData {
  ParticleAtlasData._(this.cellSize, this.levels);

  /// Cells across (and down).
  static const int cells = 4;

  /// Makes the atlas with cells of [cellSize] pixels (a power of two), and
  /// mip levels down to [maxLevels] (all of them when null).
  factory ParticleAtlasData.build({int cellSize = 128, int? maxLevels}) {
    final size = cellSize * cells;
    final top = Uint8List(size * size * 4);
    for (final sprite in ParticleSprite.values) {
      _drawCell(top, size, cellSize, sprite);
    }
    final levels = <Uint8List>[top];
    var w = size;
    final most = maxLevels ?? 1 + (math.log(size) / math.ln2).floor();
    while (w > 1 && levels.length < most) {
      levels.add(_halve(levels.last, w));
      w ~/= 2;
    }
    return ParticleAtlasData._(cellSize, levels);
  }

  /// Pixels across a cell.
  final int cellSize;

  /// Width (and height) of the image, pixels.
  int get size => cellSize * cells;

  /// The image and its mip levels, largest first: RGBA8, rows from the top.
  final List<Uint8List> levels;

  /// The texture coordinates of [sprite]'s cell: (u0, v0, u1, v1), half a
  /// texel in from its edges.
  (double, double, double, double) uvOf(ParticleSprite sprite) =>
      uvOfSprite(sprite, cellSize: cellSize);

  /// [sprite]'s cell in an atlas of [cellSize] cells, as [uvOf] gives it —
  /// without making the atlas.
  static (double, double, double, double) uvOfSprite(
    ParticleSprite sprite, {
    int cellSize = 128,
  }) {
    final size = cellSize * cells;
    final i = sprite.index;
    final x = i % cells, y = i ~/ cells;
    final inset = 0.5 / size;
    return (
      x / cells + inset,
      y / cells + inset,
      (x + 1) / cells - inset,
      (y + 1) / cells - inset,
    );
  }

  static Uint8List _halve(Uint8List src, int w) {
    final h = w ~/ 2;
    final out = Uint8List(h * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < h; x++) {
        final a = ((y * 2) * w + x * 2) * 4;
        final b = a + 4, c = a + w * 4, d = c + 4;
        final o = (y * h + x) * 4;
        // Colour weighted by alpha, so a cell's white doesn't bleed grey.
        final wa = src[a + 3],
            wb = src[b + 3],
            wc = src[c + 3],
            wd = src[d + 3];
        final sum = wa + wb + wc + wd;
        for (var k = 0; k < 3; k++) {
          out[o + k] = sum == 0
              ? 255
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

  static void _drawCell(
    Uint8List image,
    int size,
    int cell,
    ParticleSprite sprite,
  ) {
    final ox = (sprite.index % cells) * cell;
    final oy = (sprite.index ~/ cells) * cell;
    final seed = sprite.index * 7919;
    for (var py = 0; py < cell; py++) {
      for (var px = 0; px < cell; px++) {
        // -1..1 across the cell, kept off its edge so mips don't bleed.
        final x = ((px + 0.5) / cell * 2 - 1) / 0.94;
        final y = ((py + 0.5) / cell * 2 - 1) / 0.94;
        final (shade, alpha) = _shape(sprite, x, y, seed);
        final o = ((oy + py) * size + ox + px) * 4;
        final a = (alpha.clamp(0.0, 1.0) * 255).round();
        final s = (shade.clamp(0.0, 1.0) * 255).round();
        image
          ..[o] = s
          ..[o + 1] = s
          ..[o + 2] = s
          ..[o + 3] = a;
      }
    }
  }

  /// A sprite's brightness and alpha at (x, y), each -1..1 across its cell.
  static (double, double) _shape(
    ParticleSprite sprite,
    double x,
    double y,
    int seed,
  ) {
    final r = math.sqrt(x * x + y * y);
    double edge(double a) => r >= 1 ? 0 : a * _smooth(1, 0.85, r);
    switch (sprite) {
      case ParticleSprite.softDot:
        return (1, edge(math.exp(-r * r * 4.5)));
      case ParticleSprite.dot:
        return (1, _smooth(1, 0.9, r));
      case ParticleSprite.ring:
        final d = (r - 0.78) / 0.09;
        return (1, edge(math.exp(-d * d)));
      case ParticleSprite.spark:
        final across = math.exp(-math.pow(x / 0.16, 2).toDouble());
        final along = math.pow(math.max(0.0, 1 - y.abs()), 0.7).toDouble();
        return (1, across * along);
      case ParticleSprite.star:
        return (1, edge(_star(x, y, r, 4)));
      case ParticleSprite.star6:
        return (1, edge(_star(x, y, r, 6)));
      case ParticleSprite.flame:
        // Wide at the top (v = 0, y = -1), tapering down to a point, ragged.
        final t = (y + 1) / 2; // 0 at the base, 1 at the tip
        final width = 0.75 * math.pow(1 - t, 0.8).toDouble() + 0.02;
        final n = _fbm(x * 3 + 11, y * 5, seed, 3);
        final w = width * (0.75 + 0.5 * n);
        final inside = _smooth(w, w * 0.35, x.abs());
        final fade = _smooth(1, 0.7, t) * _smooth(-0.02, 0.08, t);
        return (1, inside * fade);
      case ParticleSprite.flare:
        final glow = math.exp(-r * r * 9);
        final streak =
            math.exp(-math.pow(y / 0.05, 2).toDouble()) *
            math.pow(math.max(0.0, 1 - x.abs()), 2).toDouble();
        return (1, edge(math.max(glow, streak * 0.8)));
      case ParticleSprite.smoke0:
      case ParticleSprite.smoke1:
      case ParticleSprite.smoke2:
      case ParticleSprite.smoke3:
        final n = _fbm(x * 2.2, y * 2.2, seed, 4);
        final body = _smooth(1, 0.15, r + (n - 0.5) * 0.55);
        // Lit a little from above (-y), darker beneath.
        final shade = 0.78 + 0.22 * (0.5 - y * 0.5) * (0.6 + 0.4 * n);
        return (shade, body * (0.55 + 0.45 * n));
      case ParticleSprite.dust:
        final n = _fbm(x * 3.5, y * 3.5, seed, 4);
        final body = _smooth(1, 0.1, r + (n - 0.5) * 0.7);
        return (0.9 + 0.1 * n, body * n * n * 1.2);
      case ParticleSprite.debris:
        // An irregular polygon: its radius wobbling with the angle.
        final angle = math.atan2(y, x);
        final reach =
            0.55 +
            0.18 * math.sin(angle * 3 + 1.3) +
            0.1 * math.sin(angle * 5 + 0.4);
        final shade = 0.7 + 0.3 * _fbm(x * 4, y * 4, seed, 2);
        return (shade, _smooth(reach, reach - 0.06, r));
      case ParticleSprite.square:
        final d = math.max(x.abs(), y.abs());
        return (1, _smooth(0.85, 0.7, d));
      case ParticleSprite.shockwave:
        final d = (r - 0.72) / 0.2;
        final inner = r < 0.72 ? math.exp(-d * d * 0.6) : math.exp(-d * d * 3);
        return (1, edge(inner));
    }
  }

  static double _star(double x, double y, double r, int points) {
    final angle = math.atan2(y, x);
    // How close the angle is to a ray.
    final ray = math.pow(math.cos(angle * points / 2).abs(), 24).toDouble();
    final rays = ray * math.pow(math.max(0.0, 1 - r), 1.4).toDouble();
    final core = math.exp(-r * r * 14);
    return math.min(1.0, rays + core);
  }

  /// GLSL's smoothstep from [edge0] to [edge1] (either way round): 0 at
  /// [edge0], 1 at [edge1], eased between.
  static double _smooth(double edge0, double edge1, double v) {
    final t = ((v - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Fractal value noise, 0..1, in [octaves].
  static double _fbm(double x, double y, int seed, int octaves) {
    var sum = 0.0, amplitude = 0.5, total = 0.0;
    var f = 1.0;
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
    return (a + (b - a) * u) + ((c + (d - c) * u) - (a + (b - a) * u)) * v;
  }

  static double _hash(int x, int y, int seed) {
    var h = (x * 374761393 + y * 668265263 + seed * 2147483647) & 0x7fffffff;
    h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff;
    return (h & 0xffff) / 0xffff;
  }
}
