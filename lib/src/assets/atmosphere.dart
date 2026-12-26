import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import 'environment_map_data.dart';

/// What an atmosphere like the Earth's does to sunlight, worked out once:
/// how much of it reaches a height from a direction ([transmittance]) and
/// how much light comes from scattering more than once ([scattered]). The
/// sky shader and [radianceInto] march through the air with these two
/// tables, so a sky drawn and the light taken from it agree.
///
/// The method is Sébastien Hillaire's ("A Scalable and Production Ready Sky
/// and Atmosphere Rendering Technique", 2020). Directions are the engine's:
/// +Y is down. Lengths are kilometres.
final class AtmosphereTables {
  AtmosphereTables._(this.haze, this._through, this._scattered);

  /// The tables of an atmosphere with [haze] times the Earth's usual dust
  /// and mist, made on another isolate.
  static Future<AtmosphereTables> build({double haze = 1}) =>
      compute(buildNow, haze);

  /// [build] on this isolate.
  static AtmosphereTables buildNow(double haze) {
    final tables = AtmosphereTables._(
      haze,
      Float32List(throughWidth * throughHeight * 4),
      Float32List(scatteredWidth * scatteredHeight * 4),
    );
    tables
      .._makeThrough()
      .._makeScattered();
    return tables;
  }

  /// How hazy: 1 is a clear day, 4 a hazy one.
  final double haze;

  /// The size of [transmittance].
  static const int throughWidth = 128, throughHeight = 32;

  /// The size of [scattered].
  static const int scatteredWidth = 32, scatteredHeight = 16;

  /// The planet's radius and the top of its air.
  static const double ground = 6360, top = 6460;

  // Per kilometre at the ground: what the air scatters, and the ozone takes.
  static const List<double> _rayleigh = [5.802e-3, 13.558e-3, 33.1e-3];
  static const List<double> _ozone = [0.650e-3, 1.881e-3, 0.085e-3];
  static const double _mie = 3.996e-3, _mieLost = 4.40e-3;
  static const double _albedo = 0.3;

  final Float32List _through, _scattered;

  /// Rows from the ground up, columns by direction: rgb the share of light
  /// that comes through from the edge of space.
  Float32List get transmittance => _through;

  /// Rows from the ground up, columns by how high the sun is: rgb the light
  /// scattered more than once, for a sun of 1.
  Float32List get scattered => _scattered;

  final Float64List _air = Float64List(7);

  /// The air at [height]: what it scatters ([_air] 0–2 by itself, 3 by
  /// dust) and what it takes away (4–6).
  void _airAt(double height) {
    final thin = math.exp(-math.max(height, 0) / 8);
    final dust = math.exp(-math.max(height, 0) / 1.2) * haze;
    final ozone = math.max(0.0, 1 - (height - 25).abs() / 15);
    _air[3] = _mie * dust;
    for (var c = 0; c < 3; c++) {
      _air[c] = _rayleigh[c] * thin;
      _air[4 + c] = _air[c] + (_mie + _mieLost) * dust + _ozone[c] * ozone;
    }
  }

  static double _toTop(double r, double mu) {
    final d = r * r * (mu * mu - 1) + top * top;
    return math.max(0, -r * mu + math.sqrt(math.max(d, 0)));
  }

  /// The way to the ground from radius [r] along cosine [mu] from up, or
  /// less than 0 for a way that misses it.
  static double _toGround(double r, double mu) {
    if (mu >= 0) return -1;
    final d = r * r * (mu * mu - 1) + ground * ground;
    return d < 0 ? -1 : math.max(0, -r * mu - math.sqrt(d));
  }

  static final double _rim = math.sqrt(top * top - ground * ground);

