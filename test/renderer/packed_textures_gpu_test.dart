@Tags(['gpu'])
library;

// Textures packed in blocks (ETC2, BC7) on a real GPU: each format the
// device says it samples draws as the plain pixels do, as colour (sRGB)
// and as numbers, at every mip level — those below a block's 4 pixels and
// those of whole-block sizes whose levels aren't.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

/// [width] × [height] pixels of a soft picture: each corner its own colour.
RgbaImage _picture(int width, int height, {bool alpha = false}) {
  final out = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final u = (x + 0.5) / width, v = (y + 0.5) / height, at = (y * width + x) * 4;
      out[at] = (40 + 180 * u).round();
      out[at + 1] = (60 + 150 * v).round();
      out[at + 2] = (200 - 140 * u).round();
      out[at + 3] = alpha ? (60 + 190 * v).round() : 255;
    }
  }
  return RgbaImage(width, height, out);
}

/// A square 5 m in front of the camera, [half] metres each way, the picture
/// once across it.
PrimitiveData _quad(double half) => PrimitiveData(
  vertices: Float32List.fromList([
    for (final (x, y) in const [(-1, -1), (1, -1), (-1, 1), (1, 1)])
      ...[x * half, y * half, 5, 0, 0, -1, 1, 0, 0, 1, (x + 1) / 2, (y + 1) / 2, 1, 1, 1, 1],
  ]),
  indices: Uint32List.fromList([0, 1, 2, 1, 3, 2]),
  material: null,
  bounds: Aabb3.minMax(Vector3(-half, -half, 5), Vector3(half, half, 5)),
  hasTangents: true,
);

void main() {
  final skip = gpuUnavailableReason();

  /// A panel with [levels] as its colour map, [cover] of the frame across.
  Future<RgbaPixels> draw(
    GpuDevice device,
    Renderer3D renderer,
    List<LevelImage> levels, {
    required bool srgb,
    required double cover,
    bool blend = false,
  }) async {
    final material = renderer.uploader.material(
      Material3DData(unlit: true, doubleSided: true, alphaMode: blend ? AlphaMode.blend : AlphaMode.opaque),
      baseColor: (renderer.uploader.textureOf(levels, srgb: srgb), GpuSampler.linearClamp),
    );
    final scene = Render3DScene();
    scene.environment
      ..sky = false
      ..clearColor = (0.1, 0.1, 0.1);
    final half = 5 * math.tan(math.pi / 6) * cover;
    scene.instances.add(
      MeshInstance(
        renderer.uploader.uploadPrimitive(
          _quad(half),
        ),
        material,
        Matrix4.identity(),
      ),
    );
    final view = Render3DView()
      ..width = 64
      ..height = 64;
    view.lookAt(Vector3.zero(), Vector3(0, 0, 1));
    view.projection.setPerspectiveYDown(math.pi / 3, 1, 0.1, 100);
    final surface = device.createSurface(64, 64);
    expect(await renderer.render(scene, view, surface), isTrue);
    return readPixels(surface.image!);
  }

  for (final format in BlockFormat.values) {
    test('${format.name}: as its pixels unpacked, at every level', () async {
      final device = createGpuDevice()!;
      final renderer = await Renderer3D.create(device)
        ..shadows.enabled = false
        ..bloom.enabled = false;
      final family = format == BlockFormat.bc7 ? GpuCompression.bc : GpuCompression.etc2;
      // ignore: avoid_print
      print('${device.caps} srgbDecode ${device.srgbDecode}');
      if (!device.caps.compression.contains(family)) {
        markTestSkipped('This GPU does not sample ${family.name}.');
        return;
      }
      final alpha = format != BlockFormat.etc2Rgb;
      for (final (width, height) in const [(64, 64), (20, 12), (4, 128)]) {
        for (final srgb in [true, false]) {
          final made = await buildMips(_picture(width, height, alpha: alpha), srgb: srgb);
          final packed = [for (final l in made) PackedImage.of(l, format, perceptual: srgb)];
          // What the packing keeps of them: the GPU is to read just that.
          final plain = [for (final l in packed) l.unpacked()];
          for (final cover in [1.0, 0.25, 0.06]) {
            final a = await draw(device, renderer, plain, srgb: srgb, cover: cover, blend: alpha);
            final b = await draw(device, renderer, packed, srgb: srgb, cover: cover, blend: alpha);
            for (final (x, y) in const [(0.5, 0.5), (0.3, 0.3), (0.7, 0.3), (0.3, 0.7), (0.7, 0.7)]) {
              final fx = 0.5 + (x - 0.5) * cover, fy = 0.5 + (y - 0.5) * cover;
              expect(
                colorClose(a.atFraction(fx, fy), b.atFraction(fx, fy), tolerance: 4),
                isTrue,
                reason:
                    '$width × $height, ${srgb ? 'colour' : 'numbers'}, $cover of the frame, at ($x, $y): '
                    'plain ${a.atFraction(fx, fy)}, packed ${b.atFraction(fx, fy)}',
              );
            }
          }
        }
      }
    }, skip: skip);
  }
}
