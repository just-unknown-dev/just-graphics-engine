@Tags(['gpu'])
library;

// How the finished picture is made, on a real GPU: contact shade, temporal
// anti-aliasing and upscaling, focus, motion blur, auto-exposure, the grade.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

import 'light_scenes.dart';
import 'look_out.dart' if (dart.library.js_interop) 'look_out_web.dart';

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

  setUp(() {
    if (skip != null) return;
    renderer
      ..contactShade.enabled = false
      ..temporal.enabled = false
      ..msaa = true
      ..post.copyFrom(PostSettings3D());
  });

  /// Draws [frames] frames of [scene], [move] called before each, and reads
  /// the last.
  Future<RgbaPixels> draw(
    Render3DScene scene,
    Render3DView view, {
    int frames = 1,
    void Function(int frame)? move,
    GpuSurface? on,
  }) async {
    final surface = on ?? device.createSurface(view.width, view.height);
    for (var i = 0; i < frames; i++) {
      move?.call(i);
      expect(await renderer.render(scene, view, surface), isTrue);
    }
    return readPixels(surface.image!);
  }

  Render3DScene room({bool sky = false}) {
    final scene = night();
    scene.environment
      ..ambientSky = (0.5, 0.5, 0.5)
      ..ambientGround = (0.5, 0.5, 0.5)
      ..sky = sky;
    return scene;
  }

  test('surfaces that meet darken, and nothing else', () async {
    final scene = room()
      ..addModel(block, box(Vector3(0, 0.5, 6), Vector3(30, 1, 30)))
      ..addModel(block, box(Vector3(0, -0.5, 6), Vector3(1, 1, 1)));
    final view = viewOf(
      Vector3(0, -2.2, 1.5),
      Vector3(0, -0.2, 6),
      width: 256,
      height: 192,
    );
    final plain = await draw(scene, view, frames: 2);
    renderer.contactShade.enabled = true;
    final surface = device.createSurface(256, 192);
    final first = await draw(scene, view, on: surface);
    final shaded = await draw(scene, view, on: surface);
    keep('contact_off', plain);
    keep('contact_on', shaded);
    int at(RgbaPixels p, Vector3 world) {
      final (x, y) = inPicture(view, world);
      return p.atFraction(x, y)[0];
    }

    final foot = Vector3(0, 0, 5.45), open = Vector3(2.4, 0, 6);
    expect(at(first, foot), at(plain, foot), reason: 'none in the first frame');
    expect(at(shaded, foot), lessThan(at(plain, foot) - 25));
    expect(at(shaded, open), closeTo(at(plain, open), 6));
    // the middle of the box's own face is open too
    final face = Vector3(0, -0.75, 5.5);
    expect(at(shaded, face), closeTo(at(plain, face), 8));
  }, skip: skip);

  test('contact shade stays with the surface while the camera moves', () async {
    final scene = room()
      ..addModel(block, box(Vector3(0, 0.5, 6), Vector3(30, 1, 30)))
      ..addModel(block, box(Vector3(0, -0.5, 6), Vector3(1, 1, 1)));
    renderer.contactShade.enabled = true;
    Render3DView from(double x) => viewOf(
      Vector3(x, -2.2, 1.5),
      Vector3(x, -0.2, 6),
      width: 256,
      height: 192,
    );
    final still = await draw(scene, from(0.3), frames: 3);
    final surface = device.createSurface(256, 192);
    late RgbaPixels moved;
    for (var i = 0; i <= 3; i++) {
      moved = await draw(scene, from(i * 0.1), on: surface);
    }
    final (x, y) = inPicture(from(0.3), Vector3(0, 0, 5.42));
    expect(
      moved.atFraction(x, y)[0],
      closeTo(still.atFraction(x, y)[0], 6),
    );
  }, skip: skip);

  /// How uneven the edge of a slanted bright block is: the mean step
  /// between neighbours along it is small where it is smooth.
  double inBetween(RgbaPixels p) {
    var between = 0, all = 0;
    final top = p.atFraction(0.5, 0.5)[0];
    for (var y = 20; y < p.height - 20; y++) {
      for (var x = 1; x < p.width; x++) {
        final v = p.at(x, y)[0];
        if (v > 20 && v < top - 20) between++;
        all++;
      }
    }
    return between / all;
  }

  Render3DScene slanted() {
    final scene = room();
    scene.environment
      ..ambientSky = (0.6, 0.6, 0.6)
      ..ambientGround = (0.6, 0.6, 0.6)
      ..clearColor = (0.0, 0.0, 0.0);
    return scene..addModel(
      block,
      Matrix4.translationValues(0, 0, 5)
        ..rotateZ(0.31)
        ..multiply(Matrix4.diagonal3Values(2.4, 2.4, 0.2)),
    );
  }

  test('temporal anti-aliasing smooths edges as multisampling does', () async {
    final view = viewOf(Vector3.zero(), Vector3(0, 0, 1));
    renderer.msaa = false;
    final hard = await draw(slanted(), view);
    renderer.msaa = true;
    final sampled = await draw(slanted(), view);
    renderer
      ..temporal.enabled = true
      ..temporal.sharpness = 0;
    final smooth = await draw(slanted(), view, frames: 24);
    keep('edge_hard', hard);
    keep('edge_msaa', sampled);
    keep('edge_temporal', smooth);
    expect(inBetween(hard), lessThan(0.001));
    expect(inBetween(sampled), greaterThan(0.01));
    expect(inBetween(smooth), greaterThan(inBetween(sampled) * 0.6));
    expect(inBetween(smooth), lessThan(inBetween(sampled) * 2.5));
    // inside and outside as they were
    expect(smooth.atFraction(0.5, 0.5)[0], closeTo(hard.atFraction(0.5, 0.5)[0], 3));
    expect(smooth.atFraction(0.04, 0.5)[0], lessThan(4));
  }, skip: skip);

  double difference(RgbaPixels a, RgbaPixels b) {
    var sum = 0.0;
    for (var y = 0; y < a.height; y++) {
      for (var x = 0; x < a.width; x++) {
        sum += (a.at(x, y)[0] - b.at(x, y)[0]).abs();
      }
    }
    return sum / (a.width * a.height);
  }

  test('a scene drawn smaller is made up from the frames before', () async {
    Render3DView at(double scale) =>
        viewOf(Vector3.zero(), Vector3(0, 0, 1))..sceneScale = scale;
    final full = await draw(slanted(), at(1));
    final stretched = await draw(slanted(), at(0.6));
    renderer
      ..temporal.enabled = true
      ..temporal.sharpness = 0;
    final made = await draw(slanted(), at(0.6), frames: 40);
    keep('up_full', full);
    keep('up_stretched', stretched);
    keep('up_made', made);
    expect(made.width, full.width);
    expect(difference(made, full), lessThan(difference(stretched, full) * 0.8));
  }, skip: skip);

  test('something moving leaves no trail', () async {
    renderer
      ..temporal.enabled = true
      ..temporal.sharpness = 0;
    final scene = slanted()..instances.clear();
    final it = scene.addModel(block, Matrix4.identity());
    final view = viewOf(Vector3.zero(), Vector3(0, 0, 1));
    Matrix4 at(int i) => box(Vector3(-2 + i * 0.08, 0, 5), Vector3(1, 1, 0.2));
    final surface = device.createSurface(view.width, view.height);
    late RgbaPixels p;
    for (var i = 0; i < 30; i++) {
      for (final m in it) {
        m.setWorld(at(i));
      }
      p = await draw(scene, view, on: surface);
    }
    keep('moving', p);
    expect(renderer.stats.velocityDrawCalls, greaterThan(0));
    final end = at(29).storage[12];
    final (inside, y) = inPicture(view, Vector3(end, 0, 4.9));
    final (behind, _) = inPicture(view, Vector3(end - 0.62, 0, 4.9));
    expect(p.atFraction(inside, y)[0], greaterThan(200));
    expect(p.atFraction(behind, y)[0], lessThan(20), reason: 'a trail');
  }, skip: skip);

  test('what is out of focus blurs, hands and what is in focus do not', () async {
    final scene = slanted();
    final view = viewOf(Vector3.zero(), Vector3(0, 0, 1));
    final sharp = await draw(scene, view);
    renderer.post
      ..focusBlur = 1
      ..focusSize = 0.04
      ..focusDistance = 5
      ..focusRange = 1;
    final focused = await draw(scene, view);
    renderer.post
      ..focusDistance = 1
      ..focusRange = 0.5
      ..focusFar = 2;
    final blurred = await draw(scene, view);
    keep('focus_in', focused);
    keep('focus_out', blurred);
    // (its multisampled edge goes, no more)
    expect(difference(focused, sharp), lessThan(2));
    expect(inBetween(blurred), greaterThan(inBetween(sharp) * 3));
  }, skip: skip);

  test('a turning camera smears the picture with motion blur', () async {
    final scene = slanted();
    Render3DView at(int i) => viewOf(
      Vector3.zero(),
      Vector3(math.sin(i * 0.05 - 0.1), 0, math.cos(i * 0.05 - 0.1)),
    );
    Future<RgbaPixels> turn(double amount) async {
      renderer.post.motionBlur = amount;
      final surface = device.createSurface(128, 128);
      late RgbaPixels p;
      for (var i = 0; i < 3; i++) {
        p = await draw(scene, at(i), on: surface);
      }
      return p;
    }

    final still = await turn(0), smeared = await turn(1);
    keep('smeared', smeared);
    expect(inBetween(smeared), greaterThan(inBetween(still) * 1.8));
  }, skip: skip);

  test('auto-exposure brings dark and bright scenes together', () async {
    Future<int> middle(double light, bool auto) async {
      final scene = slanted();
      scene.environment
        ..ambientSky = (light, light, light)
        ..ambientGround = (light, light, light);
      scene.instances.first.setWorld(box(Vector3(0, 0, 5), Vector3(20, 20, 1)));
      renderer.post
        ..autoExposure = auto
        ..autoMin = 0.05
        ..autoMax = 20;
      final view = viewOf(Vector3.zero(), Vector3(0, 0, 1));
      return (await draw(scene, view, frames: 2)).atFraction(0.5, 0.5)[0];
    }

    final dim = await middle(0.03, false), bright = await middle(3, false);
    expect(bright - dim, greaterThan(150));
    final eyeDim = await middle(0.03, true), eyeBright = await middle(3, true);
    expect((eyeBright - eyeDim).abs(), lessThan(6));
    expect(eyeDim, inInclusiveRange(80, 160));
  }, skip: skip);

  test('the grade warms, greys, darkens corners and looks colours up', () async {
    final scene = room();
    scene.addModel(block, box(Vector3(0, 0, 5), Vector3(30, 30, 1)));
    final view = viewOf(Vector3.zero(), Vector3(0, 0, 1));
    final plain = (await draw(scene, view)).atFraction(0.5, 0.5);
    renderer.post.temperature = 0.8;
    final warm = (await draw(scene, view)).atFraction(0.5, 0.5);
    expect(warm[0] - warm[2], greaterThan(20));
    renderer.post.saturation = 0;
    final grey = (await draw(scene, view)).atFraction(0.5, 0.5);
    expect((grey[0] - grey[2]).abs(), lessThan(3));
    renderer.post
      ..copyFrom(PostSettings3D())
      ..vignette = 1;
    final corners = await draw(scene, view);
    expect(corners.atFraction(0.5, 0.5)[0], closeTo(plain[0], 2));
    expect(corners.atFraction(0.02, 0.02)[0], lessThan(plain[0] ~/ 2));
    // A table that turns every colour round.
    const n = 16;
    final data = Uint8List(n * n * n * 4);
    for (var b = 0; b < n; b++) {
      for (var g = 0; g < n; g++) {
        for (var r = 0; r < n; r++) {
          final o = (g * n * n + b * n + r) * 4;
          data[o] = 255 - r * 17;
          data[o + 1] = 255 - g * 17;
          data[o + 2] = 255 - b * 17;
          data[o + 3] = 255;
        }
      }
    }
    final lut = device.createTexture(
      GpuTextureDesc(width: n * n, height: n, storage: GpuStorage.host),
    )..upload(data.buffer.asByteData());
    renderer.post
      ..copyFrom(PostSettings3D())
      ..lut = lut;
    final turned = (await draw(scene, view)).atFraction(0.5, 0.5);
    for (var c = 0; c < 3; c++) {
      expect(turned[c], closeTo(255 - plain[c], 4));
    }
  }, skip: skip);
}