  void _makeThrough() {
    for (var row = 0; row < throughHeight; row++) {
      final rho = _rim * row / (throughHeight - 1);
      final r = math.sqrt(rho * rho + ground * ground);
      for (var col = 0; col < throughWidth; col++) {
        final near = top - r, far = rho + _rim;
        final d = near + (far - near) * col / (throughWidth - 1);
        final mu = d <= 0
            ? 1.0
            : ((_rim * _rim - rho * rho - d * d) / (2 * r * d)).clamp(
                -1.0,
                1.0,
              );
        final way = _toTop(r, mu);
        final sum = [0.0, 0.0, 0.0];
        const steps = 40;
        for (var i = 0; i < steps; i++) {
          final t = way * (i + 0.5) / steps;
          _airAt(math.sqrt(r * r + t * t + 2 * r * mu * t) - ground);
          for (var c = 0; c < 3; c++) {
            sum[c] += _air[4 + c] * way / steps;
          }
        }
        final o = (row * throughWidth + col) * 4;
        for (var c = 0; c < 3; c++) {
          _through[o + c] = math.exp(-sum[c]);
        }
        _through[o + 3] = 1;
      }
    }
  }

  /// The light (0–1 each) that reaches radius [r] from the edge of space
  /// along cosine [mu] from up, the planet not in its way.
  void _throughInto(double r, double mu, Float64List out) {
    final rho = math.sqrt(math.max(r * r - ground * ground, 0));
    final d = _toTop(r, mu);
    final near = top - r, far = rho + _rim;
    _read(
      _through,
      throughWidth,
      throughHeight,
      (d - near) / math.max(far - near, 1e-6),
      rho / _rim,
      out,
    );
  }

  /// Texel centres lie at 0 and 1.
  static void _read(
    Float32List table,
    int width,
    int height,
    double u,
    double v,
    Float64List out,
  ) {
    final x = u.clamp(0.0, 1.0) * (width - 1);
    final y = v.clamp(0.0, 1.0) * (height - 1);
    final x0 = math.min(x.floor(), width - 2);
    final y0 = math.min(y.floor(), height - 2);
    final fx = x - x0, fy = y - y0;
    final a = (y0 * width + x0) * 4, b = a + width * 4;
    for (var c = 0; c < 3; c++) {
      final up = table[a + c] * (1 - fx) + table[a + 4 + c] * fx;
      final down = table[b + c] * (1 - fx) + table[b + 4 + c] * fx;
      out[c] = up * (1 - fy) + down * fy;
    }
  }

  void _makeScattered() {
    const ways = 48, steps = 16;
    final light = Float64List(3);
    for (var row = 0; row < scatteredHeight; row++) {
      final r =
          ground +
          math.max(0.001, (top - ground) * row / (scatteredHeight - 1) * 0.999);
      for (var col = 0; col < scatteredWidth; col++) {
        final sun = 2.0 * col / (scatteredWidth - 1) - 1;
        final sunX = math.sqrt(math.max(0, 1 - sun * sun));
        final once = [0.0, 0.0, 0.0], again = [0.0, 0.0, 0.0];
        for (var k = 0; k < ways; k++) {
          // Evenly over the sphere (a Fibonacci spiral).
          final mu = 1 - 2 * (k + 0.5) / ways;
          final turn = k * 2.399963229728653;
          final dx = math.sqrt(1 - mu * mu) * math.cos(turn);
          final hit = _toGround(r, mu);
          final way = hit >= 0 ? hit : _toTop(r, mu);
          final left = [1.0, 1.0, 1.0];
          for (var i = 0; i < steps; i++) {
            final t = way * (i + 0.5) / steps, dt = way / steps;
            final at = math.sqrt(r * r + t * t + 2 * r * mu * t);
            _airAt(at - ground);
            // The sun's height seen from there.
            final there = (r * sun + t * (mu * sun + dx * sunX)) / at;
            final lit = _toGround(at, there) < 0;
            if (lit) _throughInto(at, there, light);
            for (var c = 0; c < 3; c++) {
              final lost = _air[4 + c];
              final gone = math.exp(-lost * dt);
              final scatter = _air[c] + _air[3];
              final share = (1 - gone) / math.max(lost, 1e-9) * left[c];
              if (lit) once[c] += scatter * light[c] * share / (4 * math.pi);
              again[c] += scatter * share;
              left[c] *= gone;
            }
          }
          if (hit >= 0) {
            final there = (r * sun + hit * (mu * sun + dx * sunX)) / ground;
            if (there > 0) {
              _throughInto(ground, there, light);
              for (var c = 0; c < 3; c++) {
                once[c] += left[c] * light[c] * there * _albedo / math.pi;
              }
            }
          }
        }
        final o = (row * scatteredWidth + col) * 4;
        for (var c = 0; c < 3; c++) {
          _scattered[o + c] =
              once[c] / ways / math.max(1 - again[c] / ways, 0.05);
        }
        _scattered[o + 3] = 1;
      }
    }
  }

