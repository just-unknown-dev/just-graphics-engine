@Tags(['gpu'])
library;

// Point and spot lights and every light's shadows, drawn on a real GPU.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

import 'light_scenes.dart';

void main() {
  final skip = gpuUnavailableReason();
  late GpuDevice device;
  late Renderer3D renderer;
  late GpuModel cube;

  setUpAll(() async {
    if (skip != null) return;
    device = createGpuDevice()!;
    renderer = await Renderer3D.create(device);
    cube = await renderer.uploader.upload(
      await loadModelData(unitBoxGlb(), name: 'box'),
    );
  });

  setUp(() {
    if (skip != null) return;
    renderer.shadows
      ..enabled = true
      ..cascades = 2
      ..distance = 40
      ..farFrames = 2
      ..filter = ShadowFilter.quick;
  });

  Future<RgbaPixels> draw(
    Render3DScene scene,
    Render3DView view, [
    GpuSurface? on,
  ]) async {
    final surface = on ?? device.createSurface(view.width, view.height);
    expect(await renderer.render(scene, view, surface), isTrue);
    return readPixels(surface.image!);
  }

  /// How bright the picture of [view] is at [point].
  int at(RgbaPixels px, Render3DView view, Vector3 point) {
    final (x, y) = inPicture(view, point);
    expect(x, inInclusiveRange(0, 1), reason: '$point is in the picture');
    expect(y, inInclusiveRange(0, 1), reason: '$point is in the picture');
    final c = px.atFraction(x, y);
    return (c[0] + c[1] + c[2]) ~/ 3;
  }

  void floor(Render3DScene scene, [double size = 40]) =>
      scene.addModel(cube, box(Vector3(0, 0.5, 0), Vector3(size, 1, size)));

  Punctual3DLight lamp(
    Vector3 position, {
    double range = 8,
    double intensity = 12,
    (double, double, double) color = (1, 1, 1),
  }) => Punctual3DLight(
    kind: Light3DKind.point,
    position: position,
    color: color,
    range: range,
    intensity: intensity,
  );

  Punctual3DLight spot(
    Vector3 position,
    Vector3 direction, {
    double range = 12,
    double intensity = 40,
    double outer = 0.6,
  }) => Punctual3DLight(
    kind: Light3DKind.spot,
    position: position,
    direction: direction..normalize(),
    range: range,
    intensity: intensity,
    innerConeAngle: outer * 0.8,
    outerConeAngle: outer,
  );

  test('the grid lights a scene as the block does', () async {
    final random = math.Random(3);
    double some(double from, double to) =>
        from + random.nextDouble() * (to - from);
    for (var round = 0; round < 4; round++) {
      final scene = night();
      floor(scene);
      for (var i = 0; i < 12; i++) {
        scene.addModel(
          cube,
          box(Vector3(some(-8, 8), -1, some(-2, 20)), Vector3(1, 2, 1)),
        );
      }
      for (var i = 0; i < 7; i++) {
        final p = Vector3(some(-8, 8), some(-4, -1), some(-2, 20));
        scene.lights.add(
          i.isEven
              ? lamp(p, color: (some(0, 1), some(0, 1), some(0, 1)))
              : spot(p, Vector3(some(-1, 1), 1, some(-1, 1))),
        );
      }
      final view = viewOf(
        Vector3(some(-6, 6), some(-9, -2), -6),
        Vector3(0, 0, some(4, 9)),
      );
      final block = await draw(scene, view);
      expect(renderer.stats.lights, lessThanOrEqualTo(7));
      // More than 8 in view: the same ones go through the grid.
      for (var i = 0; i < 9; i++) {
        scene.lights.add(
          lamp(Vector3(i - 4, -1, 6), range: 0.01, intensity: 1e-4),
        );
      }
      final grid = await draw(scene, view);
      expect(renderer.stats.lights, greaterThan(8));
      final diff = compareImages(block, grid, tolerance: 2);
      expect(diff.differingPixels, 0, reason: 'round $round: $diff');
    }
  }, skip: skip);

  test('a hundred lamps each light the ground below them', () async {
    final scene = night();
    floor(scene, 80);
    final spots = <Vector3>[];
    for (var x = 0; x < 10; x++) {
      for (var z = 0; z < 10; z++) {
        final p = Vector3(x * 4.0 - 18, -1, z * 4.0 - 6);
        spots.add(Vector3(p.x, 0, p.z));
        scene.lights.add(
          lamp(
            p,
            range: 1.8,
            intensity: 3,
            color: (x + z).isEven ? (1, 0, 0) : (0, 0, 1),
          ),
        );
      }
    }
    final view = viewOf(
      Vector3(0, -34, 11),
      Vector3(0, 0, 12),
      width: 256,
      height: 256,
      fov: 1.3,
    );
    final px = await draw(scene, view);
    expect(renderer.stats.lights, 100);
    for (final (i, p) in spots.indexed) {
      final (x, y) = inPicture(view, p);
      final c = px.atFraction(x, y);
      final red = (i ~/ 10 + i % 10).isEven;
      expect(c[red ? 0 : 2], greaterThan(150), reason: 'under lamp $i: $c');
      expect(c[red ? 2 : 0], lessThan(40), reason: 'under lamp $i: $c');
      expect(
        at(px, view, Vector3(p.x + 2, 0, p.z + 2)),
        lessThan(12),
        reason: 'between lamps, by $i',
      );
    }
  }, skip: skip);

  test('a spot light casts shadows, and only where something stands', () async {
    for (final filter in ShadowFilter.values) {
      renderer.shadows.filter = filter;
      final scene = night();
      floor(scene);
      final light = spot(Vector3(0, -6, 0), Vector3(0, 1, 0), outer: 0.7);
      scene.lights.add(light);
      scene.addModel(cube, box(Vector3(1, -2, 0), Vector3(1, 0.2, 1)));
      final view = viewOf(Vector3(0, -5, -9), Vector3(0, 0, 0));
      final open = await draw(scene, view);
      light.castShadows = true;
      final shaded = await draw(scene, view);
      expect(renderer.stats.shadowFaces, 1);
      // The box, 4 m below the lamp at 1 m aside, shades 0.75 to 2.25 m.
      final behind = Vector3(1.6, 0, 0.5);
      expect(at(open, view, behind), greaterThan(60));
      expect(at(shaded, view, behind), lessThan(8), reason: '$filter');
      for (final p in [
        Vector3(-1.6, 0, 0),
        Vector3(0.3, 0, -0.8),
        Vector3(0, 0, 2),
        Vector3(2.7, 0, 0),
        Vector3(1, -2.1, 0), // the box's own top
      ]) {
        expect(
          at(shaded, view, p),
          closeTo(at(open, view, p), 3),
          reason: '$filter: $p is in the light',
        );
      }
      // Half strong, half dark.
      renderer.lightShadows.strength = 0.5;
      final half = await draw(scene, view);
      renderer.lightShadows.strength = 1;
      expect(
        at(half, view, behind),
        inExclusiveRange(
          at(shaded, view, behind) + 20,
          at(open, view, behind) - 10,
        ),
      );
    }
  }, skip: skip);

  test('a point light casts shadows every way', () async {
    final scene = night();
    // A room 10 m each way, a plate 1.5 m from the lamp on each side.
    const ways = [
      (1.0, 0.0, 0.0), (-1.0, 0.0, 0.0), (0.0, 1.0, 0.0), //
      (0.0, -1.0, 0.0), (0.0, 0.0, 1.0), (0.0, 0.0, -1.0),
    ];
    Vector3 out((double, double, double) way, double by) =>
        Vector3(way.$1 * by, way.$2 * by, way.$3 * by);
    Vector3 plate((double, double, double) way, double wide, double thin) =>
        Vector3(
          way.$1 == 0 ? wide : thin,
          way.$2 == 0 ? wide : thin,
          way.$3 == 0 ? wide : thin,
        );
    for (final way in ways) {
      scene.addModel(cube, box(out(way, 5.5), plate(way, 12, 1)));
      scene.addModel(cube, box(out(way, 1.5), plate(way, 0.6, 0.1)));
    }
    final bulb = lamp(Vector3.zero(), range: 14, intensity: 60)
      ..castShadows = true;
    scene.lights.add(bulb);
    for (final (i, way) in ways.indexed) {
      // From past the plate, so it hides nothing; a little aside, as a
      // view can't be turned straight up or down.
      final view = viewOf(
        out(way, 1.8) + Vector3(0, 0, way.$2 == 0 ? 0 : 0.01),
        out(way, 5),
        fov: 1.9,
      );
      final px = await draw(scene, view);
      expect(renderer.stats.shadowFaces, i == 0 ? 6 : 0);
      expect(at(px, view, out(way, 5)), lessThan(8), reason: '$way: behind it');
      // Round it, out to where the next face takes over.
      final a = way.$1 == 0 ? Vector3(1, 0, 0) : Vector3(0, 1, 0);
      final b = way.$3 == 0
          ? Vector3(0, 0, 1)
          : (way.$1 == 0 ? Vector3(0, 1, 0) : Vector3(1, 0, 0));
      for (final side in [a, -a, b, -b]) {
        expect(
          at(px, view, out(way, 5) + side * 0.7),
          lessThan(8),
          reason: '$way: still behind it, towards $side',
        );
        for (final far in [1.6, 2.5, 3.5]) {
          expect(
            at(px, view, out(way, 5) + side * far),
            greaterThan(80),
            reason: '$way: lit $far m towards $side',
          );
        }
      }
    }
  }, skip: skip);

  test('no light shades the surface it falls on', () async {
    for (final filter in ShadowFilter.values) {
      renderer.shadows.filter = filter;
      for (final kind in ['sun', 'spot', 'point']) {
        final scene = night();
        floor(scene);
        scene.addModel(cube, box(Vector3(0, -1.5, 9), Vector3(20, 3, 1)));
        final lights = switch (kind) {
          'spot' => [
            spot(
              Vector3(-5, -4, 0),
              Vector3(5, 4, 6),
              range: 40,
              intensity: 90,
              outer: 0.8,
            ),
          ],
          'point' => [lamp(Vector3(-3, -2.5, 4), range: 30, intensity: 40)],
          _ => <Punctual3DLight>[],
        };
        scene.lights.addAll(lights);
        if (kind == 'sun') {
          scene.sun
            ..enabled = true
            ..intensity = 2
            ..direction.setValues(0.8, 0.5, 0.4)
            ..direction.normalize();
        }
        final view = viewOf(Vector3(0, -4, -8), Vector3(0, -1, 5));
        renderer.shadows.enabled = false;
        final open = await draw(scene, view);
        renderer.shadows.enabled = true;
        for (final l in lights) {
          l.castShadows = true;
        }
        final shaded = await draw(scene, view);
        final diff = compareImages(open, shaded, tolerance: 6);
        expect(
          diff.differingPixels,
          lessThan(_few),
          reason: '$filter, $kind: $diff',
        );
      }
    }
  }, skip: skip);

  test('four cascades reach 240 m, near ones sharp', () async {
    final scene = night();
    floor(scene, 600);
    const posts = [6.0, 14.0, 30.0, 55.0, 90.0, 150.0, 200.0];
    for (final z in posts) {
      scene.addModel(
        cube,
        box(
          Vector3(-z * 0.2, -z * 0.1, z),
          Vector3(z * 0.05, z * 0.2, z * 0.05),
        ),
      );
    }
    scene.sun
      ..enabled = true
      ..intensity = 2
      ..direction.setValues(1, 1, 0)
      ..direction.normalize();
    final view = viewOf(
      Vector3(0, -12, -6),
      Vector3(0, 0, 40),
      width: 768,
      height: 512,
      fov: 1.1,
      far: 900,
    );
    for (final filter in ShadowFilter.values) {
      renderer.shadows
        ..filter = filter
        ..cascades = 4
        ..distance = 240;
      final px = await draw(scene, view);
      expect(renderer.stats.shadowCascades, 4);
      for (final z in posts) {
        // The post's shadow runs its height, z / 5, along +x.
        final x = -z * 0.2 + z * 0.025 + z * 0.08;
        expect(
          at(px, view, Vector3(x, 0, z)),
          lessThan(40),
          reason: '$filter: the shadow of the post at $z m',
        );
        expect(
          at(px, view, Vector3(-z * 0.2 - z * 0.08, 0, z)),
          greaterThan(120),
          reason: '$filter: the sunny side of the post at $z m',
        );
      }
    }
    renderer.shadows
      ..cascades = 2
      ..distance = 40;
    final near = await draw(scene, view);
    expect(
      at(near, view, Vector3(-150 * 0.2 + 150 * 0.105, 0, 150)),
      greaterThan(120),
      reason: 'past 40 m nothing is shaded',
    );
  }, skip: skip);

  test('maps drawn in turns look as those drawn every frame', () async {
    final scene = night();
    floor(scene, 600);
    for (var i = 0; i < 60; i++) {
      scene.addModel(
        cube,
        box(
          Vector3((i % 6) * 14.0 - 35, -4, (i ~/ 6) * 18.0),
          Vector3(4, 8, 4),
        ),
      );
    }
    scene.sun
      ..enabled = true
      ..intensity = 2
      ..direction.setValues(0.7, 1, 0.3)
      ..direction.normalize();
    renderer.shadows
      ..filter = ShadowFilter.soft
      ..cascades = 4
      ..distance = 240;
    final kept = device.createSurface(192, 128);
    for (var i = 0; i < 9; i++) {
      // Walking and turning.
      final turn = i * 0.05;
      final eye = Vector3(i * 0.4, -14, -12 + i * 0.5);
      final view = viewOf(
        eye,
        eye + Vector3(math.sin(turn) * 40, 12, math.cos(turn) * 40),
        width: 192,
        height: 128,
        far: 900,
      );
      renderer.shadows.farFrames = 2;
      final turns = await draw(scene, view, kept);
      if (i > 0) expect(renderer.stats.shadowCascades, lessThanOrEqualTo(4));
      renderer.shadows.farFrames = 1;
      final all = await draw(scene, view);
      // Texels fall otherwise, so edges may; nothing else.
      final diff = compareImages(turns, all, tolerance: 60);
      expect(
        diff.differingPixels,
        lessThan(192 * 128 ~/ 50),
        reason: 'frame $i: $diff',
      );
    }
  }, skip: skip);

  test('with contact hardening a shadow blurs with its distance', () async {
    final scene = night();
    floor(scene);
    // A wall's straight top edge 0.5 m up, another's 6 m up.
    scene
      ..addModel(cube, box(Vector3(-3, -0.5, 0), Vector3(0.2, 0.1, 3)))
      ..addModel(cube, box(Vector3(-3, -7, 6), Vector3(0.2, 0.1, 3)));
    scene.addModel(cube, box(Vector3(-13, -0.5, 0), Vector3(20, 0.1, 3)));
    scene.addModel(cube, box(Vector3(-13, -7, 6), Vector3(20, 0.1, 3)));
    scene.sun
      ..enabled = true
      ..intensity = 2
      ..direction.setValues(0.02, 1, 0);
    renderer.shadows
      ..filter = ShadowFilter.contact
      ..softness = 0.08
      ..maxBlur = 1;
    final view = viewOf(
      Vector3(-2.9, -5, 2.99),
      Vector3(-2.9, 0, 3),
      width: 512,
      height: 512,
      fov: 1.6,
    );
    // From straight above the near one hides its own edge: look from below
    // the far one, aside.
    final px = await draw(scene, view);
    int width(double z, double from) {
      var partly = 0;
      for (var x = from - 1.2; x < from + 1.2; x += 0.02) {
        final v = at(px, view, Vector3(x, 0, z));
        if (v > 25 && v < 150) partly++;
      }
      return partly;
    }

    final near = width(0, -2.9), far = width(5.2, -2.8);
    expect(far, greaterThan(near * 2), reason: 'near $near, far $far');
    renderer.shadows
      ..softness = 0.02
      ..maxBlur = 0.6;
  }, skip: skip);
}

/// Pixels a comparison may differ in: the line where a wall meets the floor.
const int _few = 140;
