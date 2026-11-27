// Levels of detail in instance batches, on the null device: each copy at
// the level its own size picks, two while it crosses a line (screen-door
// fades that add up to one), fading out before the batch's reach and its
// cull size; the whole batch at one level when every copy is at it; its
// shadows a level coarser; an impostor once it is made.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
// ignore: implementation_imports
import 'package:just_graphics_engine/src/renderer/batch_lod.dart' show LodPick;

/// A flat 2 × 2 m grid of [n] × [n] quads, its triangles in rows: level 1
/// keeps half of them, level 2 a quarter.
PrimitiveData grid(int n) {
  final v = <double>[];
  for (var y = 0; y <= n; y++) {
    for (var x = 0; x <= n; x++) {
      v.addAll([x / n * 2 - 1, y / n * 2 - 1, 0, 0, 0, -1, 1, 0, 0, 1, x / n, y / n, 1, 1, 1, 1]);
    }
  }
  final i = <int>[];
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final a = y * (n + 1) + x, b = a + n + 1;
      i.addAll([a, b, a + 1, a + 1, b, b + 1]);
    }
  }
  final indices = Uint32List.fromList(i);
  return PrimitiveData(
    vertices: Float32List.fromList(v),
    indices: indices,
    material: 0,
    bounds: Aabb3.minMax(Vector3(-1, -1, 0), Vector3(1, 1, 0)),
    hasTangents: true,
    lods: [
      PrimitiveLod(Uint32List.sublistView(indices, 0, indices.length ~/ 6 * 3)),
      PrimitiveLod(Uint32List.sublistView(indices, 0, indices.length ~/ 12 * 3)),
    ],
  );
}

