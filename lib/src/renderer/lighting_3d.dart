import 'package:just_dart/just_dart.dart';

import '../assets/model_data.dart' show Light3DKind;
import 'gpu_environment_map.dart';

/// The sun: light travelling along [direction].
final class Directional3DLight {
  /// A white sun shining down and forward.
  Directional3DLight({Vector3? direction, this.color = const (1.0, 1.0, 1.0)})
    : direction = direction ?? (Vector3(0.3, 1, 0.5)..normalize());

  /// The way the light travels (+Y is down).
  final Vector3 direction;

  /// Linear colour.
  (double, double, double) color;

  /// Lux-ish multiplier.
  double intensity = 3.0;

  /// Whether it shines.
  bool enabled = true;
}

/// A point or spot light.
final class Punctual3DLight {
  /// A light of [kind] at [position].
  Punctual3DLight({
    required this.kind,
    Vector3? position,
    Vector3? direction,
    this.color = const (1.0, 1.0, 1.0),
    this.intensity = 10.0,
    this.range,
    this.innerConeAngle = 0.0,
    this.outerConeAngle = 0.7853981633974483,
  }) : position = position ?? Vector3.zero(),
       direction = direction ?? Vector3(0, 1, 0);

  /// Point or spot.
  Light3DKind kind;

  /// Where it is.
  final Vector3 position;

  /// Spot: the way it points (light travels).
  final Vector3 direction;

  /// Linear colour.
  (double, double, double) color;

  /// Candela-ish multiplier.
  double intensity;

  /// Where it stops, or null.
  double? range;

  /// Spot: full intensity inside.
  double innerConeAngle;

  /// Spot: dark outside.
  double outerConeAngle;
}

/// The sky and the light that doesn't come from lights.
final class Environment {
  /// Zenith, horizon and ground of the gradient sky (linear).
  (double, double, double) zenith = (0.25, 0.45, 0.85);

  /// Horizon colour.
  (double, double, double) horizon = (0.75, 0.85, 0.95);

  /// Below the horizon.
  (double, double, double) ground = (0.35, 0.32, 0.30);

  /// Ambient from above (hemisphere light).
  (double, double, double) ambientSky = (0.35, 0.40, 0.50);

  /// Ambient from below.
  (double, double, double) ambientGround = (0.15, 0.13, 0.12);

  /// Exposure before tonemapping.
  double exposure = 1.0;

  /// Whether the gradient sky is drawn; otherwise [clearColor].
  bool sky = true;

  /// Background when there is no sky (linear).
  (double, double, double) clearColor = (0.05, 0.05, 0.07);

  /// Fog colour (linear).
  (double, double, double) fogColor = (0.7, 0.75, 0.8);

  /// How thick fog is, per metre: 0 for none; 0.02 hides things a hundred
  /// metres off.
  double fogDensity = 0;

  /// Metres from the camera where fog begins.
  double fogStart = 0;

  /// What surrounds the scene, for its ambient light and reflections (and
  /// the [skybox]); null for the hemisphere light ([ambientSky],
  /// [ambientGround]).
  GpuEnvironmentMap? map;

  /// How strong [map]'s reflections are: 0 for none (its diffuse light
  /// still counts).
  double reflections = 1;

  /// Whether the sky shows [map] rather than the gradient.
  bool skybox = false;

  /// How blurred the skybox is: 0 sharp, 1 its blurriest level.
  double skyboxBlur = 0;
}
