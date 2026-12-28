import 'dart:math' as math;

import 'package:just_dart/just_dart.dart';

import '../assets/atmosphere.dart';
import 'instance_batch.dart' show InstanceBatch;
import 'lighting_3d.dart' show Environment;
import 'render_3d_scene.dart' show MeshInstance, Render3DScene;

/// The sky as the air makes it of the sun's and the moon's light: blue by
/// day, red round a low sun, dark with stars at night. In place of the
/// gradient sky ([Environment.zenith] and the rest) while on.
///
/// It draws only the sky. The light on the scene is still
/// [Render3DScene.sun] and [Environment.map]; [sunlight] and [skyLight]
/// say what this sky would make them. Needs an HDR device: the gradient is
/// drawn where there is none.
final class AtmosphereSettings {
  /// Whether it is drawn. Off by default.
  bool enabled = false;

  /// Toward the sun (+Y is down: straight up is 0, -1, 0).
  final Vector3 sun = Vector3(0.35, -0.85, 0.4)..normalize();

  /// The sun's light before it meets the air, linear.
  (double, double, double) sunLight = (4, 4, 4);

  /// How big the sun looks: its radius, radians (0.0047 is true to life).
  double sunSize = 0.012;

  /// Toward the moon.
  final Vector3 moon = Vector3(0, 1, 0);

  /// The moon's light before it meets the air: what it gives the night sky.
  (double, double, double) moonLight = (0.012, 0.014, 0.02);

  /// How bright its face looks.
  double moonGlow = 0.9;

  /// How big the moon looks: its radius, radians; 0 for none.
  double moonSize = 0.022;

  /// How hazy the air is: 1 a clear day, 5 a hazy one. A change is seen a
  /// moment later: the air is worked out again on another isolate.
  double haze = 1;

  /// How much brighter than true the sky is drawn, beside the light on the
  /// ground.
  double brightness = 1.6;

  /// What glows in the sky with neither sun nor moon.
  (double, double, double) night = (0.0011, 0.0015, 0.0028);

  /// How bright the stars are, 0 for none.
  double stars = 1;

  /// How the stars have turned.
  final Quaternion starTurn = Quaternion.identity();
}

/// A layer of clouds over the sky, with high wisps behind it, and their
/// shadows on the land. Over either sky, not over a skybox's own.
final class CloudSettings3D {
  /// The share of the sky they cover, 0 (none, the default) to 1.
  double cover = 0;

  /// The share high wisps cover.
  double wisps = 0;

  /// How thick they are: 1 white with grey undersides, 3 a storm's.
  double density = 1;

  /// Metres up (above world height 0) to their undersides.
  double height = 1500;

  /// How deep the layer is, metres.
  double depth = 700;

  /// Metres after which they repeat.
  double size = 14000;

  /// How soft their edges are, 0..1.
  double softness = 0.3;

  /// Where the wind has carried them, metres.
  double x = 0;

  /// Where the wind has carried them, metres.
  double z = 0;

  /// How dark their shadows on the land are, 0 for none.
  double shadows = 0.65;

  /// How finely they are drawn, 1..16 steps: a phone's five, a desktop's
  /// twelve.
  int steps = 12;
}

/// The wind: what sways ([MeshInstance.sway], [InstanceBatch.sway]) leans
/// with it.
final class WindSettings3D {
  /// The way it blows on the ground, times how strong it is: 0.2 a breeze,
  /// 1 a storm.
  double x = 0;

  /// The way it blows, along z.
  double z = 0;

  /// How much it comes and goes, 0..1.
  double gusts = 0.6;

  /// Seconds: what sways, falls and twinkles moves with this. Set it every
  /// frame.
  double time = 0;
}

/// Rain or snow falling round the camera.
final class PrecipitationSettings {
  /// How heavily it falls, 0 (none, the default) to 1.
  double amount = 0;

  /// Whether it is snow.
  bool snow = false;

  /// The most drops at once, at an [amount] of 1.
  int most = 9000;

  /// How far round the camera they fall, metres.
  double reach = 22;

  /// How bright they are beside the light round them.
  double brightness = 1;
}

/// What rain does on the surfaces it falls on, over whatever materials they
/// have: drops standing on what is smooth (a car's paint, glass, metal),
/// drops running down what is steep, rings on puddles and wet ground, and
/// splashes. A moving thing takes its drops along.
///
/// It shows where surfaces are wet ([Environment.wetness]). Drops run, hit
/// and splash while it rains ([PrecipitationSettings.amount], not for snow);
/// those that stand stay until it is dry. All of it moves with
/// [WindSettings3D.time].
final class SurfaceRainSettings {
  /// How many drops stand on what is smooth, 0 (none) to 1.
  double drops = 1;

  /// How many run down walls, windows and the sides of cars, 0 (none) to 1.
  double runs = 1;

  /// How much shows where drops hit: rings and splashes, 0 (none) to 1.
  double splashes = 1;

  /// How big it is all drawn, of its own size.
  double size = 1;

  /// How far from the camera it is drawn, metres: 0 for none of it. Past a
  /// few metres most drops are smaller than a pixel. A phone's 10.
  double reach = 25;
}

/// What this sky makes of the light: for the scene's sun and its
/// surroundings.
extension AtmosphereLight on AtmosphereSettings {
  /// What reaches the ground of a light of [light] toward ([toward]),
  /// through [air].
  (double, double, double) lightOf(
    AtmosphereTables air,
    Vector3 toward,
    (double, double, double) light,
  ) {
    final (r, g, b) = air.sunlight(toward.x, toward.y, toward.z);
    return (r * light.$1, g * light.$2, b * light.$3);
  }

  /// The surroundings this sky, under [clouds], over ground of [ground]
  /// (how much light it gives back), lights a scene with.
  SkyLight skyLight(
    AtmosphereTables air,
    CloudSettings3D clouds, {
    (double, double, double) ground = (0.2, 0.19, 0.17),
  }) {
    final direct = lightOf(air, sun, sunLight);
    final up = math.max(-sun.y, 0.0);
    // Clouds from below: the sun through them and the sky round them.
    final through = 0.16 / (0.6 + 0.4 * clouds.density);
    (double, double, double) lit(double Function(double sun, double sky) of) =>
        (
          of(direct.$1, night.$1 + sunLight.$1 * _skyShare(up)),
          of(direct.$2, night.$2 + sunLight.$2 * _skyShare(up)),
          of(direct.$3, night.$3 + sunLight.$3 * _skyShare(up)),
        );
    final open = 1 - 0.75 * clouds.cover;
    final (gr, gg, gb) = ground;
    final onGround = lit((s, k) => s * up * open / math.pi + k * brightness);
    return (
      sun: (sun.x, sun.y, sun.z),
      sunLight: sunLight,
      moon: (moon.x, moon.y, moon.z),
      moonLight: moonLight,
      brightness: brightness,
      night: night,
      cloudCover: clouds.cover,
      cloudLight: lit(
        (s, k) => s * through * (0.25 + up) + k * brightness * 0.8,
      ),
      ground: (onGround.$1 * gr, onGround.$2 * gg, onGround.$3 * gb),
    );
  }

  /// About how bright the whole sky is beside the sun's light, for a sun
  /// whose height's sine is [up].
  static double _skyShare(double up) => 0.012 + 0.05 * math.sqrt(up);
}
