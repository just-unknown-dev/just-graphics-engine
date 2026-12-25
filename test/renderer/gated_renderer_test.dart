// The renderer on a device Flutter can't always draw with (Android's
// OpenGL ES): held while the gate is closed, and without the float targets
// it finds it can't draw into. On the null device, behind a gate.
import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/src/gpu/gl_context_gate.dart';
import 'package:just_graphics_engine/testing.dart';

final class _GatedDevice implements GatedGpuDevice {
  _GatedDevice(this.gate);

  final NullGpuDevice inner = NullGpuDevice(shaders: rendererNullShaders);

  @override
  final GlContextGate gate;
  @override
  bool srgbDecode = true;
  @override
  GpuCaps get caps => inner.caps;
  @override
  GpuBuffer createBuffer(ByteData data) => inner.createBuffer(data);
  @override
  GpuBuffer createHostBuffer(int size) => inner.createHostBuffer(size);
  @override
  GpuTexture createTexture(GpuTextureDesc desc) => inner.createTexture(desc);
  @override
  int maxMipLevels(int width, int height) => inner.maxMipLevels(width, height);
  @override
  Future<GpuShaderLibrary> loadShaderLibrary(String fileName) =>
      inner.loadShaderLibrary(fileName);
  @override
  GpuPipeline pipeline(
    GpuShader vertex,
    GpuShader fragment, {
    GpuVertexLayout? layout,
  }) => inner.pipeline(vertex, fragment, layout: layout);
  @override
  void beginFrame() => inner.beginFrame();
  @override
  GpuBufferView frameData(ByteData data) => inner.frameData(data);
  @override
  GpuCommands commands() => inner.commands();
  @override
  GpuSurface createSurface(int width, int height) =>
      inner.createSurface(width, height);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );

  final view = Render3DView()
    ..width = 64
    ..height = 64;

  test('is not made before the gate opens', () async {
    final bound = Completer<void>();
    final device = _GatedDevice(GlContextGate(() => bound.future));
    Renderer3D? renderer;
    unawaited(Renderer3D.create(device).then((r) => renderer = r));
    await pumpEventQueue();
    expect(renderer, isNull);
    expect(device.inner.drawCount, 0, reason: 'a draw now would hang');
    bound.complete();
    await pumpEventQueue();
    expect(renderer, isNotNull);
  });

  test('draws nothing in the background, and again once back', () async {
    final device = _GatedDevice(GlContextGate(() async {}));
    final renderer = await Renderer3D.create(device);
    final surface = device.createSurface(64, 64);
    final scene = Render3DScene();
    expect(renderer.isBusy, isFalse);
    expect(await renderer.render(scene, view, surface), isTrue);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    device.inner.clearLog();
    expect(renderer.isBusy, isTrue);
    expect(await renderer.render(scene, view, surface), isFalse);
    expect(device.inner.log, isEmpty);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(renderer.isBusy, isFalse);
    expect(await renderer.render(scene, view, surface), isTrue);
  });

  test('float targets it cannot draw into are left out', () async {
    // The null device draws nothing, so what the renderer tries does not
    // come out: as on a GPU that can't draw into rgba16f and r32f.
    final device = _GatedDevice(GlContextGate(() async {}));
    final renderer = await Renderer3D.create(device);
    final model = await renderer.uploader.upload(
      await loadModelData(mannequinGlb(), name: 'person'),
    );
    final scene = Render3DScene()..addModel(model, Matrix4.identity());
    scene.sun.enabled = true;
    device.inner.clearLog();
    await renderer.render(scene, view, device.createSurface(64, 64));
    final floats = device.inner.log.where(
      (l) => l.contains('rgba16f') || l.contains('r32f'),
    );
    expect(floats, isEmpty);
    expect(device.inner.drawCount, greaterThan(0));
  });
}
