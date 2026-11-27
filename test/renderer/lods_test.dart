// Levels of detail on the null device: a model's instances drawn at the
// level its size on screen picks (each level the same vertices with fewer
// triangles), a margin before it goes back to a finer one, culled when too
// small or too far, cross-fading (both levels drawn a moment) or popping,
// its shadow a level coarser and none when it is tiny; and levels kept
// through cooking.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';

/// A flat 2 × 2 m grid of [n] × [n] quads facing -Z, its triangles in rows:
/// level 1 keeps the first half of them, level 2 a quarter.
PrimitiveData grid(int n) {
  final v = <double>[];
  for (var y = 0; y <= n; y++) {
    for (var x = 0; x <= n; x++) {
      // position, normal, tangent, uv, colour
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
      PrimitiveLod(Uint32List.sublistView(indices, 0, indices.length ~/ 6 * 3), error: 0.01),
      PrimitiveLod(Uint32List.sublistView(indices, 0, indices.length ~/ 12 * 3), error: 0.05),
    ],
  );
}

void main() {
  late NullGpuDevice device;
  late Renderer3D renderer;
  late Render3DView view;
  late GpuPrimitive primitive;
  late GpuMaterial material;
  const info = ModelLodInfo(screenSizes: [0.3, 0.1], cullScreenSize: 0.02, transition: LodTransition.pop);
  final triangles = 16 * 16 * 2;

  setUp(() async {
    device = NullGpuDevice(shaders: rendererNullShaders);
    renderer = await Renderer3D.create(device);
    view = Render3DView()
      ..width = 640
      ..height = 360;
    view.lookAt(Vector3(0, 0, -20), Vector3.zero());
    view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 1000);
    primitive = renderer.uploader.uploadPrimitive(grid(16));
    material = renderer.uploader.material(const Material3DData());
  });

  /// A scene of one model: the grid at [z] (the camera is at z -20).
  (Render3DScene, MeshInstance, LodGroup) place(double z, {ModelLodInfo? lods = info}) {
    final group = LodGroup(lods);
    final instance = MeshInstance(primitive, material, Matrix4.translationValues(0, 0, z))..lod = group;
    return (Render3DScene()..instances.add(instance), instance, group);
  }

  Future<void> draw(Render3DScene scene) => renderer.render(scene, view, device.createSurface(640, 360));

  /// The grid's size on screen at distance [d]: its bounding sphere's
  /// diameter as a share of the view's height (60°).
  double sizeAt(double d) => math.sqrt2 * (1 / math.tan(math.pi / 6)) / d;

  test('the level its size picks, with fewer triangles at each', () async {
    renderer.shadows.enabled = false;
    final (scene, instance, group) = place(-15); // 5 m away
    await draw(scene);
    expect(group.level, 0);
    expect(renderer.stats.triangles, triangles);

    instance.setWorld(Matrix4.translationValues(0, 0, 0)); // 20 m: 0.12
    await draw(scene);
    expect(group.screenSize, closeTo(sizeAt(20), 1e-3));
    expect(group.level, 1);
    expect(renderer.stats.triangles, triangles ~/ 2);
    expect(renderer.stats.lodLevels[1], 1);

    instance.setWorld(Matrix4.translationValues(0, 0, 40)); // 60 m: 0.04
    await draw(scene);
    expect(group.level, 2);
    expect(renderer.stats.triangles, triangles ~/ 4);

    instance.setWorld(Matrix4.translationValues(0, 0, 180)); // 200 m: 0.012
    await draw(scene);
    expect(group.culled, isTrue);
    expect(renderer.stats.instances, 0);
    expect(renderer.stats.lodCulled, 1);
  });

  test('back to a finer level only a margin bigger: no flicker on the line', () async {
    renderer.shadows.enabled = false;
    final (scene, instance, group) = place(0);
    final atLine = 1 / (0.1 / (math.sqrt2 * (1 / math.tan(math.pi / 6)))); // distance where it is 0.1
    instance.setWorld(Matrix4.translationValues(0, 0, atLine + 1 - 20)); // just under 0.1
    await draw(scene);
    expect(group.level, 2);
    instance.setWorld(Matrix4.translationValues(0, 0, atLine * 0.95 - 20)); // 0.105: within the 10% margin
    await draw(scene);
    expect(group.level, 2, reason: 'held');
    instance.setWorld(Matrix4.translationValues(0, 0, atLine * 0.85 - 20)); // 0.118
    await draw(scene);
    expect(group.level, 1);
  });

  test('a cross-fade draws both levels a moment, then the new one alone', () async {
    renderer.shadows.enabled = false;
    final (scene, instance, group) = place(-15, lods: const ModelLodInfo(screenSizes: [0.3, 0.1], fadeSeconds: 0.1));
    await draw(scene);
    instance.setWorld(Matrix4.translationValues(0, 0, 0));
    await draw(scene);
    expect(group.level, 1);
    expect(group.fromLevel, 0);
    expect(renderer.stats.lodFading, 1);
    expect(renderer.stats.instances, 2, reason: 'the level going and the level coming');
    expect(renderer.stats.triangles, triangles + triangles ~/ 2);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await draw(scene);
    expect(group.fading, isFalse);
    expect(renderer.stats.instances, 1);
    expect(renderer.stats.triangles, triangles ~/ 2);
  });

  test('forced levels, a bias and a cap', () async {
    renderer.shadows.enabled = false;
    final (scene, _, group) = place(-15);
    renderer.lod.forceLevel = 2;
    await draw(scene);
    expect(group.level, 2);
    renderer.lod
      ..forceLevel = -1
      ..maxLevel = 1;
    group.forcedLevel = 2;
    await draw(scene);
    expect(group.level, 1, reason: 'capped');
    group.forcedLevel = -1;
    renderer.lod
      ..maxLevel = 64
      ..bias = 0.1; // a tenth as big: level 2
    await draw(scene);
    expect(group.level, 2);
  });

  test('a far model is not drawn; its shadow is coarser, and none when it is tiny', () async {
    final (scene, instance, group) = place(-15);
    group.drawDistance = 50;
    await draw(scene);
    expect(group.shadowLevel(renderer.lod), 1, reason: 'a level coarser');
    expect(renderer.stats.shadowCasters, greaterThan(0));
    instance.setWorld(Matrix4.translationValues(0, 0, 40)); // 60 m
    await draw(scene);
    expect(group.culled, isTrue);
    expect(renderer.stats.instances, 0);
    group.drawDistance = double.infinity;
    renderer.lod.shadowScreenSize = 0.05; // 0.04 is too small to cast
    await draw(scene);
    expect(group.culled, isFalse);
    expect(group.shadowLevel(renderer.lod), -1);
    expect(renderer.stats.lodShadowsDropped, greaterThan(0));
  });

  test('a model with no levels is drawn whole, and still culled by size', () async {
    renderer.shadows.enabled = false;
    final (scene, instance, group) = place(-15, lods: null);
    group
      ..cullScreenSize = 0.05
      ..transition = LodTransition.pop;
    await draw(scene);
    expect(renderer.stats.triangles, triangles);
    instance.setWorld(Matrix4.translationValues(0, 0, 40));
    await draw(scene);
    expect(group.culled, isTrue);
  });

  test('a model fades away at its draw distance, then is culled; and fades back', () async {
    renderer.shadows.enabled = false;
    final (scene, instance, group) = place(-15, lods: const ModelLodInfo(screenSizes: [0.3, 0.1], fadeSeconds: 0.1));
    group.drawDistance = 50;
    await draw(scene);
    expect(group.presence, 1);
    instance.setWorld(Matrix4.translationValues(0, 0, 40)); // 60 m
    await draw(scene);
    expect(group.culled, isFalse, reason: 'fading away');
    expect(group.fadingAway, isTrue);
    expect(renderer.stats.instances, 1);
    expect(renderer.stats.lodFading, 1);
    expect(instance.lodFade, inInclusiveRange(1e-3, 1), reason: 'a share of it, dithered');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await draw(scene);
    expect(group.culled, isTrue);
    expect(renderer.stats.instances, 0);
    // a little nearer than the line: still gone (the margin)
    instance.setWorld(Matrix4.translationValues(0, 0, 28)); // 48 m
    await draw(scene);
    expect(group.culled, isTrue, reason: 'within the margin');
    instance.setWorld(Matrix4.translationValues(0, 0, 0)); // 20 m
    await draw(scene);
    expect(group.culled, isFalse);
    expect(group.fadingAway, isTrue, reason: 'fading back in');
    expect(group.fading, isFalse, reason: 'no level cross-fade on top');
  });

  test('levels go through cooking', () {
    final p = grid(4);
    final data = ModelData(
      name: 'grid',
      meshes: [
        MeshData('grid', [p]),
      ],
      materials: const [Material3DData()],
      textures: const [],
      images: const [],
      nodes: [NodeData(name: 'grid', local: Matrix4.identity(), children: const [], mesh: 0)],
      roots: const [0],
      lights: const [],
      bounds: p.bounds,
      lods: info,
    );
    final read = CookedModel.read(CookedModel.write(data));
    final q = read.meshes.single.primitives.single;
    expect(q.lods, hasLength(2));
    expect(q.lods[0].indices, p.lods[0].indices);
    expect(q.lods[1].error, closeTo(0.05, 1e-9));
    expect(read.lods!.screenSizes, info.screenSizes);
    expect(read.lods!.cullScreenSize, info.cullScreenSize);
    expect(read.lods!.transition, LodTransition.pop);
  });

  test('import settings keep their levels', () {
    const settings = ModelImportSettings(lods: ModelLodSettings.character);
    final back = ModelImportSettings.fromJson(settings.toJson());
    expect(back.lods, ModelLodSettings.character);
    expect(settings.isDefault, isFalse);
  });
}
