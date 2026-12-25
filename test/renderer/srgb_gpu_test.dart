@Tags(['gpu'])
library;

// Colour maps hold sRGB. Where the GPU decodes it as it samples (the test
// harness's backend on a desktop) and where it doesn't, so the shaders do
// (GpuDevice.srgbDecode false, as Renderer3D.create finds on Impeller's
// OpenGL ES: the Windows app), the same scenes draw the same: a colour map
// against the factor it stands for, an emissive map, a layered material's
// four layers, a projected decal, a particle with a texture of its own.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

const _size = 96;

/// A 4 × 4 texture of one sRGB colour.
GpuTexture _solid(GpuDevice device, int r, int g, int b) {
  final t = device.createTexture(
    const GpuTextureDesc(width: 4, height: 4, format: GpuFormat.rgba8Srgb, storage: GpuStorage.host),
  );
  t.upload(Uint8List.fromList([for (var i = 0; i < 16; i++) ...[r, g, b, 255]]).buffer.asByteData());
  return t;
}

double _linear(int c) => c / 255 <= 0.04045 ? c / 255 / 12.92 : math.pow((c / 255 + 0.055) / 1.055, 2.4).toDouble();

/// A box facing the camera from x0 to x1 (and y0 to y1) at z = 5.
MeshInstance _panel(Renderer3D renderer, GpuMaterial material, double x0, double x1, {double y0 = -1, double y1 = 1}) =>
    MeshInstance(
      renderer.uploader.uploadPrimitive((MeshBuilder()..box(x0, y0, 5, x1, y1, 5.2)).build().toPrimitive()),
      material,
      Matrix4.identity(),
    );

void main() {
  final skip = gpuUnavailableReason();

  /// What [fill] puts in a scene, drawn by a renderer of its own whose
  /// GPU decodes sRGB as it samples, or (with [shaders]) whose shaders do.
  Future<RgbaPixels> draw(void Function(Renderer3D renderer, Render3DScene scene) fill, {required bool shaders}) async {
    final device = createGpuDevice()!;
    final renderer = await Renderer3D.create(device);
    // Run on a phone with OpenGL ES, the shaders decode both times.
    if (device.caps.api != GpuApi.openGles) {
      expect(device.srgbDecode, isTrue, reason: 'the GPU decodes as it samples: the start-up check says so');
    }
    if (shaders) device.srgbDecode = false;
    renderer
      ..shadows.enabled = false
      ..bloom.enabled = false;
    final scene = Render3DScene();
    scene.environment
      ..sky = false
      ..clearColor = (0.02, 0.02, 0.02);
    fill(renderer, scene);
    final view = Render3DView()
      ..width = _size
      ..height = _size;
    view.lookAt(Vector3.zero(), Vector3(0, 0, 1));
    view.projection.setPerspectiveYDown(math.pi / 3, 1, 0.1, 100);
    final surface = device.createSurface(_size, _size);
    expect(await renderer.render(scene, view, surface), isTrue);
    return readPixels(surface.image!);
  }

  /// [fill] drawn both ways: the same at each of [points] (fractions of
  /// the frame), within a step or two of rounding.
  Future<(RgbaPixels, RgbaPixels)> both(
    void Function(Renderer3D renderer, Render3DScene scene) fill,
    List<(double, double)> points,
  ) async {
    final gpu = await draw(fill, shaders: false);
    final shaders = await draw(fill, shaders: true);
    for (final (x, y) in points) {
      final a = gpu.atFraction(x, y), b = shaders.atFraction(x, y);
      expect(colorClose(a, b, tolerance: 3), isTrue, reason: 'at ($x, $y): the GPU decoding $a, the shaders $b');
    }
    return (gpu, shaders);
  }

  test('a colour map draws as the factor it stands for; an emissive map the same', () async {
    final (gpu, shaders) = await both((renderer, scene) {
      final device = renderer.device;
      final mapped = renderer.uploader.material(
        const Material3DData(unlit: true),
        baseColor: (_solid(device, 200, 60, 40), GpuSampler.linearClamp),
      );
      final factor = renderer.uploader.material(
        Material3DData(baseColor: (_linear(200), _linear(60), _linear(40), 1), unlit: true),
      );
      final glowing = renderer.uploader.material(
        const Material3DData(baseColor: (0, 0, 0, 1), emissive: (1, 1, 1), unlit: true),
        maps: [null, null, null, null, (_solid(device, 30, 120, 220), GpuSampler.linearClamp)],
      );
      scene.instances.addAll([
        _panel(renderer, mapped, -2.4, -0.9),
        _panel(renderer, factor, -0.75, 0.75),
        _panel(renderer, glowing, 0.9, 2.4),
      ]);
    }, const [(0.2, 0.5), (0.5, 0.5), (0.8, 0.5)]);
    for (final pixels in [gpu, shaders]) {
      expect(colorClose(pixels.atFraction(0.2, 0.5), pixels.atFraction(0.5, 0.5), tolerance: 3), isTrue,
          reason: 'the map ${pixels.atFraction(0.2, 0.5)} against its factor ${pixels.atFraction(0.5, 0.5)}');
    }
    final glow = gpu.atFraction(0.8, 0.5);
    expect(glow[2], greaterThan(glow[0] + 60), reason: 'the emissive map\'s blue: $glow');
  }, skip: skip);

  test('a layered material\'s four colour layers', () async {
    await both((renderer, scene) {
      final device = renderer.device;
      final layered = renderer.uploader.material(
        const Material3DData(layered: true, unlit: true),
        maps: [
          (_solid(device, 200, 60, 40), GpuSampler.linearRepeat),
          (_solid(device, 40, 160, 60), GpuSampler.linearRepeat),
          (_solid(device, 30, 90, 200), GpuSampler.linearRepeat),
          (_solid(device, 230, 210, 90), GpuSampler.linearRepeat),
        ],
      );
      scene.instances.add(_panel(renderer, layered, -2, 2));
    }, const [(0.5, 0.5), (0.35, 0.45)]);
  }, skip: skip);

  test('a projected decal on a wall', () async {
    await both((renderer, scene) {
      final wall = renderer.uploader.material(const Material3DData(baseColor: (0.6, 0.6, 0.6, 1), unlit: true));
      scene
        ..instances.add(_panel(renderer, wall, -20, 20, y0: -20, y1: 20))
        ..projectedDecals.add(
          ProjectedDecal3D(
            Matrix4(2, 0, 0, 0, 0, -2, 0, 0, 0, 0, -4, 0, 0, 0, 5, 1),
            uv: DecalAtlasData.uvOfSprite(DecalSprite.scorch),
          ),
        );
    }, const [(0.5, 0.5), (0.45, 0.55), (0.55, 0.45), (0.1, 0.1)]);
  }, skip: skip);

  test('a particle with a texture of its own', () async {
    await both((renderer, scene) {
      final draw = ParticleDraw3D()..reserve(1);
      draw
        ..texture = _solid(renderer.device, 200, 60, 40)
        ..count = 1;
      draw.data.setAll(0, [
        0, 0, 5, 1.5, //
        0, 0, 0, 1.5,
        1, 1, 1, 1,
        0, 0, 1, 1,
        0, 0, 0, 0,
      ]);
      scene.particles.add(draw);
    }, const [(0.5, 0.5), (0.45, 0.5)]);
  }, skip: skip);
}
