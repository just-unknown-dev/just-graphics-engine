@Tags(['gpu'])
library;

// Particles on a real GPU: a bright spark added over a dark sky lights its
// pixels and leaves the rest; smoke laid over darkens what is behind it; a
// particle behind a wall is hidden by it; a stretched one reaches along its
// axis; a trail lights the strip it covers; a soft particle fades where a
// wall is just behind it and not where nothing is (the scene's depth read
// the right way up); and mesh particles draw lit, from a streamed batch.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

const _size = 64;

/// One particle at [at] (engine axes), [size] across.
ParticleDraw3D _one(
  Vector3 at,
  double size, {
  ParticleSprite sprite = ParticleSprite.square,
  (double, double, double, double) color = (4, 4, 4, 0),
  (double, double, double) axis = (0, 0, 0),
  double facing = 0,
}) {
  final uv = ParticleAtlasData.uvOfSprite(sprite);
  final draw = ParticleDraw3D()..reserve(1);
  draw.data.setAll(0, [
    at.x, at.y, at.z, size, //
    axis.$1, axis.$2, axis.$3, size,
    color.$1, color.$2, color.$3, color.$4,
    uv.$1, uv.$2, uv.$3, uv.$4,
    0, facing, 0, 0,
  ]);
  draw.count = 1;
  return draw;
}

