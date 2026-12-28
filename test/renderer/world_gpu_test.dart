@Tags(['gpu'])
library;

// The outdoors on a real GPU: the sky as the air makes it, clouds and their
// shadows, fog that thins, wet ground and what stays dry, rain, water and
// what sways in the wind.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

import 'light_scenes.dart';
import 'look_out.dart' if (dart.library.js_interop) 'look_out_web.dart';

void main() {
  final skip = gpuUnavailableReason();
  late GpuDevice device;
  late Renderer3D renderer;
  late GpuModel block;

  setUpAll(() async {
    if (skip != null) return;
    device = createGpuDevice()!;
    renderer = await Renderer3D.create(device);
    await renderer.prepareWorld();
    block = await renderer.uploader.upload(
      await loadModelData(unitBoxGlb(), name: 'block'),
    );
  });

  setUp(() {
    if (skip != null) return;
    renderer.shadows.enabled = false;
  });

  Future<RgbaPixels> draw(
    Render3DScene scene,
    Render3DView view, {
    int frames = 1,
    void Function(int frame)? move,
  }) async {
    final surface = device.createSurface(view.width, view.height);
    for (var i = 0; i < frames; i++) {
      move?.call(i);
      expect(await renderer.render(scene, view, surface), isTrue);
    }
    return readPixels(surface.image!);
  }

  Vector3 toward(double height, [double turn = math.pi / 2]) => Vector3(
    math.cos(height) * math.cos(turn),
    -math.sin(height),
    math.cos(height) * math.sin(turn),
  );

  /// A sun [height] radians up, lighting the sky and the scene.
  Render3DScene outdoors(double height, {double turn = math.pi / 2}) {
    final scene = Render3DScene();
    final env = scene.environment;
    final air = env.atmosphere..enabled = true;
    air.sun.setFrom(toward(height, turn));
    final (r, g, b) = air.lightOf(renderer.air!, air.sun, air.sunLight);
    scene.sun
      ..direction.setFrom(-air.sun)
      ..intensity = 1
      ..color = (r, g, b);
    env
      ..map = GpuEnvironmentMap.upload(
        device,
        AtmosphereTables.environmentNow(
          renderer.air!,
          air.skyLight(renderer.air!, env.clouds),
          size: 16,
        ),
      )
      ..exposure = 0.6;
    return scene;
  }

  Render3DView look(
    Vector3 way, {
    Vector3? from,
    double far = 500,
    int width = 256,
    int height = 160,
  }) {
    final eye = from ?? Vector3(0, -2, 0);
    return viewOf(eye, eye + way, width: width, height: height, far: far);
  }

  List<int> at(RgbaPixels p, Render3DView view, Vector3 world) {
    final (x, y) = inPicture(view, world);
    return p.atFraction(x, y);
  }

  test(
    'the air is blue by day, red at sunset, dark with stars at night',
    () async {
      final ahead = look(Vector3(0, -0.35, 1));
      final day = await draw(outdoors(0.9, turn: -1.2), ahead);
      keep('sky_day', day);
      final high = day.atFraction(0.5, 0.08), low = day.atFraction(0.5, 0.75);
      expect(high[2], greaterThan(high[0] + 40));
      expect(low[0], greaterThan(high[0]), reason: 'paler by the horizon');

      final set = await draw(outdoors(0.03), ahead);
      keep('sky_sunset', set);
      final glow = set.atFraction(0.62, 0.78),
          above = set.atFraction(0.5, 0.05);
      expect(glow[0], greaterThan(glow[2] + 30));
      expect(above[2], greaterThan(above[0]));

      final night = outdoors(-0.5)..environment.exposure = 4;
      night.environment.atmosphere.moon.setFrom(toward(0.45, 1.4));
      final stars = await draw(
        night,
        look(Vector3(0, -0.6, 1), width: 512, height: 320),
      );
      keep('sky_night', stars);
      var bright = 0, dark = 0;
      for (var y = 0; y < 160; y++) {
        for (var x = 0; x < 512; x++) {
          final v = stars.at(x, y)[1];
          if (v > 140) bright++;
          if (v < 110) dark++;
        }
      }
      expect(bright, greaterThan(40));
      expect(dark, greaterThan(50000));
    },
    skip: skip,
  );

  test('the sky drawn is the one worked out on the CPU', () async {
    final scene = outdoors(0.5, turn: 0.4);
    final env = scene.environment;
    env.atmosphere
      ..sunSize = 0.0001
      ..stars = 0
      ..moonSize = 0
      ..night = (0, 0, 0);
    env.exposure = 1;
    // aces and sRGB undone would lose bits: compare what they give.
    double shown(double v) {
      final t = (v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14);
      return t <= 0.0031308
          ? t * 12.92 * 255
          : (1.055 * math.pow(t, 1 / 2.4) - 0.055) * 255;
    }

    final out = Float32List(3);
    for (final way in [
      Vector3(0, -0.3, 1),
      Vector3(1, -0.8, 0.2),
      Vector3(-1, -0.1, -0.4),
    ]) {
      final view = look(way, width: 64, height: 64);
      final p = await draw(scene, view);
      final n = way.normalized();
      final air = env.atmosphere;
      renderer.air!.radianceInto(n.x, n.y, n.z, (
        air.sun.x,
        air.sun.y,
        air.sun.z,
      ), out);
      for (var c = 0; c < 3; c++) {
        expect(
          p.at(32, 32)[c],
          closeTo(shown(out[c] * 4 * air.brightness), 5),
          reason: '$way channel $c',
        );
      }
    }
  }, skip: skip);

  test(
    'clouds cover as much of the sky as asked, and shade the land',
    () async {
      final scene = outdoors(0.9, turn: -1.2)
        ..addModel(block, box(Vector3(0, 0.5, 0), Vector3(6000, 1, 6000)));
      final env = scene.environment;
      final up = look(Vector3(0, -0.5, 1), width: 512, height: 320);
      final down = look(
        Vector3(0, 1, 0.02),
        from: Vector3(0, -2500, 0),
      far: 6000,
        width: 128,
        height: 128,
      );
      final open = await draw(scene, up);
      var seen = 0;
      for (final cover in [0.35, 0.7]) {
        env.clouds.cover = cover;
        final p = await draw(scene, up);
        keep('clouds_$cover', p);
        var changed = 0;
        for (var y = 0; y < 150; y += 2) {
          for (var x = 0; x < 512; x += 2) {
            if ((p.at(x, y)[0] - open.at(x, y)[0]).abs() > 12) changed++;
          }
        }
        expect(changed, greaterThan(seen + 1500));
        seen = changed;
      }
      env.clouds
      ..cover = 0.5
      ..shadows = 0.9;
      final land = await draw(scene, down);
      keep('cloud_shadows', land);
      var least = 255, most = 0;
      for (var i = 8; i < 120; i++) {
        least = math.min(least, land.at(i, 64)[0]);
        most = math.max(most, land.at(i, 64)[0]);
      }
      expect(most - least, greaterThan(25));
    },
    skip: skip,
  );

  test('clouds that cover the sky are not one flat grey underneath', () async {
    final scene = outdoors(0.8, turn: -1.2);
    final clouds = scene.environment.clouds;
    final view = look(Vector3(0, -0.6, 1), width: 384, height: 216);
    for (final (density, steps) in [(1.6, 12), (1.6, 5), (2.6, 12)]) {
      clouds
        ..cover = 0.95
        ..density = density
        ..steps = steps;
      final p = await draw(scene, view);
      keep('overcast_${density}_$steps', p);
      // Squares of 12 pixels, over the haze: what is finer isn't its shape.
      final light = <double>[];
      var red = 0.0, blue = 0.0;
      for (var y = 0; y < 120; y += 12) {
        for (var x = 0; x < 384; x += 12) {
          var sum = 0.0;
          for (var j = 0; j < 12; j += 2) {
            for (var i = 0; i < 12; i += 2) {
              final c = p.at(x + i, y + j);
              sum += c[1];
              red += c[0];
              blue += c[2];
            }
          }
          light.add(sum / 36);
        }
      }
      light.sort();
      final dark = light[light.length ~/ 10];
      final bright = light[light.length * 9 ~/ 10];
      expect(bright / dark, greaterThan(1.2), reason: '$density, $steps steps');
      expect(blue, greaterThan(red), reason: 'the light under them is cool');
    }
  }, skip: skip);

  test('fog lies low where it thins upward', () async {
    final scene = outdoors(0.6, turn: 2.6)
      ..addModel(block, box(Vector3(0, 0.5, 60), Vector3(300, 1, 300)))
      ..addModel(block, box(Vector3(0, -30, 80), Vector3(12, 60, 4)));
    scene.environment
      ..fogDensity = 0.03
      ..fogColor = (0.5, 0.55, 0.6);
    final view = look(Vector3(0, -0.28, 1));
    final even = await draw(scene, view);
    scene.environment.fogThinning = 0.12;
    final low = await draw(scene, view);
    keep('fog_even', even);
    keep('fog_low', low);
    final top = Vector3(0, -48, 78), foot = Vector3(0, -2, 78);
    expect(
      (at(low, view, top)[0] - at(even, view, top)[0]).abs(),
      greaterThan(25),
    );
    expect(at(low, view, foot)[0], closeTo(at(even, view, foot)[0], 40));
  }, skip: skip);

  Render3DScene porch() {
    final scene = outdoors(0.7, turn: 2.2);
    final (r, g, b) = (0.35, 0.35, 0.35);
    final ground = renderer.uploader.material(
      Material3DData(baseColor: (r, g, b, 1), metallic: 0, roughness: 0.9),
    );
    for (final (at, size) in [
      (Vector3(0, 0.5, 8), Vector3(40, 1, 40)),
      (Vector3(-3, -3, 8), Vector3(5, 0.2, 6)),
      (Vector3(-5.4, -1.5, 8), Vector3(0.2, 3, 6)),
    ]) {
      for (final i in scene.addModel(block, box(at, size))) {
        i.material = ground;
      }
    }
    return scene;
  }

  test('rain wets the ground, not what is under a roof', () async {
    final scene = porch();
    final view = look(Vector3(0, 0.45, 1), from: Vector3(0, -2.6, 1.5));
    final dry = await draw(scene, view);
    scene.environment.wetness = 1;
    final wet = await draw(scene, view);
    keep('ground_dry', dry);
    keep('ground_wet', wet);
    final open = Vector3(2, 0, 5.2), under = Vector3(-3, 0, 7);
    expect(at(wet, view, open)[0], lessThan(at(dry, view, open)[0] - 12));
    expect(at(wet, view, under)[0], closeTo(at(dry, view, under)[0], 4));
    scene.environment.puddles = 0.5;
    final pools = await draw(scene, view);
    keep('ground_puddles', pools);
    var changed = 0;
    for (var y = 40; y < 160; y++) {
      for (var x = 120; x < 256; x++) {
        if ((pools.at(x, y)[2] - wet.at(x, y)[2]).abs() > 10) changed++;
      }
    }
    expect(changed, inInclusiveRange(400, 12000));
  }, skip: skip);

  test('rain and snow fall, and not through a roof', () async {
    final scene = porch();
    final env = scene.environment;
    env
      ..wetness = 1
      ..puddles = 0.4
      ..wind.x = 0.3;
    // From under the roof, and from the open.
    final inside = look(Vector3(-1, -0.4, 0.1), from: Vector3(-1.5, -1.5, 8));
    final outside = look(Vector3(0, 0, 1), from: Vector3(3, -1.6, 2));
    void run(int frame) => env.wind.time += 1 / 60;
    final insideDry = await draw(scene, inside, frames: 2, move: run);
    final outsideDry = await draw(scene, outside, frames: 2, move: run);
    int differs(RgbaPixels a, RgbaPixels b, {double across = 1}) {
      var n = 0;
      for (var y = 0; y < a.height; y++) {
        for (var x = 0; x < a.width * across; x++) {
          if ((a.at(x, y)[1] - b.at(x, y)[1]).abs() > 5) n++;
        }
      }
      return n;
    }

    env.precipitation.amount = 1;
    final rain = await draw(scene, outside, frames: 3, move: run);
    keep('rain', rain);
    expect(renderer.stats.particles, 9000);
    expect(differs(rain, outsideDry), greaterThan(300));
    final sheltered = await draw(scene, inside, frames: 3, move: run);
    keep('rain_sheltered', sheltered);
    // The roof and wall fill the left of it.
    expect(differs(sheltered, insideDry, across: 0.75), lessThan(25));
    env.precipitation.snow = true;
    final snow = await draw(scene, outside, frames: 3, move: run);
    keep('snow', snow);
    expect(differs(snow, outsideDry), greaterThan(400));
  }, skip: skip);

  test('a raindrop near the eye is no long line', () async {
    // In still air streaks fall straight down the picture.
    final scene = outdoors(0.5, turn: -1.2);
    final env = scene.environment;
    final view = look(Vector3(0, 0, 1), from: Vector3(0, -20, 0));
    void run(int frame) => env.wind.time += 0.23;
    final dry = await draw(scene, view);
    env.precipitation.amount = 1;
    var longest = 0, wet = 0;
    for (var shot = 0; shot < 8; shot++) {
      final rain = await draw(scene, view, move: run);
      if (shot == 0) keep('rain_near', rain);
      for (var x = 0; x < rain.width; x++) {
        for (var y = 0, long = 0; y < rain.height; y++) {
          final seen = (rain.at(x, y)[0] - dry.at(x, y)[0]).abs() > 12;
          long = seen ? long + 1 : 0;
          if (seen) wet++;
          longest = math.max(longest, long);
        }
      }
    }
    expect(longest, lessThan(view.height / 5));
    expect(wet, greaterThan(500), reason: 'it still rains');
  }, skip: skip);

  /// How many pixels of [a] and [b] differ by more than [by].
  int differ(RgbaPixels a, RgbaPixels b, {int by = 6}) {
    var n = 0;
    for (var y = 0; y < a.height; y++) {
      for (var x = 0; x < a.width; x++) {
        final p = a.at(x, y), q = b.at(x, y);
        if ((p[0] - q[0]).abs() > by || (p[2] - q[2]).abs() > by) n++;
      }
    }
    return n;
  }

  /// A wall of [roughness] at [x], two metres before the eye, in the rain.
  Render3DScene wall(double roughness, {double x = 0}) {
    final scene = outdoors(0.5, turn: -1.2);
    final paint = renderer.uploader.material(
      Material3DData(
        baseColor: (0.12, 0.2, 0.4, 1),
        metallic: 0,
        roughness: roughness,
      ),
    );
    for (final i in scene.addModel(
      block,
      box(Vector3(x, -1.5, 3), Vector3(3, 3, 1)),
    )) {
      i.material = paint;
    }
    scene.environment
      ..wetness = 1
      ..precipitation.amount = 1
      ..precipitation.most = 0
      ..wind.time = 9;
    return scene;
  }

  test('drops stand on what is smooth and run down any wall', () async {
    final view = look(Vector3(0, 0, 1), from: Vector3(0, -1.5, 0.9));
    for (final (name, roughness) in [('smooth', 0.2), ('rough', 0.95)]) {
      final scene = wall(roughness);
      final rain = scene.environment.surfaceRain;
      final wet = await draw(scene, view);
      rain.reach = 0;
      final plain = await draw(scene, view);
      keep('drops_$name', wet);
      keep('drops_${name}_none', plain);
      expect(differ(wet, plain), greaterThan(700), reason: name);
      rain
        ..reach = 25
        ..runs = 0;
      final standing = await draw(scene, view);
      expect(
        differ(standing, plain),
        name == 'smooth' ? greaterThan(250) : lessThan(20),
        reason: 'drops stand on what is smooth alone ($name)',
      );
      rain
        ..runs = 1
        ..drops = 0;
      final running = await draw(scene, view);
      expect(differ(running, plain), greaterThan(300), reason: name);
      // They run while it rains, and there are none on what is dry.
      scene.environment.precipitation.amount = 0;
      expect(differ(await draw(scene, view), plain), lessThan(20));
      rain.drops = 1;
      scene.environment.wetness = 0;
      final dry = await draw(scene, view);
      rain.reach = 0;
      expect(differ(await draw(scene, view), dry), 0);
    }
  }, skip: skip);

  test('what moves takes its drops along', () async {
    Future<RgbaPixels> at(double x, {double reach = 25}) {
      final scene = wall(0.2, x: x);
      scene.environment
        ..sky = false
        ..surfaceRain.reach = reach;
      return draw(scene, look(Vector3(0, 0, 1), from: Vector3(x, -1.5, 0.9)));
    }

    final here = await at(0), there = await at(7.37);
    expect(differ(here, await at(0, reach: 0)), greaterThan(700));
    expect(differ(here, there, by: 12), lessThan(120));
  }, skip: skip);

  test('rain splashes on what lies open, and rings its puddles', () async {
    final scene = porch();
    final env = scene.environment
      ..wetness = 1
      ..puddles = 0.6;
    final open = look(Vector3(0, 0.75, 1), from: Vector3(3, -1.6, 3));
    void run(int frame) => env.wind.time += 1 / 60;
    env.surfaceRain
      ..drops = 0
      ..runs = 0;
    env.precipitation.amount = 1;
    env.precipitation.brightness = 0;
    final rings = await draw(scene, open, frames: 3, move: run);
    keep('splash_rings', rings);
    expect(renderer.stats.splashes, 5400);
    env.surfaceRain.splashes = 0;
    final still = await draw(scene, open);
    expect(renderer.stats.splashes, 0);
    expect(differ(rings, still), greaterThan(300));
    env.surfaceRain.splashes = 1;
    env.precipitation.snow = true;
    await draw(scene, open);
    expect(renderer.stats.splashes, 0);
  }, skip: skip);

  test('rain splashes on ground that casts no shadow', () async {
    final scene = porch();
    for (final i in scene.instances) {
      if (i.bounds.max.x - i.bounds.min.x > 30) i.castShadows = false;
    }
    final env = scene.environment..wetness = 1;
    env.precipitation.amount = 1;
    final open = look(Vector3(0, 0.75, 1), from: Vector3(3, -1.6, 3));
    // The same rain falls in both; only one of them hits anything.
    Future<RgbaPixels> hit(double splashes) {
      env.surfaceRain.splashes = splashes;
      return draw(scene, open);
    }

    final with_ = await hit(1);
    keep('splash_ground', with_);
    env.surfaceRain.reach = 0;
    final without = await hit(0);
    expect(differ(with_, without, by: 20), greaterThan(60));
  }, skip: skip);

  test('what drives past leaves no dry patch in the rain', () async {
    final scene = porch();
    final env = scene.environment..wetness = 1;
    env.surfaceRain.reach = 0;
    final view = look(Vector3(0, 0.45, 1), from: Vector3(2, -2.6, 1.5));
    final spot = Vector3(2, 0, 6);
    final wet = at(await draw(scene, view), view, spot)[0];
    // A roof over it, on the move whenever the map of what lies under
    // something is drawn; then gone.
    final van = scene.addModel(
      block,
      box(Vector3(2, -2, 6), Vector3(3, 0.2, 3)),
    );
    await draw(
      scene,
      view,
      frames: 130,
      move: (i) {
        for (final part in van) {
          part.setWorld(
            box(Vector3(2 + 0.02 * (i % 20), -2, 6), Vector3(3, 0.2, 3)),
          );
        }
      },
    );
    for (final part in van) {
      part.setWorld(box(Vector3(40, -2, 6), Vector3(3, 0.2, 3)));
    }
    expect(at(await draw(scene, view), view, spot)[0], closeTo(wet, 3));
  }, skip: skip);

  test('water mirrors the sky, shows its bed where it is shallow', () async {
    final scene = outdoors(0.6, turn: 1.1);
    // A beach: ground sloping under the water to the right.
    scene.addModel(
      block,
      Matrix4.translationValues(0, 1.0, 14)
        ..rotateZ(0.16)
        ..multiply(Matrix4.diagonal3Values(60, 0.4, 60)),
    );
    final water = WaterSurface(centre: Vector3(0, 0.6, 0))
      ..waves = WaterWave.ofWind(strength: 0.25, length: 9);
    final view = look(
      Vector3(0.1, 0.3, 1),
      from: Vector3(0, -3.2, 0),
      width: 384,
      height: 240,
    );
    final bare = await draw(scene, view);
    scene.waters.add(water);
    final sea = await draw(scene, view, frames: 3, move: (i) => water.time = 4);
    keep('water', sea);
    final deep = sea.atFraction(0.85, 0.7), land = sea.atFraction(0.1, 0.75);
    expect(land[0], closeTo(bare.atFraction(0.1, 0.75)[0], 4));
    expect(deep[2], greaterThan(deep[0] + 5));

    // A pool: only inside its edges.
    water
      ..width = 6
      ..depth = 4
      ..turn = 0.4
      ..centre.setValues(4, -0.5, 9)
      ..waves = const [];
    final pool = await draw(scene, view, frames: 3);
    keep('water_pool', pool);
    expect(
      at(pool, view, Vector3(4, -0.5, 9))[0],
      isNot(closeTo(at(bare, view, Vector3(4, -0.5, 9))[0], 6)),
    );
    expect(
      at(pool, view, Vector3(-1, -0.5, 9))[0],
      closeTo(at(bare, view, Vector3(-1, -0.5, 9))[0], 3),
    );

    // From inside: the far things go into its colour.
    water
      ..width = 0
      ..centre.setValues(0, -6, 0)
      ..waves = WaterWave.ofWind(strength: 0.2, length: 9);
    final under = await draw(scene, view, frames: 3);
    keep('water_under', under);
    final far = under.atFraction(0.5, 0.35);
    expect(far[2], greaterThan(far[0]));
    final sky = await draw(
      scene,
      look(Vector3(0, -1, 0.25), from: Vector3(0, -3.2, 0)),
      frames: 3,
    );
    keep('water_window', sky);
    expect(
      sky.atFraction(0.5, 0.5)[2],
      greaterThan(far[2] + 20),
      reason: 'the sky through the surface',
    );
  }, skip: skip);

  test('waves are where the CPU says they are', () async {
    final scene = outdoors(0.8, turn: -0.6);
    final water = WaterSurface(centre: Vector3(0, 0, 0))
      ..waves = const [
        WaterWave(length: 12, height: 1.6, direction: 0.3),
        WaterWave(length: 5, height: 0.5, direction: 1.9),
      ]
      ..foam = 0
      ..ripples = 0;
    scene.waters.add(water);
    // Red balls on the surface: half of each shows above it.
    final red = renderer.uploader.material(
      const Material3DData(baseColor: (1, 0, 0, 1), unlit: true),
    );
    final view = look(
      Vector3(0, 0.55, 1),
      from: Vector3(0, -6, -8),
      width: 384,
      height: 240,
    );
    for (final time in [0.0, 1.3, 2.9]) {
      water.time = time;
      scene.instances.clear();
      final spots = [
        for (var i = 0; i < 5; i++) Vector3(i * 2.4 - 4.8, 0, 2.0 + i % 2 * 3),
      ];
      for (final spot in spots) {
        spot.y = water.heightAt(spot.x, spot.z);
        for (final (dy, shown) in [(-0.12, true), (0.12, false)]) {
          scene.instances.clear();
          for (final i in scene.addModel(
            block,
            box(spot + Vector3(0, dy, 0), Vector3(0.5, 0.06, 0.5)),
          )) {
            i.material = red;
          }
          final p = await draw(scene, view);
          final (x, y) = inPicture(view, spot + Vector3(0, dy, 0));
          final c = p.atFraction(x, y);
          expect(c[0] > c[2] + 60, shown, reason: 'at $spot, $time s, $dy: $c');
        }
      }
    }
  }, skip: skip);

  test('what sways leans with the wind, foot still, shadow too', () async {
    final scene = night();
    scene.environment
      ..ambientSky = (0.8, 0.8, 0.8)
      ..ambientGround = (0.8, 0.8, 0.8)
      ..clearColor = (0, 0, 0)
      ..sky = false;
    // Its origin at its foot.
    final post = MeshBuilder();
    for (var i = 0; i < 16; i++) {
      post.box(-0.15, -(i + 1) / 4, -0.15, 0.15, -i / 4, 0.15);
    }
    final part = MeshInstance(
      renderer.uploader.uploadPrimitive(post.build().toPrimitive()),
      renderer.uploader.material(const Material3DData(metallic: 0)),
      Matrix4.translationValues(0, 0, 7),
    );
    scene.instances.add(part);
    final view = look(Vector3(0, 0, 1), from: Vector3(0, -2, 0), height: 256);
    double middle(RgbaPixels p, double height) {
      final (_, y) = inPicture(view, Vector3(0, -height, 7));
      final row = (y * p.height).round();
      var sum = 0.0, n = 0;
      for (var x = 0; x < p.width; x++) {
        if (p.at(x, row)[0] > 90) {
          sum += x;
          n++;
        }
      }
      return n == 0 ? double.nan : sum / n;
    }

    final still = await draw(scene, view);
    scene.environment.wind
      ..x = 0.9
      ..gusts = 0
      ..time = 1;
    final calm = await draw(scene, view);
    expect(middle(calm, 3.5), closeTo(middle(still, 3.5), 0.6));
    part.sway = 0.35;
    final blown = await draw(scene, view);
    keep('sway', blown);
    expect(middle(blown, 3.2), greaterThan(middle(still, 3.2) + 12));
    expect(middle(blown, 0.15), closeTo(middle(still, 0.15), 1.5));
    // The same as a batch.
    final batch = InstanceBatch(part.primitive, part.material)
      ..setInstances([part.world])
      ..sway = 0.35;
    scene
      ..instances.clear()
      ..batches.add(batch);
    final batched = await draw(scene, view);
    expect(middle(batched, 3.2), closeTo(middle(blown, 3.2), 0.6));
  }, skip: skip);

  test('what glows by night does as the scene says', () async {
    final scene = night();
    final lamp = renderer.uploader.material(
      const Material3DData(
        baseColor: (0, 0, 0, 1),
        metallic: 0,
        emissive: (1, 0.8, 0.5),
        glowsAtNight: true,
      ),
    );
    for (final i in scene.addModel(
      block,
      box(Vector3(0, -2, 5), Vector3(2, 2, 2)),
    )) {
      i.material = lamp;
    }
    final view = look(Vector3(0, 0, 1));
    final lit = await draw(scene, view);
    scene.environment.night = 0;
    final unlit = await draw(scene, view);
    expect(lit.atFraction(0.5, 0.5)[0], greaterThan(150));
    expect(unlit.atFraction(0.5, 0.5)[0], lessThan(12));
  }, skip: skip);
}
