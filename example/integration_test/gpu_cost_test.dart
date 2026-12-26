// What each part of a picture costs the GPU: a street of boxes drawn at
// 1920 x 1080 with the part off and on, over and over, and the picture read
// back at the end of each run so all of it is really drawn.
//
//   flutter test -d windows integration_test/gpu_cost_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart';
import 'package:just_graphics_engine/testing.dart';

const int _frames = 30, _rounds = 5;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final lamps in const [0, 160]) {
    test(
      'what the parts of a picture cost, $lamps lamps lit',
      () => _measure(lamps),
    );
  }
}

Future<void> _measure(int lamps) async {
  final device = createGpuDevice()!;
  final renderer = await Renderer3D.create(device);
  final box1 = renderer.uploader.uploadPrimitive(
    (MeshBuilder()..box(-0.5, -0.5, -0.5, 0.5, 0.5, 0.5)).build().toPrimitive(),
  );
  final paint = [
    for (final c in const [
      (0.5, 0.5, 0.5, 1.0),
      (0.7, 0.4, 0.3, 1.0),
      (0.3, 0.5, 0.7, 1.0),
    ])
      renderer.uploader.material(Material3DData(baseColor: c, roughness: 0.6)),
  ];
  final scene = Render3DScene();
  scene.sun.direction.setValues(0.4, 0.8, 0.3);
  var made = 0;
  void box(double x, double y, double z, double w, double h, double d) =>
      scene.instances.add(
        MeshInstance(
          box1,
          paint[made++ % paint.length],
          Matrix4.identity()
            ..setEntry(0, 0, w)
            ..setEntry(1, 1, h)
            ..setEntry(2, 2, d)
            ..setTranslationRaw(x, y - h / 2, z),
        ),
      );
  box(0, 0.5, 100, 400, 0.5, 400);
  for (var i = 0; i < 12; i++) {
    for (final side in const [-1.0, 1.0]) {
      box(side * 14, 0, 8.0 + i * 16, 12, 12.0 + (i * 7) % 18, 13);
      box(side * 6.5, 0, 6.0 + i * 8, 0.4, 5, 0.4);
    }
  }
  for (var i = 0; i < lamps; i++) {
    scene.lights.add(
      Punctual3DLight(
        kind: Light3DKind.point,
        position: Vector3((i % 4 - 1.5) * 4, -4.5, 4.0 + (i ~/ 4) * 4),
        range: 14,
      ),
    );
  }
  final surface = device.createSurface(1920, 1080);
  final view = Render3DView()
    ..width = 1920
    ..height = 1080
    ..cameraPosition.setValues(0, -1.7, 0)
    ..projection.setPerspectiveYDown(1.0, 1920 / 1080, 0.1, 2000);
  view.view.setTranslationRaw(0, 1.7, 0);

  void plain() {
    renderer
      ..msaa = true
      ..contactShade.enabled = false
      ..temporal.enabled = false
      ..bloom.enabled = false
      ..post.copyFrom(PostSettings3D());
    view.sceneScale = 1;
  }

  Future<double> time() async {
    // The first frames make their targets and shaders.
    for (var i = 0; i < 3; i++) {
      await renderer.render(scene, view, surface);
    }
    await readPixels(surface.image!);
    final clock = Stopwatch()..start();
    for (var i = 0; i < _frames; i++) {
      await renderer.render(scene, view, surface);
    }
    await readPixels(surface.image!);
    return clock.elapsedMicroseconds / 1000 / _frames;
  }

  final parts = <String, void Function()>{
    'plain (4x MSAA)': () {},
    'no anti-aliasing': () => renderer.msaa = false,
    'contact shade': () => renderer.contactShade.enabled = true,
    'temporal': () => renderer.temporal.enabled = true,
    'temporal at 0.7': () {
      renderer.temporal.enabled = true;
      view.sceneScale = 0.7;
    },
    'focus': () => renderer.post.focusBlur = 1,
    'motion blur': () => renderer.post.motionBlur = 0.5,
    'auto exposure': () => renderer.post.autoExposure = true,
    'grade': () => renderer.post
      ..temperature = 0.2
      ..contrast = 1.1
      ..vignette = 0.3
      ..grain = 0.05,
    'bloom': () => renderer.bloom.enabled = true,
    'all, at 0.7': () {
      renderer
        ..temporal.enabled = true
        ..contactShade.enabled = true
        ..bloom.enabled = true;
      view.sceneScale = 0.7;
      renderer.post
        ..focusBlur = 1
        ..motionBlur = 0.5
        ..autoExposure = true
        ..contrast = 1.1
        ..vignette = 0.3;
    },
  };
  final best = {for (final name in parts.keys) name: double.infinity};
  for (var round = 0; round < _rounds; round++) {
    for (final MapEntry(key: name, value: set) in parts.entries) {
      plain();
      set();
      final ms = await time();
      if (ms < best[name]!) best[name] = ms;
    }
  }
  final base = best['plain (4x MSAA)']!;
  final lines = [
    for (final MapEntry(key: name, value: ms) in best.entries)
      '${name.padRight(18)} ${ms.toStringAsFixed(2)} ms  ${ms >= base ? '+' : '-'}${(ms - base).abs().toStringAsFixed(2)}',
  ];
  // ignore: avoid_print
  print('GPU COST ${device.caps.api.name}, $lamps lamps\n${lines.join('\n')}');
}
