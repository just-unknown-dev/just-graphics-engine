// Instances that stay where they are: drawn, culled, sorted, shadowed and
// given their level of detail just as the scene's moving ones are, but gone
// through only when a view comes upon them; moved only when told.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';

PrimitiveData _quad({List<PrimitiveLod> lods = const []}) {
  final v = <double>[];
  for (final (x, y, z) in const [(-0.5, -0.5, -0.5), (0.5, -0.5, -0.5), (0.5, 0.5, -0.5), (-0.5, 0.5, -0.5)]) {
    v.addAll([x, y, z, 0, 0, -1, 1, 0, 0, 1, 0, 0, 1, 1, 1, 1]);
  }
  return PrimitiveData(
    vertices: Float32List.fromList(v),
    indices: Uint32List.fromList([0, 1, 2, 0, 2, 3]),
    material: 0,
    bounds: Aabb3.minMax(Vector3(-0.5, -0.5, -0.5), Vector3(0.5, 0.5, 0.5)),
    hasTangents: true,
    lods: lods,
  );
}

void main() {
  late NullGpuDevice device;
  late Renderer3D renderer;
  late Render3DView view;
  late List<GpuPrimitive> shapes;
  late List<GpuMaterial> materials;

  setUp(() async {
    device = NullGpuDevice(shaders: rendererNullShaders);
    renderer = await Renderer3D.create(device);
    view = Render3DView()
      ..width = 640
      ..height = 360;
    view.lookAt(Vector3(0, -2, -50), Vector3(0, 0, 0));
    view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 200);
    shapes = [for (var i = 0; i < 3; i++) renderer.uploader.uploadPrimitive(_quad())];
    materials = [
      renderer.uploader.material(const Material3DData()),
      renderer.uploader.material(const Material3DData(baseColor: (1, 0, 0, 1))),
      renderer.uploader.material(const Material3DData(alphaMode: AlphaMode.mask)),
      renderer.uploader.material(const Material3DData(baseColor: (1, 1, 1, 0.5), alphaMode: AlphaMode.blend)),
    ];
  });

  Future<void> draw(Render3DScene scene) => renderer.render(scene, view, device.createSurface(640, 360));

  /// What a frame of [scene] came to.
  Future<List<int>> frame(Render3DScene scene) async {
    await draw(scene);
    final s = renderer.stats;
    return [s.instances, s.culled, s.drawCalls, s.shadowDrawCalls, s.shadowCasters, s.triangles, s.lodCulled];
  }

  // Some of them mirrored.
  Matrix4 somewhere(math.Random r) =>
      Matrix4.translationValues(r.nextDouble() * 240 - 120, r.nextDouble() * 10 - 5, r.nextDouble() * 240 - 120)
        ..rotateY(r.nextDouble() * 6)
        ..multiply(Matrix4.diagonal3Values(r.nextInt(5) == 0 ? -1 : 1, 1, 1 + r.nextDouble()));

  MeshInstance instance(math.Random r) =>
      MeshInstance(shapes[r.nextInt(3)], materials[r.nextInt(4)], somewhere(r))..castShadows = r.nextInt(3) != 0;

  test('a frame of stills is the frame of the same things as moving ones', () async {
    final moving = Render3DScene(), still = Render3DScene();
    final a = math.Random(7), b = math.Random(7);
    moving.instances.addAll([for (var i = 0; i < 1200; i++) instance(a)]);
    still.stills.addAll([for (var i = 0; i < 1200; i++) instance(b)]);
    final seenMoving = await frame(moving);
    final seenStill = await frame(still);
    expect(seenMoving.first, greaterThan(100));
    expect(seenMoving[4], greaterThan(20));
    expect(seenStill, seenMoving);

    // half and half
    final both = Render3DScene();
    final c = math.Random(7);
    for (var i = 0; i < 1200; i++) {
      final it = instance(c);
      i.isEven ? both.stills.add(it) : both.instances.add(it);
    }
    expect(await frame(both), seenMoving);
  });

  test('told that one moved, was hidden or taken out, the next frame has it', () async {
    renderer.shadows.enabled = false;
    final scene = Render3DScene();
    final it = MeshInstance(shapes[0], materials[0], Matrix4.identity());
    final other = MeshInstance(shapes[0], materials[1], Matrix4.translationValues(3, 0, 0));
    scene.stills.addAll([it, other]);
    await draw(scene);
    expect(renderer.stats.instances, 2);

    // hidden and shown: no telling
    it.visible = false;
    await draw(scene);
    expect(renderer.stats.instances, 1);
    expect(renderer.stats.culled, 0, reason: 'what is not drawn is not culled');
    it.visible = true;
    it.shadowOnly = true;
    await draw(scene);
    expect(renderer.stats.instances, 1);
    it.shadowOnly = false;

    // moved out of view, and back
    final version = scene.stills.version;
    it.world.setTranslationRaw(0, 0, -400);
    scene.stills.changed(it);
    expect(scene.stills.version, greaterThan(version));
    await draw(scene);
    expect(renderer.stats.instances, 1);
    expect(renderer.stats.culled, 1);
    it.world.setTranslationRaw(1, 0, 0);
    scene.stills.changed(it);
    await draw(scene);
    expect(renderer.stats.instances, 2);

    expect(scene.stills.contains(it), isTrue);
    expect(scene.stills.remove(it), isTrue);
    expect(scene.stills.remove(it), isFalse);
    expect(scene.stills, [other]);
    await draw(scene);
    expect(renderer.stats.instances, 1);

    // into another scene, now that it is out of this one
    final next = Render3DScene()..stills.add(it);
    await draw(next);
    expect(renderer.stats.instances, 1);
    scene.stills.clear();
    expect(scene.stills, isEmpty);
    await draw(scene);
    expect(renderer.stats.instances, 0);
    expect(renderer.stats.culled, 0);
  });

  test('the origin shifts: all of them with it, the view too, the same frame', () async {
    final scene = Render3DScene();
    final r = math.Random(3);
    scene.stills.addAll([for (var i = 0; i < 400; i++) instance(r)]);
    final before = await frame(scene);
    final by = Vector3(1024, 0, -2048);
    scene.stills.shift(by);
    view.lookAt(Vector3(0, -2, -50) - by, Vector3(0, 0, 0) - by);
    final after = await frame(scene);
    expect(after.take(3), before.take(3));
    // found by a box where they are now
    final found = <MeshInstance>{};
    scene.stills.queryBox(
      Aabb3.minMax(Vector3(-1e4, -1e4, -1e4), Vector3(1e4, 1e4, 1e4)),
      found.add,
    );
    expect(found, hasLength(400));
  });

  test('a model of stills takes its level when a view comes upon it', () async {
    renderer.shadows.enabled = false;
    renderer.lod.crossFade = true;
    final detailed = renderer.uploader.uploadPrimitive(
      _quad(lods: [PrimitiveLod(Uint32List.fromList([0, 1, 2]), error: 0.01)]),
    );
    const info = ModelLodInfo(screenSizes: [0.1]);
    final near = LodGroup(info), far = LodGroup(info), behind = LodGroup(info);
    final scene = Render3DScene();
    MeshInstance of(LodGroup group, double z) =>
        MeshInstance(detailed, materials[0], Matrix4.translationValues(0, 0, z))..lod = group;
    final close = of(near, -45);
    scene.stills.addAll([close, of(far, 60), of(behind, -90)]);
    await draw(scene);
    expect((near.level, far.level), (0, 1));
    expect(renderer.stats.triangles, 3);
    expect(renderer.stats.lodLevels.take(2), [1, 1], reason: 'the one behind is not asked');

    // the near one goes far: its bounds follow, its level fades
    close.world.setTranslationRaw(0, 0, 50);
    scene.stills.changed(close);
    await draw(scene);
    expect(near.level, 1);
    expect(near.fading, isTrue);
    expect(renderer.stats.instances, 3, reason: 'the level going, the level coming, the far one');
  });

  test('hidden and masked stills cast as moving ones do', () async {
    final scene = Render3DScene();
    scene.stills.addAll([
      MeshInstance(shapes[0], materials[0], Matrix4.translationValues(0, 0, -40)),
      MeshInstance(shapes[0], materials[2], Matrix4.translationValues(2, 0, -40)),
      MeshInstance(shapes[1], materials[0], Matrix4.translationValues(4, 0, -40))..shadowOnly = true,
      MeshInstance(shapes[1], materials[0], Matrix4.translationValues(6, 0, -40))..castShadows = false,
    ]);
    await draw(scene);
    expect(renderer.stats.instances, 3);
    final casters = renderer.stats.shadowCasters;
    scene.instances.addAll([...scene.stills]);
    scene.stills.clear();
    await draw(scene);
    expect(renderer.stats.instances, 3);
    expect(renderer.stats.shadowCasters, casters);
    expect(casters, greaterThanOrEqualTo(3));
  });
}