  /// How much of the light of a sun or moon toward ([x], [y], [z]) (a unit
  /// direction, +Y down) reaches the ground: 1 for all of it, reddening as
  /// it sinks and none below the horizon.
  (double, double, double) sunlight(double x, double y, double z) {
    final up = -y;
    // Its disc goes behind the horizon a bit at a time.
    final share = ((up + 0.008) / 0.016).clamp(0.0, 1.0);
    if (share == 0) return (0, 0, 0);
    final out = Float64List(3);
    _throughInto(ground + 0.05, math.max(up, 0.0005), out);
    return (out[0] * share, out[1] * share, out[2] * share);
  }

  /// Writes the light coming from ([x], [y], [z]) (a unit direction, +Y
  /// down) to a point [height] km up, for a sun of 1 toward [sun], into
  /// [out] at [o]; [add] adds it instead.
  void radianceInto(
    double x,
    double y,
    double z,
    (double, double, double) sun,
    Float32List out, {
    int o = 0,
    double height = 0.05,
    double scale = 1,
    bool add = false,
  }) {
    final r = ground + math.max(height, 0.001);
    final mu = -y;
    final (sx, sy, sz) = sun;
    final sunMu = -sy;
    final facing = x * sx + y * sy + z * sz;
    final hit = _toGround(r, mu);
    final way = hit >= 0 ? hit : _toTop(r, mu);
    final air = 3 / (16 * math.pi) * (1 + facing * facing);
    final dust = _dustPhase(facing);
    if (!add) {
      out[o] = out[o + 1] = out[o + 2] = 0;
    }
    final left = Float64List(3)..fillRange(0, 3, 1);
    final light = _light, more = _more;
    const steps = marchSteps;
    var before = 0.0;
    for (var i = 0; i < steps; i++) {
      // Closer together near the eye.
      final s = (i + 1) / steps, end = way * s * s;
      final t = (before + end) / 2, dt = end - before;
      before = end;
      final at = math.sqrt(r * r + t * t + 2 * r * mu * t);
      _airAt(at - ground);
      final there = (r * sunMu + t * facing) / at;
      final lit = _toGround(at, there) < 0;
      if (lit) _throughInto(at, there, light);
      _read(
        _scattered,
        scatteredWidth,
        scatteredHeight,
        there * 0.5 + 0.5,
        (at - ground) / (top - ground),
        more,
      );
      for (var c = 0; c < 3; c++) {
        final lost = _air[4 + c];
        final gone = math.exp(-lost * dt);
        final share = (1 - gone) / math.max(lost, 1e-9) * left[c];
        final once = lit ? light[c] * (_air[c] * air + _air[3] * dust) : 0.0;
        out[o + c] += (once + more[c] * (_air[c] + _air[3])) * share * scale;
        left[c] *= gone;
      }
    }
  }

  final Float64List _light = Float64List(3), _more = Float64List(3);

  /// How many steps [radianceInto] and the sky shader take through the air.
  static const int marchSteps = 24;

  /// Dust throws most light on ahead (Cornette and Shanks, g = 0.8).
  static double _dustPhase(double facing) {
    const g = 0.8;
    const k = 3 / (8 * math.pi) * (1 - g * g) / (2 + g * g);
    return k *
        (1 + facing * facing) /
        math.pow(1 + g * g - 2 * g * facing, 1.5);
  }

