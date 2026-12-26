// Decals on the null device: the built-in decals (their shapes, normals,
// surfaces and mips), primitives keeping their triangles for decals to be
// cut from, and the renderer drawing a scene's decals after the opaque
// meshes, in their order, blended without writing depth, never in the
// shadow pass.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';

/// A one-metre square facing -Z (towards a camera behind it at -Z).
PrimitiveData _square() {
  final v = Float32List(4 * kVertexFloats);
  const corners = [(-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)];
  for (var i = 0; i < 4; i++) {
    final o = i * kVertexFloats;
    v[o + VertexOffsets.position ~/ 4] = corners[i].$1;
    v[o + VertexOffsets.position ~/ 4 + 1] = corners[i].$2;
    v[o + VertexOffsets.normal ~/ 4 + 2] = -1;
    for (var k = 0; k < 4; k++) {
      v[o + VertexOffsets.color ~/ 4 + k] = 1;
    }
  }
  return PrimitiveData(
    vertices: v,
    indices: Uint32List.fromList([0, 2, 1, 0, 3, 2]),
    material: null,
    bounds: Aabb3()..setValues(-0.5, -0.5, 0, 0.5, 0.5, 0),
    hasTangents: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the built-in decals', () {
    late DecalAtlasData atlas;
    setUpAll(() => atlas = DecalAtlasData.build());

    List<int> texel(List<Uint8List> levels, DecalSprite s, double u, double v) {
      final (u0, v0, u1, v1) = atlas.uvOf(s);
      final x = ((u0 + (u1 - u0) * u) * atlas.size).floor();
      final y = ((v0 + (v1 - v0) * v) * atlas.size).floor();
      final o = (y * atlas.size + x) * 4;
      return levels.first.sublist(o, o + 4);
    }

    test('three images with their mips', () {
      expect(atlas.size, 512);
      for (final levels in [atlas.color, atlas.normal, atlas.surface]) {
        expect(levels.first, hasLength(512 * 512 * 4));
        expect(levels, hasLength(10));
      }
    });

    test('a bullet hole: dark and solid in its middle, clear at its edge, '
        'its crater tilting the normal', () {
      final middle = texel(atlas.color, DecalSprite.bulletHole, 0.5, 0.5);
      expect(middle[3], 255);
      expect(middle[0], lessThan(80), reason: 'about 0.05, written sRGB');
      expect(texel(atlas.color, DecalSprite.bulletHole, 0.02, 0.02)[3], 0);
      // On the crater's slope, right of the hole, the normal leans.
      final slope = texel(atlas.normal, DecalSprite.bulletHole, 0.68, 0.5);
      expect((slope[0] - 128).abs() + (slope[1] - 128).abs(), greaterThan(20));
      // Flat where nothing is.
      final flat = texel(atlas.normal, DecalSprite.bulletHole, 0.02, 0.02);
      expect(flat.sublist(0, 3), [128, 128, 255]);
    });

    test('metal is metal and glossy; a puddle is glossy', () {
      final rim = texel(atlas.surface, DecalSprite.bulletHoleMetal, 0.62, 0.5);
      expect(rim[2], greaterThan(200), reason: 'metal in blue');
      expect(rim[1], lessThan(120), reason: 'smooth in green');
      final puddle = texel(atlas.surface, DecalSprite.puddle, 0.5, 0.5);
      expect(puddle[1], lessThan(30));
    });

    test('every normal is a unit vector', () {
      final n = atlas.normal.first;
      for (var i = 0; i < n.length; i += 4 * 37) {
        final x = n[i] / 127.5 - 1, y = n[i + 1] / 127.5 - 1;
        final z = n[i + 2] / 127.5 - 1;
        expect(math.sqrt(x * x + y * y + z * z), closeTo(1, 0.03));
      }
    });

    test('names find their cells; one it does not know is a bullet hole', () {
      expect(DecalSprites.cellsOf('bulletHole'), hasLength(2));
      expect(DecalSprites.cellsOf('nope'), [DecalSprite.bulletHole]);
      expect(
        DecalAtlasData.uvOfSprite(DecalSprite.stripe),
        atlas.uvOf(DecalSprite.stripe),
      );
    });

    test('made quickly', () {
      final clock = Stopwatch()..start();
      DecalAtlasData.build();
      // ignore: avoid_print
      print('decal atlas made in ${clock.elapsedMilliseconds} ms');
      expect(clock.elapsedMilliseconds, lessThan(3000));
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

    test('a primitive keeps its triangles, unless asked not to', () {
      final square = _square();
      expect(renderer.uploader.uploadPrimitive(square).data, same(square));
      renderer.uploader.keepGeometry = false;
      expect(renderer.uploader.uploadPrimitive(square).data, isNull);
    });

    test(
      'decals after the opaque meshes, in order, blended, depth kept',
      () async {
        final wall = renderer.uploader.uploadPrimitive(_square());
        final solid = renderer.uploader.material(const Material3DData());
        final (color, surface, normal) = renderer.decalTextures();
        final decal = renderer.uploader.material(
          const Material3DData(alphaMode: AlphaMode.blend),
          maps: [
            (color, GpuSampler.linearClamp),
            (surface, GpuSampler.linearClamp),
            (normal, GpuSampler.linearClamp),
          ],
        );
        final scene = Render3DScene()
          ..instances.add(MeshInstance(wall, solid, Matrix4.identity()));
        final first = MeshInstance(
          wall,
          decal,
          Matrix4.translationValues(0, 0, -0.002),
        )..castShadows = false;
        final second = MeshInstance(
          renderer.uploader.uploadPrimitive(_square()),
          decal,
          Matrix4.translationValues(0.1, 0, -0.003),
        );
        scene.decals.addAll([first, second]);
        device.log.clear();
        await renderer.render(scene, view, device.createSurface(320, 180));
        final log = device.log;
        final draws = [
          for (var i = 0; i < log.length; i++)
            if (log[i].startsWith('drawIndexed')) i,
        ];
        expect(renderer.stats.decals, 2);
        // The wall, then the two decals, each its own call.
        final main = draws.where((i) => i > log.indexOf('beginFrame')).toList();
        expect(main.length, greaterThanOrEqualTo(3));
        final blendAt = log.indexOf('blend alpha');
        expect(blendAt, greaterThan(main.first), reason: 'after the wall');
        expect(
          log.indexOf('depth test:true write:false greater'),
          greaterThan(main.first),
          reason: 'depth not written',
        );
        // Out of the frustum: not drawn.
        first.setWorld(Matrix4.translationValues(0, 0, -50));
        await renderer.render(scene, view, device.createSurface(320, 180));
        expect(renderer.stats.decals, 1);
      },
    );

    group('projected', () {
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

      // Half a metre across on the wall's near face (z = 3), its way out
      // toward the camera (-Z), its up the world's (-Y).
      ProjectedDecal3D onWall({double x = 0, double z = 3}) => ProjectedDecal3D(
        Matrix4(0.5, 0, 0, 0, 0, -0.5, 0, 0, 0, 0, -0.2, 0, x, 0, z, 1),
      );

      Future<List<String>> render(Render3DScene scene) async {
        device.log.clear();
        await renderer.render(scene, view, device.createSurface(320, 180));
        return device.log;
      }

      int depthPasses(List<String> log) => log
          .where((l) => l == 'setPipeline ShadowVertex+ShadowFragment')
          .length;

      test('its box: the unit cube into the world, the world back into it, '
          'its way out a unit vector', () {
        final d = onWall(x: 1);
        final out = Float32List(kProjectedDecalFloats);
        d.writeInto(out, 0);
        // The far corner of the box, (0.5, 0.5, 0.5) in it.
        final b = d.box.storage;
        final (px, py, pz) = (
          (b[0] + b[4] + b[8]) * 0.5 + b[12],
          (b[1] + b[5] + b[9]) * 0.5 + b[13],
          (b[2] + b[6] + b[10]) * 0.5 + b[14],
        );
        expect(px, closeTo(1.25, 1e-6));
        expect(py, closeTo(-0.25, 1e-6));
        expect(pz, closeTo(2.9, 1e-6));
        for (var r = 0; r < 3; r++) {
          final o = 16 + r * 4;
          final local =
              out[o] * px + out[o + 1] * py + out[o + 2] * pz + out[o + 3];
          expect(local, closeTo(0.5, 1e-5));
        }
        expect([out[36], out[37], out[38]], [0, 0, -1]);
        expect(d.bounds.min.z, closeTo(2.9, 1e-6));
        expect(d.bounds.max.x, closeTo(1.25, 1e-6));
      });

      test("all in one call after the cut decals: their boxes' far sides, "
          "multiplied in, the depth neither read nor written; the scene's "
          'depth drawn first at full size', () async {
        final scene = Render3DScene()
          ..instances.add(wall)
          ..projectedDecals.addAll([onWall(), onWall(x: 0.8)]);
        final log = await render(scene);
        expect(renderer.stats.projectedDecals, 2);
        expect(depthPasses(log), 1);
        expect(
          log.where((l) => l.startsWith('texture GpuTextureDesc(320x180')),
          isNotEmpty,
          reason: 'the whole of 320 × 180',
        );
        final at = log.indexOf(
          'setPipeline ProjectedDecalVertex+ProjectedDecalFragment',
        );
        expect(
          at,
          greaterThan(log.indexOf('setPipeline ShadowVertex+ShadowFragment')),
        );
        final after = log.sublist(at);
        expect(after, contains('blend multiply'));
        expect(after, contains('depth test:false write:false less'));
        expect(
          after.firstWhere((l) => l.startsWith('cull ')),
          startsWith('cull front'),
        );
        expect(after, contains('texture scene_depth'));
        expect(after.where((l) => l.startsWith('draw ')).first, 'draw 36 x2');
      });

      test('none out of view, with nothing drawn to lie on, or with the '
          'switch off', () async {
        var log = await render(
          Render3DScene()
            ..instances.add(wall)
            ..projectedDecals.add(onWall(z: -50)),
        );
        expect(renderer.stats.projectedDecals, 0);
        expect(depthPasses(log), 0);
        log = await render(Render3DScene()..projectedDecals.add(onWall()));
        expect(renderer.stats.projectedDecals, 0);
        expect(depthPasses(log), 0);
        renderer.projectedDecals = false;
        log = await render(
          Render3DScene()
            ..instances.add(wall)
            ..projectedDecals.add(onWall()),
        );
        expect(renderer.stats.projectedDecals, 0);
        expect(depthPasses(log), 0);
      });

      test('only what lies behind them is drawn into the depth', () async {
        final mesh = (MeshBuilder()..box(-9, -2, 3, -7, 2, 3.2)).build();
        final aside = MeshInstance(
          renderer.uploader.uploadPrimitive(mesh.toPrimitive()),
          wall.material,
          Matrix4.identity(),
        );
        await render(
          Render3DScene()
            ..instances.addAll([wall, aside])
            ..projectedDecals.add(onWall()),
        );
        expect(renderer.stats.depthDrawCalls, 1, reason: 'the wall only');
      });
    });
  });
}
