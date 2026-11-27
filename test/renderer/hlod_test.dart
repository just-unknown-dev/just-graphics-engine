// HLOD clusters in the renderer, on the null device: near, a cluster's
// members are drawn; far, its proxy alone; between, both, screen-door
// dithered the two ways; a region's proxy stands for its cells (members
// and proxies); hidden members cast no shadow, a shown proxy does; a
// cluster switched off draws its members.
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
    renderer = await Renderer3D.create(device)..shadows.enabled = false;
    view = Render3DView()
      ..width = 640
      ..height = 360;
    view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 5000);
    final box = OccluderMesh.box(Vector3(-0.5, -0.5, -0.5), Vector3(0.5, 0.5, 0.5));
    final v = <double>[];
    for (var k = 0; k < 8; k++) {
      v.addAll([box.positions[k * 3], box.positions[k * 3 + 1], box.positions[k * 3 + 2], 0, 0, -1, 1, 0, 0, 1, 0, 0, 1, 1, 1, 1]);
    }
    cube = renderer.uploader.uploadPrimitive(
      PrimitiveData(
        vertices: Float32List.fromList(v),
        indices: box.indices,
        material: 0,
        bounds: Aabb3.minMax(Vector3(-0.5, -0.5, -0.5), Vector3(0.5, 0.5, 0.5)),
        hasTangents: true,
      ),
    );
    material = renderer.uploader.material(const Material3DData());
  });

  Future<void> drawFrom(Render3DScene scene, double distance) {
    view.lookAt(Vector3(16, -2, -distance), Vector3(16, -2, 16));
    return renderer.render(scene, view, device.createSurface(640, 360));
  }

  MeshInstance at(double x, double z) => MeshInstance(cube, material, Matrix4.translationValues(x, 0, z));

  /// A 32 m cell of [n] × [n] cubes, its proxy one big cube; [parent]'s
  /// proxy standing for it farther still.
  (HlodCluster, List<MeshInstance>, MeshInstance) cell(Render3DScene scene, double ox, {HlodCluster? parent, int n = 4}) {
    final members = [
      for (var i = 0; i < n; i++)
        for (var j = 0; j < n; j++) at(ox + 4 + i * 8, 4 + j * 8.0),
    ];
    final proxy = MeshInstance(cube, material, Matrix4.identity()..setFromTrs(Vector3(ox + 16, 0, 16), Quaternion.identity(), Vector3(28, 1, 28)));
    final cluster = HlodCluster(
      proxy: [proxy],
      members: members,
      bounds: Aabb3.minMax(Vector3(ox, -1, 0), Vector3(ox + 32, 1, 32)),
      screenSize: 0.3,
      parent: parent,
    );
    scene
      ..instances.addAll([...members, proxy])
      ..hlodClusters.add(cluster);
    return (cluster, members, proxy);
  }

  test('near: its members; far: its proxy alone; between: both, dithered', () async {
    renderer.lod.crossFade = false;
    final scene = Render3DScene();
    final (cluster, members, proxy) = cell(scene, 0);
    await drawFrom(scene, 10); // near
    expect(renderer.stats.instances, 16);
    expect(renderer.stats.hlodProxies, 0);
    await drawFrom(scene, 300); // ~0.15: far
    expect(cluster.toward, 1);
    expect(renderer.stats.instances, 1, reason: 'the proxy alone');
    expect(renderer.stats.hlodHidden, 16);

    renderer.lod.crossFade = true;
    cluster.reset();
    await drawFrom(scene, 10);
    cluster.fadeSeconds = 10; // a slow fade, caught halfway
    await drawFrom(scene, 300);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await drawFrom(scene, 300);
    expect(cluster.toward, inExclusiveRange(0, 1));
    expect(renderer.stats.instances, 17, reason: 'members and proxy');
    expect(proxy.lodFade, greaterThan(0), reason: 'the proxy coming in');
    expect(members.first.lodFade, closeTo(-proxy.lodFade, 1e-9), reason: 'the members going: the other pixels');
  });

  test('a region\'s proxy stands for its cells, theirs and their members', () async {
    renderer.lod.crossFade = false;
    final scene = Render3DScene();
    final regionProxy = MeshInstance(cube, material, Matrix4.identity()..setFromTrs(Vector3(32, 0, 16), Quaternion.identity(), Vector3(60, 1, 28)));
    final inRegion = <MeshInstance>[];
    final region = HlodCluster(
      proxy: [regionProxy],
      members: inRegion,
      bounds: Aabb3.minMax(Vector3(0, -1, 0), Vector3(64, 1, 32)),
      screenSize: 0.12,
      level: 2,
    );
    scene
      ..instances.add(regionProxy)
      ..hlodClusters.add(region);
    // a region stands for every member of its cells
    inRegion
      ..addAll(cell(scene, 0, parent: region).$2)
      ..addAll(cell(scene, 32, parent: region).$2);
    await drawFrom(scene, 300); // cells far, the region not yet
    expect(renderer.stats.instances, 2, reason: 'two cell proxies');
    await drawFrom(scene, 2000); // the region far too
    expect(renderer.stats.instances, 1, reason: 'the region\'s proxy alone');
    expect(renderer.stats.hlodHidden, 32);
  });

  test('hidden members cast no shadow, a shown proxy does; off, the members', () async {
    renderer.lod.crossFade = false;
    renderer.shadows
      ..enabled = true
      ..cascades = 1
      ..distance = 3000;
    final scene = Render3DScene();
    final (cluster, _, _) = cell(scene, 0);
    await drawFrom(scene, 300);
    expect(renderer.stats.shadowCasters, 1);
    cluster.enabled = false;
    await drawFrom(scene, 300);
    expect(renderer.stats.instances, 16);
    expect(renderer.stats.hlodProxies, 0);
  });
}