  /// [table] (this atmosphere's [transmittance] or [scattered]) as half
  /// floats, to upload.
  static ByteData halfFloatsOf(Float32List table) {
    final out = Uint16List(table.length);
    for (var i = 0; i < table.length; i++) {
      out[i] = EnvironmentMapData.toHalf(table[i]);
    }
    return out.buffer.asByteData();
  }

  /// The surroundings under this sky, to light a scene with: a sun of
  /// [sunLight] toward [sun], a moon of [moonLight] toward [moon], clouds
  /// ([SkyLight.cloudCover]) over them, and ground of [SkyLight.ground] below.
  static Future<EnvironmentMapData> environment(
    AtmosphereTables tables,
    SkyLight light, {
    int size = 32,
  }) => compute(_environmentJob, (tables, light, size));

  /// [environment] on this isolate.
  static EnvironmentMapData environmentNow(
    AtmosphereTables tables,
    SkyLight light, {
    int size = 32,
  }) => _environmentJob((tables, light, size));

  static EnvironmentMapData _environmentJob(
    (AtmosphereTables, SkyLight, int) job,
  ) {
    final (tables, light, size) = job;
    return EnvironmentMapData.build(
      (x, y, z, out) => tables.skyInto(x, y, z, light, out),
      size: size,
    );
  }

  /// Writes what is seen toward ([x], [y], [z]) under [light] into [out]:
  /// the sky without the sun's disc, its clouds evenly spread, the ground
  /// below.
  void skyInto(double x, double y, double z, SkyLight light, Float32List out) {
    // Below the horizon: the ground, lit by what is above it.
    final below = y > 0;
    final (sunR, sunG, sunB) = light.sunLight;
    final (moonR, moonG, moonB) = light.moonLight;
    final px = x, pz = z;
    final py = below ? -math.max(y, 0.02) : math.min(y, -0.002);
    final n = 1 / math.sqrt(px * px + py * py + pz * pz);
    radianceInto(px * n, py * n, pz * n, light.sun, _sky);
    out
      ..[0] = _sky[0] * sunR
      ..[1] = _sky[1] * sunG
      ..[2] = _sky[2] * sunB;
    if (moonR + moonG + moonB > 0) {
      radianceInto(px * n, py * n, pz * n, light.moon, _sky);
      out
        ..[0] += _sky[0] * moonR
        ..[1] += _sky[1] * moonG
        ..[2] += _sky[2] * moonB;
    }
    final (nightR, nightG, nightB) = light.night;
    out
      ..[0] = out[0] * light.brightness + nightR
      ..[1] = out[1] * light.brightness + nightG
      ..[2] = out[2] * light.brightness + nightB;
    if (light.cloudCover > 0) {
      final cover = light.cloudCover * (1 - 0.35 * (1 - light.cloudCover));
      final (r, g, b) = light.cloudLight;
      out
        ..[0] += (r - out[0]) * cover
        ..[1] += (g - out[1]) * cover
        ..[2] += (b - out[2]) * cover;
    }
    if (below) {
      final (gr, gg, gb) = light.ground;
      final t = (y * 6).clamp(0.0, 1.0);
      out
        ..[0] += (gr - out[0]) * t
        ..[1] += (gg - out[1]) * t
        ..[2] += (gb - out[2]) * t;
    }
  }

  final Float32List _sky = Float32List(3);
}

/// What lights a sky ([AtmosphereTables.environment]): linear light all of
/// it, directions to the sun and moon (unit, +Y down).
typedef SkyLight = ({
  (double, double, double) sun,
  (double, double, double) sunLight,
  (double, double, double) moon,
  (double, double, double) moonLight,
  // How much brighter than it is the sky is drawn, and what glows in it
  // without a sun or moon.
  double brightness,
  (double, double, double) night,
  // The share of it clouds cover, and how bright they are from below.
  double cloudCover,
  (double, double, double) cloudLight,
  // What the ground gives back.
  (double, double, double) ground,
});
