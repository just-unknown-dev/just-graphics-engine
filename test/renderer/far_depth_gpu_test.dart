@Tags(['gpu'])
library;

// Surfaces far from the camera and close to each other: which of them is in
// front stays right with a near plane of 10 cm and kilometres of view.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

import 'light_scenes.dart';

void main() {
  final skip = gpuUnavailableReason();
  late GpuDevice device;
  late Renderer3D renderer;
  late GpuModel block;

  setUpAll(() async {
    if (skip != null) return;
    device = createGpuDevice()!;
    renderer = await Renderer3D.create(device);
    renderer.shadows.enabled = false;
    block = await renderer.uploader.upload(
      await loadModelData(unitBoxGlb(), name: 'block'),
    );
  });

  // Two walls [metres] off, [gap] apart, the red one in front: how much of
  // the middle of the picture is red.
  Future<double> red(double metres, double gap, {required bool redFirst}) async {
    final scene = night();
    scene.environment
      ..ambientSky = (1.0, 1.0, 1.0)
      ..ambientGround = (1.0, 1.0, 1.0);
    void wall(double at, int tint) {
      final wide = metres * 2;
      final instance = scene.addModel(
        block,
        // its front face stands [at] metres off
        box(Vector3(0, 0, at + 5), Vector3(wide, wide, 10)),
        correctAxes: false,
      );
      for (final i in instance) {
        i.tint = tint;
      }
    }

    if (redFirst) wall(metres, 0xff0000);
    wall(metres + gap, 0x00ff00);
    if (!redFirst) wall(metres, 0xff0000);
    final view = viewOf(
      Vector3.zero(),
      Vector3(0.02, 0.03, 1),
      width: 64,
      height: 64,
      far: 5000,
    );
    final surface = device.createSurface(64, 64);
    expect(await renderer.render(scene, view, surface), isTrue);
    final p = await readPixels(surface.image!);
    var hits = 0, all = 0;
    for (var y = 0.1; y < 0.95; y += 0.05) {
      for (var x = 0.1; x < 0.95; x += 0.05) {
        final c = p.atFraction(x, y);
        all++;
        if (c[0] > c[1] + 40) hits++;
      }
    }
    return hits / all;
  }

  test('the nearer of two walls wins at any distance', () async {
    expect(device.caps.depthFormat, GpuFormat.depth32fStencil8);
    for (final (metres, gap) in [
      (50.0, 0.05),
      (500.0, 0.4),
      (2000.0, 1.5),
      (4000.0, 6.0),
    ]) {
      for (final first in [true, false]) {
        expect(
          await red(metres, gap, redFirst: first),
          1.0,
          reason: '$gap m apart at $metres m, the near one drawn '
              '${first ? 'first' : 'last'}',
        );
      }
    }
  }, skip: skip);
}
