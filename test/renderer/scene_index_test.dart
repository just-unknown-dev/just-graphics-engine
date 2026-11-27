// The renderer's spatial index of a scene: it follows the scene's lists
// however they change — instances added, moved, hidden, taken out — and a
// frame draws exactly what testing every instance against the frustum
// would.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';

void main() {
  late NullGpuDevice device;
  late Renderer3D renderer;
  late Render3DView view;
  late GpuPrimitive cube;
  late GpuMaterial material;

  setUp(() async {
    device = NullGpuDevice(shaders: rendererNullShaders);
    renderer = await Renderer3D.create(device);
    renderer.shadows.enabled = false;
    view = Render3DView()
      ..width = 640
      ..height = 360;
    view.lookAt(Vector3(0, -2, -50), Vector3(0, 0, 0));
    view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 200);
    final v = <double>[];
    for (final (x, y, z) in const [(-0.5, -0.5, -0.5), (0.5, -0.5, -0.5), (0.5, 0.5, -0.5), (-0.5, 0.5, -0.5)]) {
      v.addAll([x, y, z, 0, 0, -1, 1, 0, 0, 1, 0, 0, 1, 1, 1, 1]);
    }
    cube = renderer.uploader.uploadPrimitive(
      PrimitiveData(
        vertices: Float32List.fromList(v),
        indices: Uint32List.fromList([0, 1, 2, 0, 2, 3]),
        material: 0,
        bounds: Aabb3.minMax(Vector3(-0.5, -0.5, -0.5), Vector3(0.5, 0.5, 0.5)),
        hasTangents: true,
      ),
    );
    material = renderer.uploader.material(const Material3DData());
  });

  Future<void> draw(Render3DScene scene) => renderer.render(scene, view, device.createSurface(640, 360));

  int expected(Render3DScene scene) {
    final frustum = Frustum()..setFromViewProjection(Matrix4.identity()..setProduct(view.projection, view.view));
    return scene.instances.where((i) => i.visible && frustum.intersectsAabb(i.bounds)).length;
  }

  test('a frame draws what the frustum holds, however the scene changes', () async {
    final r = math.Random(4);
    final scene = Render3DScene();
    MeshInstance at() => MeshInstance(
      cube,
      material,
      Matrix4.translationValues(r.nextDouble() * 400 - 200, r.nextDouble() * 10 - 5, r.nextDouble() * 400 - 200),
    );
    scene.instances.addAll([for (var i = 0; i < 1500; i++) at()]);
    await draw(scene);
    expect(renderer.stats.instances, expected(scene));
    expect(renderer.stats.culled, 1500 - expected(scene));

    // moved, hidden, taken out, added — as the lists change, no one told
    for (var i = 0; i < 1500; i += 4) {
      scene.instances[i].setWorld(Matrix4.translationValues(r.nextDouble() * 60 - 30, 0, r.nextDouble() * 60 - 30));
    }
    for (var i = 1; i < 1500; i += 9) {
      scene.instances[i].visible = false;
    }
    scene.instances
      ..removeRange(1000, 1200)
      ..addAll([for (var i = 0; i < 300; i++) at()]);
    await draw(scene);
    expect(renderer.stats.instances, expected(scene));

    // in place, then told
    final moved = scene.instances[2];
    moved.world.setFrom(Matrix4.translationValues(0, 0, 0));
    moved.markMoved();
    await draw(scene);
    expect(renderer.stats.instances, expected(scene));

    // another scene drawn by the same renderer keeps its own index
    final other = Render3DScene()..instances.add(MeshInstance(cube, material, Matrix4.identity()));
    await draw(other);
    expect(renderer.stats.instances, 1);
    scene.instances.clear();
    await draw(scene);
    expect(renderer.stats.instances, 0);
  });
}
