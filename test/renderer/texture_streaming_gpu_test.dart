@Tags(['gpu'])
library;

// Texture mip streaming on a real GPU: a quad's 512-pixel map uploaded
// from 64 pixels down; seen about 175 pixels across its levels from 256
// down are read again and put in; seen from far off for a few frames, back to
// the 64-pixel one; over the budget, dropped at once; a model let go of
// streams no more.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

/// A 1 × 1 m quad facing the camera (−Z), its map [size] pixels with a
/// full chain of levels.
ModelData _quad(int size) {
  final levels = <RgbaImage>[];
  for (var s = size; s >= 1; s ~/= 2) {
    levels.add(RgbaImage(s, s, Uint8List.fromList([for (var i = 0; i < s * s; i++) ...[200, 120, 40, 255]])));
  }
  return ModelData(
    name: 'quad',
    meshes: [
      MeshData('quad', [
        PrimitiveData(
          vertices: Float32List.fromList([
            for (final (x, y) in const [(-0.5, -0.5), (0.5, -0.5), (-0.5, 0.5), (0.5, 0.5)])
              ...[x, y, 0, 0, 0, -1, 1, 0, 0, 1, x + 0.5, y + 0.5, 1, 1, 1, 1],
          ]),
          indices: Uint32List.fromList([0, 2, 1, 1, 2, 3, 0, 1, 2, 1, 3, 2]),
          material: 0,
          bounds: Aabb3.minMax(Vector3(-0.5, -0.5, 0), Vector3(0.5, 0.5, 0)),
          hasTangents: true,
        ),
      ]),
    ],
    materials: const [Material3DData(baseColorTexture: TextureRef(0), unlit: true)],
    textures: const [TextureData(0, SamplerData(minFilter: 9987))],
    images: [ImageData(Uint8List(0), null, 'map', levels: levels)],
    nodes: [NodeData(name: 'quad', local: Matrix4.identity(), children: const [], mesh: 0)],
    roots: const [0],
    lights: const [],
    bounds: Aabb3.minMax(Vector3(-0.5, -0.5, 0), Vector3(0.5, 0.5, 0)),
  );
}

void main() {
  final skip = gpuUnavailableReason();

  test('streamed in when seen big, out when not, out over budget', () async {
    final device = createGpuDevice()!;
    final renderer = await Renderer3D.create(device)
      ..shadows.enabled = false
      ..bloom.enabled = false;
    final streaming = renderer.textureStreaming
      ..enabled = true
      ..startSize = 64
      ..dropAfterFrames = 3;
    var reads = 0;
    final data = _quad(512);
    final model = await renderer.uploader.upload(
      data,
      reload: () async {
        reads++;
        return _quad(512);
      },
    );
    final material = model.materials.single;
    int drawnSize() => material.textures[0].$1.desc.width;
    expect(drawnSize(), 64, reason: 'uploaded from 64 pixels down');
    expect(streaming.textures, hasLength(1));
    expect(material.streamed, hasLength(1));

    final scene = Render3DScene()..addModel(model, Matrix4.identity(), correctAxes: false);
    Future<void> drawFrom(double distance) async {
      final view = Render3DView()
        ..width = 256
        ..height = 256;
      view.lookAt(Vector3(0, 0, -distance), Vector3.zero());
      view.projection.setPerspectiveYDown(math.pi / 3, 1, 0.05, 1000);
      expect(await renderer.render(scene, view, device.createSurface(256, 256)), isTrue);
      await Future<void>.delayed(Duration.zero);
    }

    // near: about 175 pixels across, measured to the near side of its
    // bounds' sphere (sharp rather than blurry)
    await drawFrom(2.5);
    await drawFrom(2.5);
    await drawFrom(2.5);
    expect(drawnSize(), 256, reason: 'the levels the screen asks for');
    expect(streaming.upgrades, 1);
    expect(reads, 1);
    expect(streaming.bigBytes, greaterThan(256 * 256 * 4));

    expect(streaming.release(null), 0, reason: 'needed now: it stays');

    // far: a few pixels; after three frames back to the small one
    for (var i = 0; i < 6; i++) {
      await drawFrom(300);
    }
    expect(drawnSize(), 64);
    expect(streaming.downgrades, 1);

    // over the budget: in, then straight out
    streaming.budgetBytes = 1000;
    await drawFrom(2.5);
    await drawFrom(2.5);
    await drawFrom(2.5);
    expect(drawnSize(), 64, reason: 'no room for its big levels');
    expect(streaming.bigCount, 0);
    expect(reads, 1, reason: 'not read again for nothing');

    streaming.removeModel(model);
    expect(streaming.textures, isEmpty);
  }, skip: skip);
}