void main() {
  group('a copy\'s level', () {
    final settings = LodSettings3D();
    final lod = BatchLod(centre: Vector3.zero(), radius: 1, screenSizes: [0.3, 0.1]);
    final pick = LodPick();

    test('by its size: one level away from the lines', () {
      lod.classify(0.5, 5, double.infinity, settings, pick);
      expect([pick.levelA, pick.fadeA, pick.levelB], [0, 0, -1]);
      lod.classify(0.2, 9, double.infinity, settings, pick);
      expect([pick.levelA, pick.levelB], [1, -1]);
      lod.classify(0.05, 40, double.infinity, settings, pick);
      expect([pick.levelA, pick.levelB], [2, -1]);
    });

    test('across a line: both levels, the coarser\'s share growing as it shrinks', () {
      lod.classify(0.3 * 1.05, 6, double.infinity, settings, pick);
      expect([pick.levelA, pick.levelB], [0, 1]);
      expect(pick.fadeA, lessThan(0), reason: 'the finer, its share left out');
      expect(pick.fadeB, closeTo(-pick.fadeA, 1e-9), reason: 'together, each pixel once');
      expect(pick.fadeB, closeTo(0.25, 1e-6));
      lod.classify(0.3 * 0.95, 6, double.infinity, settings, pick);
      expect(pick.fadeB, closeTo(0.75, 1e-6));
      settings.crossFade = false;
      lod.classify(0.3 * 0.95, 6, double.infinity, settings, pick);
      expect([pick.levelA, pick.levelB], [1, -1], reason: 'no fades: it pops');
      settings.crossFade = true;
    });

    test('fading out before its reach and its cull size, gone beyond', () {
      lod.classify(0.5, 95, 100, settings, pick);
      expect(pick.levelA, 0);
      expect(pick.fadeA, closeTo(0.5, 1e-6), reason: 'half of it, at 95 of 100 m');
      lod.classify(0.5, 101, 100, settings, pick);
      expect(pick.levelA, -1);
      final culled = BatchLod(centre: Vector3.zero(), radius: 1, cullScreenSize: 0.01);
      culled.classify(0.0105, 50, double.infinity, settings, pick);
      expect(pick.fadeA, closeTo(0.5, 1e-6));
      culled.classify(0.009, 50, double.infinity, settings, pick);
      expect(pick.levelA, -1);
    });

    test('an impostor once made, below its size; a level forced', () async {
      final slot = ImpostorSlot();
      final far = BatchLod(
        centre: Vector3.zero(),
        radius: 1,
        screenSizes: [0.3, 0.1],
        impostor: slot,
        impostorScreenSize: 0.05,
      );
      far.classify(0.02, 80, double.infinity, settings, pick);
      expect(pick.levelA, 2, reason: 'not made yet: the coarsest mesh');
      slot.impostor = _fakeImpostor(await Renderer3D.create(NullGpuDevice(shaders: rendererNullShaders)));
      far.classify(0.02, 80, double.infinity, settings, pick);
      expect(pick.levelA, far.impostorLevel);
      far.classify(0.05 * 1.05, 80, double.infinity, settings, pick);
      expect([pick.levelA, pick.levelB], [2, far.impostorLevel], reason: 'crossing into it');
      settings.forceLevel = 1;
      far.classify(0.02, 80, double.infinity, settings, pick);
      expect([pick.levelA, pick.levelB], [1, -1]);
      settings.forceLevel = -1;
    });
  });

  group('drawn', () {
    late NullGpuDevice device;
    late Renderer3D renderer;
    late Render3DView view;
    late GpuPrimitive primitive;
    late GpuMaterial material;
    final triangles = 16 * 16 * 2;

    setUp(() async {
      device = NullGpuDevice(shaders: rendererNullShaders);
      renderer = await Renderer3D.create(device);
      view = Render3DView()
        ..width = 640
        ..height = 360;
      view.lookAt(Vector3(0, 0, -20), Vector3(0, 0, 0));
      view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 1000);
      primitive = renderer.uploader.uploadPrimitive(grid(16));
      material = renderer.uploader.material(const Material3DData());
    });

    Future<void> draw(Render3DScene scene) => renderer.render(scene, view, device.createSurface(640, 360));

    /// A batch of copies at each of [zs] (the camera is at z -20).
    (Render3DScene, InstanceBatch) place(List<double> zs, {double reach = double.infinity}) {
      final batch = InstanceBatch(primitive, material)
        ..maxDistance = reach
        ..lod = BatchLod(centre: Vector3.zero(), radius: math.sqrt2, screenSizes: [0.3, 0.1]);
      batch.setInstances([for (final z in zs) Matrix4.translationValues(0, 0, z)]);
      return (Render3DScene()..batches.add(batch), batch);
    }

    test('each copy at its own level, a draw a level', () async {
      renderer.shadows.enabled = false;
      // 5 m (0.49: level 0), 20 m (0.12: level 1), 60 m (0.04: level 2)
      final (scene, _) = place([-15, 0, 40]);
      await draw(scene);
      expect(renderer.stats.lodBatchesSplit, 1);
      expect(renderer.stats.batches, 3);
      expect(renderer.stats.instances, 3);
      expect(renderer.stats.triangles, triangles + triangles ~/ 2 + triangles ~/ 4);
    });

    test('all at one level: the whole batch in one draw, not split', () async {
      renderer.shadows.enabled = false;
      final (scene, _) = place([100, 110, 120]); // all level 2
      await draw(scene);
      expect(renderer.stats.lodBatchesSplit, 0);
      expect(renderer.stats.batches, 1);
      expect(renderer.stats.triangles, 3 * (triangles ~/ 4));
    });

    test('faded out before its reach, gone beyond it', () async {
      renderer.shadows.enabled = false;
      final (scene, _) = place([-15, 18, 40], reach: 40); // 5, 38, 60 m
      await draw(scene);
      expect(renderer.stats.instances, 2);
      expect(renderer.stats.lodFading, 1, reason: 'the one at 38 of 40 m');
    });

    test('its shadows a level coarser, a copy at a time', () async {
      renderer.shadows.cascades = 1;
      final (scene, _) = place([-15, 0, 40]);
      await draw(scene);
      // levels 0, 1, 2 cast at 1, 2, 2: two shadow draws (levels 1 and 2)
      expect(renderer.stats.shadowCasters, 3);
      expect(renderer.stats.shadowDrawCalls, 2);
    });

    test('an impostor batch draws only its impostor\'s copies, once it is made', () async {
      renderer.shadows.enabled = false;
      final slot = ImpostorSlot();
      final lod = BatchLod(
        centre: Vector3.zero(),
        radius: math.sqrt2,
        screenSizes: [0.3, 0.1],
        impostor: slot,
        impostorScreenSize: 0.06,
      );
      final mesh = InstanceBatch(primitive, material)..lod = lod;
      final cards = InstanceBatch(primitive, material)
        ..lod = BatchLod(
          centre: Vector3.zero(),
          radius: math.sqrt2,
          screenSizes: [0.3, 0.1],
          impostor: slot,
          impostorScreenSize: 0.06,
          impostorBatch: true,
        );
      final at = [for (final z in <double>[-15, 80]) Matrix4.translationValues(0, 0, z)];
      mesh.setInstances(at);
      cards.setInstances(at);
      final scene = Render3DScene()..batches.addAll([mesh, cards]);
      await draw(scene);
      expect(renderer.stats.impostors, 0, reason: 'not made yet');
      expect(renderer.stats.instances, 2, reason: 'the far one its coarsest mesh');
      slot.impostor = _fakeImpostor(renderer);
      await draw(scene);
      expect(renderer.stats.impostors, 1);
      expect(renderer.stats.batches, 1, reason: 'the near one its mesh');
      expect(renderer.stats.instances, 2, reason: 'and the far one its card');
      expect(renderer.stats.triangles, triangles + 2);
    });
  });
}

GpuImpostor _fakeImpostor(Renderer3D renderer) {
  final texture = renderer.device.createTexture(const GpuTextureDesc(width: 4, height: 4));
  final quad = renderer.uploader.uploadPrimitive(
    PrimitiveData(
      vertices: Float32List(4 * kVertexFloats),
      indices: Uint32List.fromList([0, 1, 2, 2, 1, 3]),
      material: 0,
      bounds: Aabb3.minMax(Vector3(-1, -1, 0), Vector3(1, 1, 0)),
      hasTangents: false,
    ),
  );
  return GpuImpostor(
    albedo: texture,
    normals: texture,
    frames: 8,
    centre: Vector3.zero(),
    radius: 1,
    quad: quad,
  );
}
