@Tags(['gpu'])
@Timeout(Duration(minutes: 2)) // drawn in software, most of one
library;

// What the parts of a picture cost, found by leaving them out: every part
// that is on is named, everything is put back, and what is dear shows.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

final class _Heard implements RenderTrace {
  final List<String> names = [];
  int depth = 0, deepest = 0;

  @override
  void begin(String name) {
    names.add(name);
    if (++depth > deepest) deepest = depth;
  }

  @override
  void end() => depth--;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final skip = gpuUnavailableReason();

  test('a picture is taken apart, and put back as it was', () async {
    final renderer = await Renderer3D.create(createGpuDevice()!);
    final box = renderer.uploader.uploadPrimitive(
      (MeshBuilder()..box(-0.5, -0.5, -0.5, 0.5, 0.5, 0.5))
          .build()
          .toPrimitive(),
    );
    final paint = renderer.uploader.material(const Material3DData());
    final scene = Render3DScene();
    for (var i = 0; i < 40; i++) {
      scene.instances.add(
        MeshInstance(
          box,
          paint,
          Matrix4.identity()..setTranslationRaw(i % 8 - 4, i ~/ 8 - 2, 8),
        ),
      );
    }
    final lamp = Punctual3DLight(
      kind: Light3DKind.point,
      position: Vector3(0, 0, 4),
      range: 14,
    )..castShadows = true;
    scene.lights.add(lamp);
    renderer
      ..contactShade.enabled = true
      ..bloom.enabled = true
      ..post.focusBlur = 0.5;
    final view = Render3DView()
      ..width = 640
      ..height = 360
      ..projection.setPerspectiveYDown(1.0, 16 / 9, 0.1, 200);

    final heard = renderer.trace = _Heard();
    var told = 0.0;
    final cost = await measureGpuCost(
      renderer,
      scene,
      view,
      frames: 2,
      rounds: 1,
      onProgress: (done) => told = done,
    );
    expect(cost.gpuMs, greaterThan(0));
    expect(cost.halfPixelsMs, isNotNull);
    expect(cost.submitMs, inInclusiveRange(0, cost.gpuMs * 3));
    expect(cost.noiseMs, greaterThanOrEqualTo(0));
    expect(
      {for (final p in cost.parts) p.name},
      containsAll(<String>[
        'Sun shadows',
        'Lamps and their shadows',
        'Lamp shadows',
        'Sky and clouds',
        '4x anti-aliasing',
        'Contact shade',
        'Bloom',
        'Focus blur',
      ]),
    );
    expect(cost.parts.map((p) => p.name), isNot(contains('Water')));
    expect(told, 1);

    // As it was.
    expect(scene.lights.single, same(lamp));
    expect(lamp.castShadows, isTrue);
    expect(renderer.shadows.enabled, isTrue);
    expect(renderer.msaa, isTrue);
    expect(renderer.bloom.enabled, isTrue);
    expect(renderer.contactShade.enabled, isTrue);
    expect(renderer.post.focusBlur, 0.5);
    expect(scene.environment.sky, isTrue);
    expect(view.sceneScale, 1);

    // Every piece that began has ended.
    expect(heard.depth, 0);
    expect(heard.deepest, 2);
    expect(
      heard.names.toSet(),
      containsAll(<String>[
        'Find what is seen',
        'Record the passes',
        'Shadow maps',
        'Scene',
        'Finish the picture',
        'Submit',
      ]),
    );
  }, skip: skip);
}
