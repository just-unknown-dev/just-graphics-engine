@Tags(['gpu'])
library;

// Projected decals on a real GPU: a scorch projected onto a wall darkens it
// inside its box and nowhere else (the scene's depth read the right way up,
// the point rebuilt from it in the right place), and a shelf's top inside
// the box, edge on to the decal, is left as it was (the surface's facing
// found from the depth). With DECAL_SHOTS set to a folder, the frame is
// saved there as projected_wall.png.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

const _size = 128;

/// An unlit grey box from ([x0], [y0], [z0]) to ([x1], [y1], [z1]).
MeshInstance _box(
  Renderer3D renderer,
  double x0,
  double y0,
  double z0,
  double x1,
  double y1,
  double z1, {
  double grey = 0.6,
}) => MeshInstance(
  renderer.uploader.uploadPrimitive(
    (MeshBuilder()..box(x0, y0, z0, x1, y1, z1)).build().toPrimitive(),
  ),
  renderer.uploader.material(
    Material3DData(baseColor: (grey, grey, grey, 1), unlit: true),
  ),
  Matrix4.identity(),
);

void main() {
  final skip = gpuUnavailableReason();
  late GpuDevice device;
  late Renderer3D renderer;

  setUpAll(() async {
    if (skip != null) return;
    device = createGpuDevice()!;
    renderer = await Renderer3D.create(device);
    renderer
      ..shadows.enabled = false
      ..bloom.enabled = false;
  });

  /// The scene seen from the origin looking down +Z.
  Future<(RgbaPixels, ui.Image)> shot(Render3DScene scene) async {
    scene.environment
      ..sky = false
      ..clearColor = (0.02, 0.02, 0.02);
    final view = Render3DView()
      ..width = _size
      ..height = _size;
    view.lookAt(Vector3.zero(), Vector3(0, 0, 1));
    view.projection.setPerspectiveYDown(math.pi / 3, 1, 0.1, 100);
    final surface = device.createSurface(_size, _size);
    expect(await renderer.render(scene, view, surface), isTrue);
    return (await readPixels(surface.image!), surface.image!);
  }

  int brightness(List<int> rgba) => rgba[0] + rgba[1] + rgba[2];

  test('a scorch darkens the wall in its box, not round it, nor a shelf '
      'edge on to it', () async {
    // A wall across the view at z = 5; a shelf sticking out of it below
    // the middle (its top at y = 0.5, engine +Y down), seen from above.
    final wall = _box(renderer, -20, -20, 5, 20, 20, 5.2);
    final shelf = _box(renderer, -1, 0.5, 3, 1, 0.7, 5, grey: 0.45);
    // Two metres square on the wall round (0, 0.5, 5), its way out toward
    // the camera, reaching 2 m out: over the shelf's top too.
    final uv = DecalAtlasData.uvOfSprite(DecalSprite.scorch);
    final scorch = ProjectedDecal3D(
      Matrix4(2, 0, 0, 0, 0, -2, 0, 0, 0, 0, -4, 0, 0, 0.5, 5, 1),
      uv: uv,
    );
    final scene = Render3DScene()..instances.addAll([wall, shelf]);
    final (bare, _) = await shot(scene);
    scene.projectedDecals.add(scorch);
    final (marked, image) = await shot(scene);
    expect(renderer.stats.projectedDecals, 1);

    // Where (x, y, z) is in the frame (fractions across and down).
    (double, double) at(double x, double y, double z) {
      const f = 1 / 0.5773502691896258; // 1 / tan(30°)
      return (0.5 + 0.5 * f * x / z, 0.5 + 0.5 * f * y / z);
    }

    List<int> pick(RgbaPixels p, (double, double) xy) =>
        p.atFraction(xy.$1, xy.$2);
    // The wall just above the shelf, in the scorch's middle.
    final wallIn = at(0, 0.2, 5);
    // The wall well outside the box (it ends at x = ±1).
    final wallOut = at(1.6, 0.2, 5);
    // The shelf's top in the box, edge on to the decal.
    final shelfTop = at(0, 0.5, 3.6);
    final saveTo = kIsWeb ? null : Platform.environment['DECAL_SHOTS'];
    if (saveTo != null) {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$saveTo/projected_wall.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    }
    // ignore: avoid_print
    print(
      'PROJECTED wall ${brightness(pick(bare, wallIn))} -> '
      '${brightness(pick(marked, wallIn))}, outside '
      '${brightness(pick(bare, wallOut))} -> '
      '${brightness(pick(marked, wallOut))}, shelf top '
      '${brightness(pick(bare, shelfTop))} -> '
      '${brightness(pick(marked, shelfTop))}',
    );
    expect(
      brightness(pick(marked, wallIn)),
      lessThan(brightness(pick(bare, wallIn)) * 2 ~/ 3),
      reason: 'scorched',
    );
    expect(
      brightness(pick(marked, wallOut)),
      closeTo(brightness(pick(bare, wallOut)), 6),
      reason: 'outside its box',
    );
    expect(
      brightness(pick(marked, shelfTop)),
      closeTo(brightness(pick(bare, shelfTop)), 12),
      reason: 'edge on to it',
    );
  }, skip: skip);
}
