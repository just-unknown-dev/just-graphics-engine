import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import '../assets/model_data.dart' show Light3DKind;
import 'gpu_environment_map.dart';
import 'world_settings.dart';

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

  /// Where it stops, metres; null (or 0) for nowhere. Of those that stop
  /// nowhere only the 8 brightest are used, and each lights every pixel:
  /// where there are many lights, give them a range.
  double? range;

  /// Spot: full intensity inside.
  double innerConeAngle;

  /// Spot: dark outside.
  double outerConeAngle;

  /// Whether things in its way cast shadows: a map drawn for a spot light,
  /// six for a point light, whenever something in its reach moves
  /// ([LightShadowSettings]). A light without a [range] casts them as far
  /// as it is bright.
  bool castShadows = false;

  /// Things nearer to it than this cast no shadow, metres: a lamp's own
  /// glass.
  double shadowNear = 0.15;

  /// Who it is from frame to frame, for whoever makes its lights anew each
  /// frame: its shadow maps are kept under this. Null: this object.
  Object? shadowKey;

  /// The sphere its reach fits in (a ranged light's), set each frame.
  @internal
  final Vector3 reachCentre = Vector3.zero();

  /// [reachCentre]'s radius, metres.
  @internal
  double reachRadius = 0;

  /// How much it matters to the frame: its brightness at the camera.
  @internal
  double weight = 0;

  /// How much of it is left as it gives way to brighter ones, 0..1.
  @internal
  double fade = 1;

  /// Where its shadow faces start in the light texture, or 0.
  @internal
  int shadowTexel = 0;

  /// How strong its shadows are, 0..1: they fade out before it loses its
  /// maps to a brighter light.
  @internal
  double shadowStrength = 0;
}

/// How many point and spot lights are drawn, and with what.
final class LightSettings3D {
  /// The most that light a frame: those in view that are brightest where
  /// the camera is. One about to give way to a brighter one fades out
  /// first. Up to 1,024; where the device can't read float textures, 8.
  int maxLights = 256;

  /// The most that light one spot (a cell of the view, `LightGrid`), up to
  /// 63: what bounds a pixel's cost where many overlap.
  int maxPerCell = 32;

  /// What a phone can afford: 64 lights, 12 on one spot.
  void phone() {
    maxLights = 64;
    maxPerCell = 12;
  }
}

/// The shadows of the point and spot lights that cast them
/// ([Punctual3DLight.castShadows]). Each face is a square of one shared
/// texture, kept until something in it moves: a street lamp over an empty
/// pavement costs nothing after its first frame.
final class LightShadowSettings {
  /// Whether they are drawn.
  bool enabled = true;

  /// The most lights with shadows at once, the brightest at the camera
  /// first. One about to lose its shadows fades them out first.
  int maxLights = 16;

  /// Squares in the texture: a spot light takes one, a point light six, so
  /// 48 are eight point lights' or sixteen spot lights' and more. Up to 64.
  /// The texture (4 bytes a texel, 50 MB as it is) is made once a light
  /// casts shadows.
  int faces = 48;

  /// Texels along each side of a face.
  int mapSize = 512;

  /// The most faces drawn again a frame, longest waiting first; a light's
  /// first ones, or one that has moved far, are drawn whatever the count.
  int facesPerFrame = 8;

  /// How dark they are: 0 none, 1 full.
  double strength = 1;

  /// Receivers are moved off their surface by this many texels, against
  /// self-shadowing.
  double normalOffsetTexels = 2;

  /// Depth bias, metres.
  double depthBias = 0.03;

  /// What a phone can afford: 4 lights, 12 faces of 256 texels, 2 a frame.
  void phone() {
    maxLights = 4;
    faces = 12;
    mapSize = 256;
    facesPerFrame = 2;
  }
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

  /// How fast fog thins going up, per metre: 0 for the same everywhere,
  /// 0.02 for a layer some fifty metres deep.
  double fogThinning = 0;

  /// The world height (+Y is down) fog is as thick as [fogDensity] at, when
  /// it thins upward.
  double fogBase = 0;

  /// How brightly the sun shows in fog looking toward it, 0 for not at all.
  double fogSun = 0;

  /// The sky as the air makes it, in place of the gradient. Off by default.
  final AtmosphereSettings atmosphere = AtmosphereSettings();

  /// Clouds over the sky, and their shadows. None by default.
  final CloudSettings3D clouds = CloudSettings3D();

  /// What leans what sways, drives the rain and moves with time.
  final WindSettings3D wind = WindSettings3D();

  /// Rain or snow round the camera. None by default.
  final PrecipitationSettings precipitation = PrecipitationSettings();

  /// How wet surfaces under the open sky are, 0..1: darker, and shining.
  double wetness = 0;

  /// The drops, trails and splashes on what is wet, close to the camera.
  final SurfaceRainSettings surfaceRain = SurfaceRainSettings();

  /// The share of level ground that stands under puddles, 0..1, where it is
  /// wet.
  double puddles = 0;

  /// How much of what glows only by night glows now, 0..1
  /// ([Material3DData.glowsAtNight]).
  double night = 1;

  /// What surrounds the scene, for its ambient light and reflections (and
  /// the [skybox]); null for the hemisphere light ([ambientSky],
  /// [ambientGround]).
  GpuEnvironmentMap? map;

  /// How bright [map] is beside how it was made: its diffuse light and its
  /// reflections.
  double mapBrightness = 1;

  /// How strong [map]'s reflections are: 0 for none (its diffuse light
  /// still counts).
  double reflections = 1;

  /// Whether the sky shows [map] rather than the gradient.
  bool skybox = false;

  /// How blurred the skybox is: 0 sharp, 1 its blurriest level.
  double skyboxBlur = 0;
}