/// A grey unlit box covering the top half of the view at [z] (engine -Y is
/// up, the top of the image).
MeshInstance _topWall(Renderer3D renderer, double z) => MeshInstance(
  renderer.uploader.uploadPrimitive(
    (MeshBuilder()..box(-20, -20, z, 20, 0, z + 0.2)).build().toPrimitive(),
  ),
  renderer.uploader.material(
    const Material3DData(baseColor: (0.3, 0.3, 0.3, 1), unlit: true),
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

  /// The scene seen from the origin looking down +Z, as pixels.
  Future<RgbaPixels> shot(Render3DScene scene) async {
    scene.environment
      ..sky = false
      ..clearColor = (0.02, 0.02, 0.02);
    final view = Render3DView()
      ..width = _size
      ..height = _size;
    view.lookAt(Vector3.zero(), Vector3(0, 0, 1));
    view.projection.setPerspectiveYDown(math.pi / 3, 1, 0.1, 500);
    final surface = device.createSurface(_size, _size);
    expect(await renderer.render(scene, view, surface), isTrue);
    return readPixels(surface.image!);
  }

  int brightness(List<int> rgba) => rgba[0] + rgba[1] + rgba[2];

  test('a bright particle added lights its own pixels only', () async {
    final pixels = await shot(
      Render3DScene()..particles.add(_one(Vector3(0, 0, 5), 1)),
    );
    expect(brightness(pixels.atFraction(0.5, 0.5)), greaterThan(600));
    // The corner shows the clear colour only (0.02, tonemapped: about 26).
    expect(brightness(pixels.atFraction(0.05, 0.05)), lessThan(100));
  }, skip: skip);

  test('smoke laid over darkens what is behind it', () async {
    // Dim enough that tonemapping keeps darkening in proportion.
    final glow = _one(Vector3(0, 0, 8), 6, color: (0.6, 0.6, 0.6, 0));
    final smoke = _one(
      Vector3(0, 0, 5),
      1,
      color: (0, 0, 0, 0.9), // black, 90 % over
    );
    final behind = await shot(Render3DScene()..particles.add(glow));
    final covered = await shot(
      Render3DScene()..particles.addAll([glow, smoke]),
    );
    expect(
      brightness(covered.atFraction(0.5, 0.5)),
      lessThan(brightness(behind.atFraction(0.5, 0.5)) ~/ 2),
    );
  }, skip: skip);

  test('a stretched particle reaches back along its axis', () async {
    // Head at the middle, a 1.5 m tail along -x (to the left on screen).
    final pixels = await shot(
      Render3DScene()
        ..particles.add(
          _one(Vector3(0, 0, 5), 0.2, axis: (-1.5, 0, 0), facing: 1),
        ),
    );
    expect(brightness(pixels.atFraction(0.5, 0.5)), greaterThan(300));
    // The tail lies to one side of the head (which, the view's handedness
    // says), and the quad is thin across it.
    final left = brightness(pixels.atFraction(0.3, 0.5));
    final right = brightness(pixels.atFraction(0.7, 0.5));
    expect(math.max(left, right), greaterThan(300));
    expect(math.min(left, right), lessThan(100));
    expect(brightness(pixels.atFraction(0.5, 0.3)), lessThan(100));
  }, skip: skip);

  test('a trail lights the strip it covers', () async {
    // Across the view at z 5, 0.4 high, its soft dot's middle row across.
    final (u0, v0, u1, v1) = ParticleAtlasData.uvOfSprite(
      ParticleSprite.square,
    );
    final mid = (v0 + v1) / 2;
    final ribbon = ParticleRibbonDraw3D()..reserve(6);
    List<double> at(double x, double y, double u) => [
      x, y, 5, u, mid, 3, 3, 3, 0, //
    ];
    ribbon.data.setAll(0, [
      ...at(-2, -0.2, u0), ...at(-2, 0.2, u1), ...at(2, -0.2, u0), //
      ...at(-2, 0.2, u1), ...at(2, 0.2, u1), ...at(2, -0.2, u0),
    ]);
    ribbon.vertexCount = 6;
    final pixels = await shot(Render3DScene()..ribbons.add(ribbon));
    expect(brightness(pixels.atFraction(0.5, 0.5)), greaterThan(500));
    expect(brightness(pixels.atFraction(0.2, 0.5)), greaterThan(500));
    expect(brightness(pixels.atFraction(0.5, 0.2)), lessThan(100));
    expect(brightness(pixels.atFraction(0.5, 0.8)), lessThan(100));
  }, skip: skip);

  test('a soft particle fades where a wall is just behind it, the right '
      'way up', () async {
    renderer.softParticles = true;
    // A big glow 5 cm in front of a wall over the top half of the view:
    // softened over a metre, a twentieth of it shows there.
    ParticleDraw3D glow({required double softness}) =>
        _one(Vector3(0, 0, 5.95), 8, color: (1.5, 1.5, 1.5, 0))
          ..data[18] = softness
          ..soft = softness > 0;
    Future<RgbaPixels> withGlow(double softness) => shot(
      Render3DScene()
        ..instances.add(_topWall(renderer, 6))
        ..particles.add(glow(softness: softness)),
    );
    final hard = await withGlow(0);
    expect(renderer.stats.depthDrawCalls, 0);
    final soft = await withGlow(1);
    expect(renderer.stats.depthDrawCalls, 1);
    final wall = await shot(
      Render3DScene()..instances.add(_topWall(renderer, 6)),
    );
    // The wall is the top half.
    expect(
      brightness(wall.atFraction(0.5, 0.25)),
      greaterThan(brightness(wall.atFraction(0.5, 0.75)) + 100),
    );
    // Over the wall: faded to about the wall alone; below it, nothing
    // behind: as bright as the hard one.
    final top = brightness(soft.atFraction(0.5, 0.25));
    expect(top, lessThan(brightness(hard.atFraction(0.5, 0.25)) - 120));
    expect(top, closeTo(brightness(wall.atFraction(0.5, 0.25)), 60));
    expect(
      brightness(soft.atFraction(0.5, 0.75)),
      closeTo(brightness(hard.atFraction(0.5, 0.75)), 12),
    );
    // Off, hard edges again.
    renderer.softParticles = false;
    final off = await withGlow(1);
    expect(
      brightness(off.atFraction(0.5, 0.25)),
      closeTo(brightness(hard.atFraction(0.5, 0.25)), 12),
    );
    renderer.softParticles = true;
  }, skip: skip);

  test('mesh particles draw lit from a streamed batch', () async {
    final cube = renderer.uploader.uploadPrimitive(
      ParticleMesh.chunk.build().toPrimitive(),
    );
    final batch = InstanceBatch(
      cube,
      renderer.uploader.material(
        const Material3DData(baseColor: (1, 0.1, 0.1, 1), unlit: true),
      ),
    )..streamed = true;
    final out = batch.reserve(2);
    InstanceBatch.writeInstance(
      out,
      0,
      Matrix4.translationValues(0, 0, 5)..scaleByDouble(1.5, 1.5, 1.5, 1),
    );
    InstanceBatch.writeInstance(
      out,
      kBatchInstanceFloats,
      Matrix4.translationValues(2, 0, 5)..scaleByDouble(0.5, 0.5, 0.5, 1),
    );
    batch.bounds
      ..setEmpty()
      ..addXYZ(-1, -1, 4)
      ..addXYZ(3, 1, 6);
    batch.setWritten(2);
    final pixels = await shot(Render3DScene()..particleMeshes.add(batch));
    final centre = pixels.atFraction(0.5, 0.5);
    expect(centre[0], greaterThan(150));
    expect(centre[1], lessThan(120));
    expect(brightness(pixels.atFraction(0.05, 0.05)), lessThan(100));
  }, skip: skip);
}
