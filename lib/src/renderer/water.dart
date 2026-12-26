import 'dart:math' as math;

import 'package:just_dart/just_dart.dart';

/// One of the waves of a [WaterSurface].
final class WaterWave {
  /// A wave [length] metres from crest to crest and [height] metres from
  /// trough to crest, going toward [direction] (radians on the ground
  /// plane: 0 along +X, a quarter turn along +Z).
  const WaterWave({
    required this.length,
    required this.height,
    this.direction = 0,
    this.steepness = 0.6,
    this.start = 0,
  });

  /// Metres from crest to crest.
  final double length;

  /// Metres from trough to crest.
  final double height;

  /// The way it goes, radians.
  final double direction;

  /// How sharp its crests are: 0 round, 1 as sharp as they get.
  final double steepness;

  /// Where in its swing it starts, radians.
  final double start;

  /// How many of them the shader takes.
  static const int most = 8;

  /// The waves a wind of [strength] (0..1) toward [direction] raises: one
  /// of [length] metres and shorter ones across it.
  static List<WaterWave> ofWind({
    double strength = 0.4,
    double direction = 0,
    double length = 22,
    double choppiness = 0.6,
    int count = 6,
  }) {
    const turns = [0.0, 0.42, -0.55, 0.9, -1.05, 0.22, -0.3, 1.3];
    const lengths = [1.0, 0.63, 0.44, 0.31, 0.21, 0.145, 0.1, 0.07];
    const heights = [1.0, 0.55, 0.42, 0.28, 0.2, 0.13, 0.09, 0.06];
    final tall = length * 0.052 * strength.clamp(0.0, 1.0);
    return [
      for (var i = 0; i < math.min(count, most); i++)
        WaterWave(
          length: length * lengths[i],
          height: tall * heights[i],
          direction: direction + turns[i],
          steepness: choppiness,
          start: i * 2.4,
        ),
    ];
  }
}

/// A sheet of water: a sea to the horizon, or a rectangle (a lake, a pool).
/// Its waves are drawn by the GPU; [heightAt] works the same ones out, for
/// what floats on it.
final class WaterSurface {
  /// Water about [centre], its level at rest `centre.y`.
  WaterSurface({
    Vector3? centre,
    this.width = 0,
    this.depth = 0,
    this.turn = 0,
    List<WaterWave>? waves,
  }) : centre = centre ?? Vector3.zero(),
       waves = waves ?? WaterWave.ofWind();

  /// Its middle; y is its level at rest (+Y is down).
  final Vector3 centre;

  /// Its size, metres; 0 for a sea without end.
  double width;

  /// Its size along its own z, metres.
  double depth;

  /// How it is turned about the vertical, radians.
  double turn;

  /// Its waves, the first [WaterWave.most] of them.
  List<WaterWave> waves;

  /// Seconds: its waves move with this.
  double time = 0;

  /// How fast time goes for its waves.
  double speed = 1;

  /// Its own colour, linear: what light scattered in it comes back as.
  (double, double, double) color = (0.010, 0.055, 0.065);

  /// How many metres you see into it.
  double clarity = 5;

  /// The foam's colour.
  (double, double, double) foamColor = (0.85, 0.9, 0.92);

  /// How much foam there is, 0..1.
  double foam = 0.8;

  /// How deep the water is where the shore's foam ends, metres.
  double shore = 0.5;

  /// How strong its ripples are, 0..1.
  double ripples = 0.45;

  /// How far its ripples go before they repeat, metres.
  double rippleSize = 9;

  /// How rough its mirror is, 0..1.
  double roughness = 0.08;

  /// Whether it is drawn.
  bool visible = true;

  /// How far the world's origin has been moved in all: its waves stay where
  /// they are in the world.
  final Vector3 origin = Vector3.zero();

  /// The world's origin moved by [by].
  void shiftOrigin(Vector3 by) {
    centre.sub(by);
    origin.add(by);
  }

  /// Whether ([x], [z]) lies in it.
  bool covers(double x, double z) {
    if (width <= 0 || depth <= 0) return true;
    final c = math.cos(turn), s = math.sin(turn);
    final dx = x - centre.x, dz = z - centre.z;
    return (dx * c + dz * s).abs() <= width / 2 &&
        (-dx * s + dz * c).abs() <= depth / 2;
  }

  /// How far wave [i] moves its crests sideways: sharp ones lean, all of
  /// them together never past themselves.
  double leanOf(int i) {
    final wave = waves[i];
    final k = 2 * math.pi / math.max(wave.length, 0.01);
    final count = math.min(waves.length, WaterWave.most);
    return math.min(
      wave.steepness.clamp(0.0, 1.0) / (k * count),
      wave.height * 1.2,
    );
  }

  /// Where in its swing wave [i] is now, radians: long waves go faster.
  double phaseOf(int i) {
    final wave = waves[i];
    final k = 2 * math.pi / math.max(wave.length, 0.01);
    final along =
        math.cos(wave.direction) * origin.x +
        math.sin(wave.direction) * origin.z;
    return (math.sqrt(9.81 * k) * time * speed + wave.start - along * k) %
        (2 * math.pi);
  }

  /// The height (world y, +Y down) of its surface at ([x], [z]) now.
  /// Whether the water reaches there is [covers]' to say.
  double heightAt(double x, double z) => _at(x, z, null);

  /// [heightAt], and the way off the surface there into [normal].
  double surfaceAt(double x, double z, Vector3 normal) => _at(x, z, normal);

  double _at(double x, double z, Vector3? normal) {
    // The still point that is over (x, z) now: a point goes sideways too.
    var px = x, pz = z;
    final count = math.min(waves.length, WaterWave.most);
    var up = 0.0, slopeX = 0.0, slopeZ = 0.0, bunch = 1.0;
    for (var pass = 0; pass < 4; pass++) {
      var sideX = 0.0, sideZ = 0.0;
      up = slopeX = slopeZ = 0;
      bunch = 1;
      for (var i = 0; i < count; i++) {
        final wave = waves[i];
        final k = 2 * math.pi / math.max(wave.length, 0.01);
        final dx = math.cos(wave.direction), dz = math.sin(wave.direction);
        final a = (dx * px + dz * pz) * k - phaseOf(i);
        final s = math.sin(a), c = math.cos(a), lean = leanOf(i);
        up += wave.height / 2 * s;
        sideX += dx * lean * c;
        sideZ += dz * lean * c;
        slopeX += dx * wave.height / 2 * k * c;
        slopeZ += dz * wave.height / 2 * k * c;
        bunch -= lean * k * s;
      }
      if (pass == 3) break;
      px = x - sideX;
      pz = z - sideZ;
    }
    if (normal != null) {
      final b = math.max(bunch, 0.35);
      normal
        ..setValues(-slopeX / b, -1, -slopeZ / b)
        ..normalize();
    }
    return centre.y - up;
  }
}
