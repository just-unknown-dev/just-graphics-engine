// Which lights a frame is drawn with, which part of the view lists which,
// and which shadow maps are drawn again.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/src/renderer/light_grid.dart'
    show placeReach;

import 'light_scenes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the grid', () {
    test('a light is listed wherever it reaches', () {
      final random = math.Random(7);
      double at(double from, double to) =>
          from + random.nextDouble() * (to - from);
      for (var round = 0; round < 12; round++) {
        final view = viewOf(
          Vector3(at(-5, 5), at(-9, -1), at(-5, 5)),
          Vector3(at(-40, 40), at(-5, 5), at(-40, 40)),
          width: 160,
          height: 90,
          fov: at(0.5, 1.8),
        );
        final lights = [
          for (var i = 0; i < 40; i++)
            Punctual3DLight(
              kind: i.isEven ? Light3DKind.point : Light3DKind.spot,
              position: Vector3(at(-60, 60), at(-12, 2), at(-60, 60)),
              direction: Vector3(at(-1, 1), at(-1, 1), at(-1, 1))..normalize(),
              range: at(1, 25),
              outerConeAngle: at(0.1, 1.5),
            )..also(placeReach),
        ];
        final grid = LightGrid()
          ..build(view, lights, lights.length, perCell: 63);
        expect(grid.dropped, 0);
        final frustum = Frustum()
          ..setFromViewProjection(
            Matrix4.identity()..setProduct(view.projection, view.view),
          );
        var checked = 0;
        for (var i = 0; i < lights.length; i++) {
          final light = lights[i];
          for (var k = 0; k < 60; k++) {
            // A point it reaches.
            final d = light.kind == Light3DKind.point
                ? (Vector3(at(-1, 1), at(-1, 1), at(-1, 1))..normalize())
                : light.direction;
            final p = light.position + d * (light.range! * at(0, 1));
            if (!frustum.containsPoint(p)) continue;
            final (x, y, s) = grid.cellOf(view, p);
            expect(
              grid.lightsOf(x, y, s),
              contains(i),
              reason: 'light $i (${light.kind}) at $p, cell $x $y $s',
            );
            checked++;
          }
        }
        expect(checked, greaterThan(50));
      }
    });

    test('a spot light takes no more room than its cone', () {
      final spot = Punctual3DLight(
        kind: Light3DKind.spot,
        position: Vector3(1, 2, 3),
        direction: Vector3(0, 1, 0),
        range: 10,
        outerConeAngle: 0.3,
      );
      placeReach(spot);
      expect(spot.reachRadius, closeTo(5 / math.cos(0.3), 1e-9));
      // Its tip and its rim both lie on the sphere.
      expect(
        spot.reachCentre.distanceTo(spot.position),
        closeTo(spot.reachRadius, 1e-6),
      );
      final rim = Vector3(1 + math.sin(0.3) * 10, 2 + math.cos(0.3) * 10, 3);
      expect(spot.reachCentre.distanceTo(rim), closeTo(spot.reachRadius, 1e-5));
      expect(
        spot.reachCentre.distanceTo(Vector3(1, 12, 3)),
        lessThanOrEqualTo(spot.reachRadius),
      );
    });

    test(
      'a full cell keeps the first lights, and all the lists stay short',
      () {
        final view = viewOf(Vector3(0, -2, 0), Vector3(0, -2, 10));
        final lights = [
          for (var i = 0; i < 100; i++)
            Punctual3DLight(
              kind: Light3DKind.point,
              position: Vector3(0, -2, 10),
              range: 5,
            )..also(placeReach),
        ];
        final grid = LightGrid()..build(view, lights, 100, perCell: 8);
        final (x, y, s) = grid.cellOf(view, Vector3(0, -2, 10));
        expect(grid.lightsOf(x, y, s), [0, 1, 2, 3, 4, 5, 6, 7]);
        expect(grid.dropped, greaterThan(0));
        grid.build(view, lights, 100, perCell: 63, mostEntries: 200);
        expect(grid.length, lessThanOrEqualTo(200 + LightGrid.cells));
        expect(grid.lightsOf(x, y, s).first, 0);
      },
    );
  });

  group('a frame', () {
    late NullGpuDevice device;
    late Renderer3D renderer;
    late GpuModel cube;
    late GpuSurface surface;

    setUp(() async {
      device = NullGpuDevice(shaders: rendererNullShaders);
      renderer = await Renderer3D.create(device);
      surface = device.createSurface(64, 64);
      cube = await renderer.uploader.upload(
        await loadModelData(unitBoxGlb(), name: 'box'),
      );
    });

    final view = viewOf(Vector3(0, -3, -10), Vector3(0, 0, 5));

    test('takes those that reach into the view, the brightest first', () async {
      final scene = night();
      for (var i = 0; i < 300; i++) {
        scene.lights.add(
          Punctual3DLight(
            kind: Light3DKind.point,
            position: Vector3((i % 20) - 10.0, -2, (i ~/ 20) * 3.0),
            range: 6,
            intensity: 5,
          ),
        );
      }
      // Behind the camera, and one that is off.
      scene.lights
        ..add(
          Punctual3DLight(
            kind: Light3DKind.point,
            position: Vector3(0, -2, -60),
            range: 6,
          ),
        )
        ..add(
          Punctual3DLight(
            kind: Light3DKind.point,
            position: Vector3(0, 0, 0),
            range: 6,
            intensity: 0,
          ),
        );
      await renderer.render(scene, view, surface);
      expect(renderer.stats.lights, inInclusiveRange(200, 256));
      renderer.lights.phone();
      await renderer.render(scene, view, surface);
      expect(renderer.stats.lights, 64);
      // The one that would be next fades before it goes.
      final fades = [
        for (final l in scene.lights)
          if (l.fade < 1) l.fade,
      ];
      expect(fades, isNotEmpty);
      expect(fades.every((f) => f >= 0), isTrue);
    });

    test('those without a range light everything: the 8 brightest', () async {
      final scene = night();
      for (var i = 0; i < 40; i++) {
        scene.lights.add(
          Punctual3DLight(
            kind: Light3DKind.point,
            // Behind the camera, some of them.
            position: Vector3(0, -2, i * 2.0 - 40),
            range: i.isEven ? null : 0,
            intensity: 5,
          ),
        );
      }
      await renderer.render(scene, view, surface);
      expect(renderer.stats.lights, 8);
      for (var i = 0; i < 20; i++) {
        scene.lights.add(
          Punctual3DLight(
            kind: Light3DKind.point,
            position: Vector3(i - 10.0, -2, 5),
            range: 4,
            intensity: 5,
          ),
        );
      }
      await renderer.render(scene, view, surface);
      expect(renderer.stats.lights, 28);
    });

    test('takes 8 where float textures cannot be read', () async {
      device = NullGpuDevice(
        shaders: rendererNullShaders,
        caps: const GpuCaps(
          backend: 'null',
          colorFormat: GpuFormat.rgba8,
          depthFormat: GpuFormat.depth24Stencil8,
          msaa: true,
          renderToMipLevel: true,
          manualMipLevels: true,
          maxAnisotropy: 1,
          uniformAlignment: 256,
          compression: {},
          hdrRenderTarget: true,
          floatTextures: false,
        ),
      );
      renderer = await Renderer3D.create(device);
      final scene = night();
      for (var i = 0; i < 30; i++) {
        scene.lights.add(
          Punctual3DLight(
            kind: Light3DKind.point,
            position: Vector3(0, -2, i.toDouble()),
            range: 9,
          )..castShadows = true,
        );
      }
      await renderer.render(scene, view, device.createSurface(64, 64));
      expect(renderer.stats.lights, 8);
      expect(renderer.stats.shadowedLights, 0);
    });

    test(
      'a lamp keeps its shadow maps until something in them moves',
      () async {
        final scene = night()
          ..addModel(
            cube,
            box(Vector3(0, 0.5, 0), Vector3(20, 1, 20)),
            still: true,
          );
        final near = scene
            .addModel(cube, Matrix4.translationValues(1, -1, 0))
            .single;
        final away = scene
            .addModel(cube, Matrix4.translationValues(9, -1, 9))
            .single;
        final lamp = Punctual3DLight(
          kind: Light3DKind.spot,
          position: Vector3(0, -4, 0),
          direction: Vector3(0, 1, 0),
          range: 8,
          outerConeAngle: 0.7,
        )..castShadows = true;
        final bulb = Punctual3DLight(
          kind: Light3DKind.point,
          position: Vector3(0, -3, 0),
          range: 4,
        )..castShadows = true;
        scene.lights.addAll([lamp, bulb]);
        Future<int> faces() async {
          await renderer.render(scene, view, surface);
          expect(renderer.stats.shadowedLights, 2);
          return renderer.stats.shadowFaces;
        }

        expect(await faces(), 7, reason: 'one for the spot, six for the bulb');
        expect(await faces(), 0);
        away.setWorld(Matrix4.translationValues(9, -1.2, 9));
        expect(await faces(), 0, reason: 'out of reach of both');
        near.setWorld(Matrix4.translationValues(1, -1.2, 0));
        expect(
          await faces(),
          inInclusiveRange(2, 4),
          reason: 'only those it is in',
        );
        expect(await faces(), 0);
        near.castShadows = false;
        expect(await faces(), greaterThan(0));
        expect(await faces(), 0);
        // The lamp itself: at once.
        lamp.position.x += 0.5;
        expect(await faces(), 1);
        lamp.intensity *= 2;
        expect(await faces(), 0, reason: 'only brighter');
        // Something put down for good.
        scene.addModel(cube, Matrix4.translationValues(0, -1, 1), still: true);
        expect(await faces(), greaterThan(0));
        expect(await faces(), 0);
      },
    );

    test('so many faces a frame, the longest waiting first', () async {
      renderer.lightShadows.facesPerFrame = 2;
      final scene = night();
      final cubes = <MeshInstance>[];
      for (var i = 0; i < 5; i++) {
        final x = i * 6.0 - 12;
        cubes.add(
          scene.addModel(cube, Matrix4.translationValues(x, -1, 5)).single,
        );
        scene.lights.add(
          Punctual3DLight(
            kind: Light3DKind.spot,
            position: Vector3(x, -4, 5),
            direction: Vector3(0, 1, 0),
            range: 6,
            outerConeAngle: 0.5,
          )..castShadows = true,
        );
      }
      final wide = viewOf(Vector3(0, -8, -25), Vector3(0, 0, 5));
      await renderer.render(scene, wide, surface);
      expect(renderer.stats.shadowFaces, 5, reason: 'new ones all at once');
      for (final (i, c) in cubes.indexed) {
        c.setWorld(Matrix4.translationValues(i * 6.0 - 12, -1.3, 5));
      }
      final drawn = <int>[];
      for (var i = 0; i < 4; i++) {
        await renderer.render(scene, wide, surface);
        drawn.add(renderer.stats.shadowFaces);
      }
      expect(drawn, [2, 2, 1, 0]);
    });

    test('the brightest have shadows, as many as there is room for', () async {
      renderer.lightShadows
        ..faces = 8
        ..maxLights = 4;
      final scene = night()
        ..addModel(cube, Matrix4.translationValues(0, -1, 0));
      for (var i = 0; i < 6; i++) {
        scene.lights.add(
          Punctual3DLight(
            position: Vector3(0, -3, i * 2.0),
            range: 5,
            intensity: 50,
            kind: i == 0 ? Light3DKind.point : Light3DKind.spot,
            direction: Vector3(0, 1, 0),
          )..castShadows = true,
        );
      }
      await renderer.render(scene, view, surface);
      expect(renderer.stats.shadowedLights, 3, reason: 'six faces and two');
      final strengths = [for (final l in scene.lights) l.shadowStrength];
      expect(strengths.first, 1);
      expect(strengths.sublist(3), everyElement(0));
      // Walking to the others gives them theirs.
      await renderer.render(
        scene,
        viewOf(Vector3(0, -3, 30), Vector3(0, 0, 5)),
        surface,
      );
      expect(renderer.stats.shadowedLights, greaterThanOrEqualTo(2));
      expect(scene.lights.last.shadowStrength, 1);
    });

    test('lights made anew each frame keep their maps by their key', () async {
      final scene = night()
        ..addModel(cube, Matrix4.translationValues(0, -1, 0));
      final key = Object();
      Future<int> faces(Object? key) async {
        scene.lights
          ..clear()
          ..add(
            Punctual3DLight(
                kind: Light3DKind.point,
                position: Vector3(0, -3, 0),
                range: 5,
              )
              ..castShadows = true
              ..shadowKey = key,
          );
        await renderer.render(scene, view, surface);
        return renderer.stats.shadowFaces;
      }

      expect(await faces(key), 6);
      expect(await faces(key), 0);
      expect(await faces(null), 6);
    });

    test('far cascades are drawn in turns, and at once when outrun', () async {
      final scene = Render3DScene();
      for (var i = 0; i < 40; i++) {
        scene.addModel(
          cube,
          Matrix4.translationValues((i % 5) * 4.0, 0, i * 5.0),
        );
      }
      renderer.shadows
        ..cascades = 4
        ..distance = 240;
      Render3DView from(double z) =>
          viewOf(Vector3(0, -3, z), Vector3(0, 0, z + 15));
      Future<int> maps(double z) async {
        await renderer.render(scene, from(z), surface);
        return renderer.stats.shadowCascades;
      }

      expect(await maps(0), 4, reason: 'none held yet');
      expect(await maps(0.1), 3);
      expect(await maps(0.2), 3);
      expect(await maps(0.3), 3);
      expect(await maps(150), 4, reason: 'far from what they hold');
      // Another view's are its own.
      final other = device.createSurface(64, 64);
      await renderer.render(scene, from(0), other);
      expect(renderer.stats.shadowCascades, 4);
      expect(await maps(150.1), 3);
      renderer.shadows.farFrames = 1;
      expect(await maps(150.2), 4);
      renderer.shadows.cascades = 2;
      expect(await maps(150.3), 2);
    });
  });
}

extension<T> on T {
  T also(void Function(T it) run) {
    run(this);
    return this;
  }
}
