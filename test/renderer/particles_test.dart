// Particles on the null device: the built-in sprites (their shapes, mips and
// cells) and meshes, and the renderer drawing a scene's particle lists — one
// instanced call each, premultiplied, tested against the depth but not
// writing it, after the transparent meshes; none in a wireframe view or for
// an empty list. Trails one call each before them; soft particles' depth
// pass only when a soft particle and something opaque are drawn; mesh
// particles' streamed batches copied into each frame, never a buffer of
// their own.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';

/// A strip of [segments] segments along x before the camera.
ParticleRibbonDraw3D _strip(int segments) {
  final draw = ParticleRibbonDraw3D()..reserve(segments * 6);
  for (var i = 0; i < segments * 6; i++) {
    draw.data.setAll(i * kRibbonVertexFloats, [
      i * 0.1, (i % 2) * 0.1, 0, 0, 0.5, 1, 1, 1, 0, //
    ]);
  }
  draw.vertexCount = segments * 6;
  return draw;
}

/// [count] particles in a row before the camera, white and added.
ParticleDraw3D _row(int count) {
  final draw = ParticleDraw3D()..reserve(count);
  final uv = ParticleAtlasData.uvOfSprite(ParticleSprite.softDot);
  for (var i = 0; i < count; i++) {
    draw.data.setAll(i * kParticleFloats, [
      i * 0.5, 0, 0, 0.2, // centre, width
      0, 0, 0, 0.2, // axis, height
      1, 1, 1, 0, // colour (added)
      uv.$1, uv.$2, uv.$3, uv.$4,
      0, 0, 0, 0,
    ]);
  }
  draw.count = count;
  return draw;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the built-in sprites', () {
    late ParticleAtlasData atlas;
    setUpAll(() => atlas = ParticleAtlasData.build());

    int alphaAt(ParticleSprite s, double u, double v) {
      final (u0, v0, u1, v1) = atlas.uvOf(s);
      final x = ((u0 + (u1 - u0) * u) * atlas.size).floor();
      final y = ((v0 + (v1 - v0) * v) * atlas.size).floor();
      return atlas.levels.first[(y * atlas.size + x) * 4 + 3];
    }

    test('one image of every sprite, with its mips', () {
      expect(atlas.size, 512);
      expect(atlas.levels.first, hasLength(512 * 512 * 4));
      expect(atlas.levels, hasLength(10), reason: '512 down to 1');
      expect(atlas.levels.last, hasLength(4));
      final limited = ParticleAtlasData.build(cellSize: 16, maxLevels: 3);
      expect(limited.levels, hasLength(3));
    });

    test('each cell holds its shape, clear at its edges', () {
      expect(alphaAt(ParticleSprite.softDot, 0.5, 0.5), greaterThan(240));
      expect(alphaAt(ParticleSprite.softDot, 0.02, 0.5), 0);
      // A spark is long down v and thin across u.
      expect(alphaAt(ParticleSprite.spark, 0.5, 0.2), greaterThan(100));
      expect(alphaAt(ParticleSprite.spark, 0.2, 0.5), lessThan(20));
      // A ring is empty in its middle.
      expect(alphaAt(ParticleSprite.ring, 0.5, 0.5), lessThan(10));
      expect(
        alphaAt(ParticleSprite.ring, 0.5 + 0.39 * 0.94, 0.5),
        greaterThan(150),
      );
      // A star's rays reach further than its glow does between them.
      expect(
        alphaAt(ParticleSprite.star, 0.85, 0.5),
        greaterThan(alphaAt(ParticleSprite.star, 0.75, 0.75)),
      );
      // The smoke puffs are not one picture four times.
      expect(
        [
          for (final s in [ParticleSprite.smoke0, ParticleSprite.smoke1])
            alphaAt(s, 0.4, 0.45),
        ].toSet(),
        hasLength(2),
      );
      for (final s in ParticleSprite.values) {
        expect(alphaAt(s, 0.005, 0.005), 0, reason: '${s.name} corner');
      }
    });

    test('the built-in meshes: 1 across at their largest, centred', () {
      for (final m in ParticleMesh.values) {
        final mesh = m.build();
        final b = mesh.bounds;
        final across = math.max(
          b.max.x - b.min.x,
          math.max(b.max.y - b.min.y, b.max.z - b.min.z),
        );
        expect(across, closeTo(1, 1e-5), reason: m.name);
        expect((b.max.x + b.min.x).abs(), lessThan(1e-5), reason: m.name);
        expect(mesh.triangleCount, greaterThanOrEqualTo(8), reason: m.name);
      }
      expect(ParticleMesh.named('casing'), ParticleMesh.casing);
      expect(ParticleMesh.named('nope'), isNull);
    });

    test('names find their cells; a name it does not know is a soft dot', () {
      expect(ParticleSprites.cellsOf('smoke'), hasLength(4));
      expect(ParticleSprites.cellsOf('spark'), [ParticleSprite.spark]);
      expect(ParticleSprites.cellsOf('nope'), [ParticleSprite.softDot]);
      final (u0, v0, u1, v1) = atlas.uvOf(ParticleSprite.debris);
      expect(u1 - u0, closeTo(0.25 - 1 / 512, 1e-9));
      expect(v0, greaterThan(0.75), reason: 'the fourth row');
      expect(
        ParticleAtlasData.uvOfSprite(ParticleSprite.debris),
        atlas.uvOf(ParticleSprite.debris),
      );
    });

    test('made quickly', () {
      final clock = Stopwatch()..start();
      ParticleAtlasData.build();
      // ignore: avoid_print
      print('particle atlas made in ${clock.elapsedMilliseconds} ms');
      expect(clock.elapsedMilliseconds, lessThan(2000));
    });
  });

  group('drawn', () {
    late NullGpuDevice device;
    late Renderer3D renderer;
    late Render3DView view;

    setUp(() async {
      device = NullGpuDevice(shaders: rendererNullShaders);
      renderer = await Renderer3D.create(device);
      view = Render3DView()
        ..width = 320
        ..height = 180;
      view.lookAt(Vector3(0, 0, -5), Vector3.zero());
      view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 100);
    });

    Future<List<String>> render(Render3DScene scene) async {
      device.log.clear();
      await renderer.render(scene, view, device.createSurface(320, 180));
      return device.log;
    }

    test(
      'a list in one call, blended premultiplied, depth not written',
      () async {
        final scene = Render3DScene()..particles.add(_row(3));
        final log = await render(scene);
        final at = log.indexOf('setPipeline ParticleVertex+ParticleFragment');
        expect(at, greaterThan(0));
        final after = log.sublist(at);
        expect(after, contains('blend premultiplied'));
        expect(after, contains('depth test:true write:false lessEqual'));
        expect(after, contains('texture particle_texture'));
        expect(after, contains('uniforms Particles 48'));
        expect(after.where((l) => l.startsWith('draw 6')), ['draw 6 x3']);
        expect(renderer.stats.particles, 3);
      },
    );

    test('two lists, two calls; an empty one none', () async {
      final scene = Render3DScene()
        ..particles.addAll([_row(2), ParticleDraw3D(), _row(5)]);
      final log = await render(scene);
      expect(log.where((l) => l.startsWith('draw 6')), [
        'draw 6 x2',
        'draw 6 x5',
      ]);
      expect(renderer.stats.particles, 7);
      final empty = Render3DScene()..particles.add(ParticleDraw3D());
      final none = await render(empty);
      expect(
        none,
        isNot(contains('setPipeline ParticleVertex+ParticleFragment')),
      );
      expect(renderer.stats.particles, 0);
    });

    test('a wireframe view draws none', () async {
      renderer.viewMode = Render3DViewMode.wireframe;
      final log = await render(Render3DScene()..particles.add(_row(4)));
      expect(
        log,
        isNot(contains('setPipeline ParticleVertex+ParticleFragment')),
      );
    });

    test('the sprites are made once, or ahead with warmParticles', () async {
      renderer.warmParticles();
      final textures = device.log.where(
        (l) => l.startsWith('texture GpuTextureDesc(512'),
      );
      expect(textures, hasLength(1));
      await render(Render3DScene()..particles.add(_row(1)));
      await render(Render3DScene()..particles.add(_row(1)));
      expect(
        device.log.where((l) => l.startsWith('texture GpuTextureDesc(512')),
        isEmpty,
      );
    });

    test('trails: one call each, before the particles', () async {
      final scene = Render3DScene()
        ..ribbons.addAll([_strip(3), ParticleRibbonDraw3D(), _strip(1)])
        ..particles.add(_row(2));
      final log = await render(scene);
      final ribbons = log.indexOf('setPipeline RibbonVertex+ParticleFragment');
      final quads = log.indexOf('setPipeline ParticleVertex+ParticleFragment');
      expect(ribbons, greaterThan(0));
      expect(quads, greaterThan(ribbons));
      expect(log.sublist(ribbons, quads).where((l) => l.startsWith('draw ')), [
        'draw 18 x1',
        'draw 6 x1',
      ]);
      expect(log.sublist(ribbons), contains('blend premultiplied'));
      expect(renderer.stats.ribbonTriangles, 8);
    });

    group('soft particles', () {
      late MeshInstance wall;
      setUp(() {
        renderer.shadows.enabled = false;
        final mesh = (MeshBuilder()..box(-2, -2, 3, 2, 2, 3.2)).build();
        wall = MeshInstance(
          renderer.uploader.uploadPrimitive(mesh.toPrimitive()),
          renderer.uploader.material(Material3DData.fallback),
          Matrix4.identity(),
        );
      });

      ParticleDraw3D soft() => _row(2)
        ..data[18] = 0.5
        ..soft = true;

      int depthPasses(List<String> log) => log
          .where((l) => l == 'setPipeline ShadowVertex+ShadowFragment')
          .length;

      test("the scene's depth is drawn once, at half size, for a soft "
          'particle', () async {
        final scene = Render3DScene()
          ..instances.add(wall)
          ..particles.add(soft());
        final log = await render(scene);
        expect(depthPasses(log), 1);
        expect(renderer.stats.depthDrawCalls, 1);
        expect(
          log.where((l) => l.startsWith('texture GpuTextureDesc(160x90')),
          isNotEmpty,
          reason: 'half of 320 × 180',
        );
        // Read by the particles.
        final quads = log.indexOf(
          'setPipeline ParticleVertex+ParticleFragment',
        );
        expect(log.sublist(quads), contains('texture scene_depth'));
      });

      test(
        'only what lies behind the soft particles is drawn into it',
        () async {
          // A second box off to the left, nowhere near the particles.
          final mesh = (MeshBuilder()..box(-9, -2, 3, -7, 2, 3.2)).build();
          final aside = MeshInstance(
            renderer.uploader.uploadPrimitive(mesh.toPrimitive()),
            wall.material,
            Matrix4.identity(),
          );
          await render(
            Render3DScene()
              ..instances.addAll([wall, aside])
              ..particles.add(soft()),
          );
          expect(renderer.stats.depthDrawCalls, 1, reason: 'the wall only');
          // A soft particle in front of the box too: both.
          final both = soft();
          both.data
            ..[0] = -8
            ..[2] = 2.5;
          await render(
            Render3DScene()
              ..instances.addAll([wall, aside])
              ..particles.addAll([soft(), both]),
          );
          expect(renderer.stats.depthDrawCalls, 2);
        },
      );

      test('none without a soft particle, something opaque, or the '
          'switch', () async {
        var log = await render(
          Render3DScene()
            ..instances.add(wall)
            ..particles.add(_row(2)),
        );
        expect(depthPasses(log), 0);
        expect(renderer.stats.depthDrawCalls, 0);
        log = await render(Render3DScene()..particles.add(soft()));
        expect(depthPasses(log), 0);
        renderer.softParticles = false;
        log = await render(
          Render3DScene()
            ..instances.add(wall)
            ..particles.add(soft()),
        );
        expect(depthPasses(log), 0);
      });
    });

    test('mesh particles: a streamed batch is copied into each frame, '
        'never a buffer of its own', () async {
      renderer.shadows.enabled = false;
      final cube = renderer.uploader.uploadPrimitive(
        ParticleMesh.cube.build().toPrimitive(),
      );
      final batch = InstanceBatch(
        cube,
        renderer.uploader.material(Material3DData.fallback),
      )..streamed = true;
      for (var frame = 0; frame < 2; frame++) {
        final out = batch.reserve(3);
        for (var i = 0; i < 3; i++) {
          InstanceBatch.writeInstance(
            out,
            i * kBatchInstanceFloats,
            Matrix4.translationValues(i.toDouble(), 0, 0),
          );
        }
        batch.bounds
          ..setEmpty()
          ..addXYZ(-1, -1, -1)
          ..addXYZ(3, 1, 1);
        batch.setWritten(3);
        final scene = Render3DScene()..particleMeshes.add(batch);
        final log = await render(scene);
        expect(log.where((l) => l.startsWith('drawIndexed')), [
          'drawIndexed 36 x3',
        ]);
        expect(log.where((l) => l.startsWith('buffer ')), isEmpty);
        expect(renderer.stats.batches, 1);
      }
    });

    test('room grows as it is reserved, keeping what is written', () {
      final draw = _row(3);
      final first = draw.data[kParticleFloats];
      draw.reserve(1000);
      expect(draw.data.length, greaterThanOrEqualTo(1000 * kParticleFloats));
      expect(draw.data[kParticleFloats], first);
      final strip = _strip(2);
      final second = strip.data[kRibbonVertexFloats];
      strip.reserve(5000);
      expect(
        strip.data.length,
        greaterThanOrEqualTo(5000 * kRibbonVertexFloats),
      );
      expect(strip.data[kRibbonVertexFloats], second);
    });
  });
}
