// The renderer's CPU side on the null device: culling, sorting, batching
// and uniform packing, with no GPU in the way.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

Future<GpuModel> _triangleModel(Renderer3D renderer, double red) async {
  final w = GlbWriter();
  final mesh = w.addMesh([
    {
      'attributes': {
        'POSITION': w.addFloats(
          [0, 0, 0, 1, 0, 0, 0, 1, 0],
          'VEC3',
          withBounds: true,
        ),
        'NORMAL': w.addFloats([0, 0, 1, 0, 0, 1, 0, 0, 1], 'VEC3'),
      },
      'material': w.addMaterial({
        'pbrMetallicRoughness': {
          'baseColorFactor': [red, 0, 0, 1],
        },
      }),
    },
  ]);
  w.setScene([
    w.addNode({'mesh': mesh}),
  ]);
  return renderer.uploader.upload(await loadModelData(w.toGlb(), name: 'tri'));
}

/// A flat face through [corners] (facing the camera, -Z): a triangle (3
/// indices) or a quad (6), so draws can be told apart in the log.
GpuPrimitive _face(
  Renderer3D renderer,
  List<(double, double, double)> corners,
) => renderer.uploader.uploadPrimitive(
  (MeshBuilder()..face(corners, 0, 0, -1)).build().toPrimitive(),
);

List<String> _draws(NullGpuDevice device) =>
    device.log.where((l) => l.startsWith('drawIndexed')).toList();

/// A [NullGpuDevice] whose passes throw on [failing] draws, and whose
/// surfaces' frames say when they are given back unpresented.
final class _FailingDevice implements GpuDevice {
  @override
  bool srgbDecode = true;

  _FailingDevice(this.inner);

  final NullGpuDevice inner;
  bool failing = true;
  int abandoned = 0;
  int discarded = 0;

  @override
  GpuCaps get caps => inner.caps;
  @override
  GpuBuffer createBuffer(ByteData data) => inner.createBuffer(data);
  @override
  GpuBuffer createHostBuffer(int sizeInBytes) =>
      inner.createHostBuffer(sizeInBytes);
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
  GpuCommands commands() => _FailingCommands(this, inner.commands());
  @override
  GpuSurface createSurface(int width, int height) =>
      _FailingSurface(this, inner.createSurface(width, height));
}

final class _FailingCommands implements GpuCommands {
  _FailingCommands(this.device, this.inner);

  final _FailingDevice device;
  final GpuCommands inner;

  @override
  GpuPass beginPass(GpuRenderTargets targets) =>
      _FailingPass(device, inner.beginPass(targets));
  @override
  Future<bool> submit({GpuSurfaceFrame? present}) =>
      inner.submit(present: present);
  @override
  void abandon() {
    device.abandoned++;
    inner.abandon();
  }
}

final class _FailingPass implements GpuPass {
  _FailingPass(this.device, this.inner);

  final _FailingDevice device;
  final GpuPass inner;

  @override
  void drawIndexed(int indexCount, {int instances = 1}) {
    if (device.failing) throw StateError('the GPU fell over');
    inner.drawIndexed(indexCount, instances: instances);
  }

  @override
  void draw(int vertexCount, {int instances = 1}) =>
      inner.draw(vertexCount, instances: instances);
  @override
  void setBlend(GpuBlend blend) => inner.setBlend(blend);
  @override
  void setCull(GpuCull cull, {bool frontClockwise = false}) =>
      inner.setCull(cull, frontClockwise: frontClockwise);
  @override
  void setDepth({
    bool test = true,
    bool write = true,
    GpuCompare compare = GpuCompare.less,
  }) => inner.setDepth(test: test, write: write, compare: compare);
  @override
  void setIndexBuffer(GpuBufferView view, GpuIndexType type) =>
      inner.setIndexBuffer(view, type);
  @override
  void setPipeline(GpuPipeline pipeline) => inner.setPipeline(pipeline);
  @override
  void setTexture(
    String name,
    GpuTexture texture, {
    GpuSampler sampler = GpuSampler.linearClamp,
    bool vertexStage = false,
  }) => inner.setTexture(
    name,
    texture,
    sampler: sampler,
    vertexStage: vertexStage,
  );
  @override
  void setRegion(int x, int y, int width, int height) =>
      inner.setRegion(x, y, width, height);
  @override
  void setTopology(GpuTopology topology) => inner.setTopology(topology);
  @override
  void setUniforms(String typeName, GpuBufferView view) =>
      inner.setUniforms(typeName, view);
  @override
  void setVertexBuffer(int slot, GpuBufferView view) =>
      inner.setVertexBuffer(slot, view);
}

final class _FailingSurface implements GpuSurface {
  _FailingSurface(this.device, this.inner);

  final _FailingDevice device;
  final GpuSurface inner;

  @override
  int get width => inner.width;
  @override
  int get height => inner.height;
  @override
  ui.Image? get image => inner.image;
  @override
  void resize(int width, int height) => inner.resize(width, height);
  @override
  GpuSurfaceFrame acquire() => _FailingFrame(device, inner.acquire());
}

final class _FailingFrame implements GpuSurfaceFrame {
  _FailingFrame(this.device, this.inner);

  final _FailingDevice device;
  final GpuSurfaceFrame inner;

  @override
  GpuTexture get texture => inner.texture;
  @override
  void discard() {
    device.discarded++;
    inner.discard();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NullGpuDevice device;
  late Renderer3D renderer;
  late Render3DView view;

  setUp(() async {
    device = NullGpuDevice(shaders: rendererNullShaders);
    renderer = await Renderer3D.create(device);
    view = Render3DView()
      ..width = 640
      ..height = 360;
    view.lookAt(Vector3(0, -5, -20), Vector3.zero());
    view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 500);
  });

  test(
    'instances of one mesh and material share a draw; others do not',
    () async {
      renderer.shadows.enabled = false; // the main pass alone
      final a = await _triangleModel(renderer, 1);
      final b = await _triangleModel(renderer, 0.5);
      final scene = Render3DScene();
      for (var i = 0; i < 5; i++) {
        scene.addModel(a, Matrix4.translationValues(i.toDouble(), 0, 0));
        scene.addModel(b, Matrix4.translationValues(i.toDouble(), 2, 0));
      }
      await renderer.render(scene, view, device.createSurface(640, 360));
      expect(renderer.stats.instances, 10);
      // Two lit batches, then the sky and the tonemap.
      expect(device.log.where((l) => l.startsWith('drawIndexed')).toList(), [
        'drawIndexed 3 x5',
        'drawIndexed 3 x5',
      ]);
      expect(renderer.stats.drawCalls, 4);
    },
  );

  test('the brightest lights for the camera win the 8 slots', () async {
    final scene = Render3DScene();
    for (var i = 0; i < 12; i++) {
      scene.lights.add(
        Punctual3DLight(
          kind: Light3DKind.point,
          position: Vector3(0, 0, i * 10.0),
        ),
      );
    }
    await renderer.render(scene, view, device.createSurface(640, 360));
    expect(renderer.stats.lights, 8);
  });

  test('2,000 moving instances batch into a few draws', () async {
    final models = [
      for (var m = 0; m < 10; m++) await _triangleModel(renderer, m / 10),
    ];
    final scene = Render3DScene();
    final random = math.Random(1);
    for (var i = 0; i < 2000; i++) {
      scene.addModel(
        models[i % models.length],
        Matrix4.translationValues(
          random.nextDouble() * 40 - 20,
          random.nextDouble() * 10 - 5,
          random.nextDouble() * 40,
        ),
      );
    }
    final surface = device.createSurface(640, 360);
    for (var i = 0; i < 3; i++) {
      // Everything moves every frame: bounds are recomputed each time.
      for (final instance in scene.instances) {
        instance.markMoved();
      }
      await renderer.render(scene, view, surface);
    }
    expect(
      renderer.stats.instances + renderer.stats.culled,
      2000,
      reason: 'every instance drawn or culled',
    );
    expect(
      renderer.stats.drawCalls - renderer.stats.shadowDrawCalls,
      lessThanOrEqualTo(12),
      reason: 'batched by mesh and material',
    );
    expect(
      renderer.stats.shadowDrawCalls,
      lessThanOrEqualTo(20),
      reason: 'casters batched by mesh, per cascade',
    );
  });

  group('winding', () {
    test('a mirrored instance turns which faces are culled round', () async {
      renderer.shadows.enabled = false;
      final model = await _triangleModel(renderer, 1);
      final scene = Render3DScene()
        ..addModel(model, Matrix4.identity())
        ..addModel(model, Matrix4.diagonal3Values(-1, 1, 1));
      device.log.clear();
      await renderer.render(scene, view, device.createSurface(640, 360));
      // One mesh and material, but two windings: two draws.
      expect(_draws(device), ['drawIndexed 3 x1', 'drawIndexed 3 x1']);
      expect(device.log.where((l) => l.startsWith('cull back')).toSet(), {
        'cull back ccw',
        'cull back cw',
      });
    });

    test('a mirrored batch too', () async {
      renderer.shadows.enabled = false;
      final square = _face(renderer, const [
        (-1, -1, 0),
        (1, -1, 0),
        (1, 1, 0),
        (-1, 1, 0),
      ]);
      final batch = InstanceBatch(
        square,
        renderer.uploader.material(Material3DData.fallback),
      )..setInstances([Matrix4.diagonal3Values(-1, 1, 1)]);
      expect(batch.mirrored, isTrue);
      device.log.clear();
      await renderer.render(
        Render3DScene()..batches.add(batch),
        view,
        device.createSurface(640, 360),
      );
      expect(device.log, contains('cull back cw'));
    });
  });

  test('transparent draws go back to front, however close', () async {
    renderer.shadows.enabled = false;
    // Two panes under a metre apart (in one 4 m depth bucket, where they
    // used to draw in material order), the near one (a triangle) added
    // first, each in a material of its own.
    final near = _face(renderer, const [(-1, -1, 0), (1, -1, 0), (0, 1, 0)]);
    final far = _face(renderer, const [
      (-1, -1, 0.8),
      (1, -1, 0.8),
      (1, 1, 0.8),
      (-1, 1, 0.8),
    ]);
    MeshInstance pane(GpuPrimitive primitive) => MeshInstance(
      primitive,
      renderer.uploader.material(
        const Material3DData(alphaMode: AlphaMode.blend),
      ),
      Matrix4.identity(),
    );
    final scene = Render3DScene()..instances.addAll([pane(near), pane(far)]);
    device.log.clear();
    await renderer.render(scene, view, device.createSurface(640, 360));
    expect(_draws(device), [
      'drawIndexed 6 x1',
      'drawIndexed 3 x1',
    ], reason: 'the far quad, then the near triangle over it');
  });

  group('first-person layers', () {
    MeshInstance quad(Renderer3D renderer, {double z = 0}) => MeshInstance(
      _face(renderer, [(-1, -1, z), (1, -1, z), (1, 1, z), (-1, 1, z)]),
      renderer.uploader.material(const Material3DData()),
      Matrix4.identity(),
    );

    test('viewmodel hands are drawn after the world, never culled by its '
        'lens, and cast no shadow', () async {
      renderer.shadows.cascades = 1;
      final wall = quad(renderer);
      // A triangle far behind the camera: out of the world's view, but the
      // hands' own lens decides what of them shows.
      final hand = MeshInstance(
        _face(renderer, const [(-1, -1, -60), (1, -1, -60), (0, 1, -60)]),
        renderer.uploader.material(const Material3DData()),
        Matrix4.identity(),
      )..layer = MeshLayer.viewmodel;
      view.viewmodelProjection = Matrix4.identity()
        ..setPerspectiveYDown(math.pi / 3.5, 16 / 9, 0.01, 10);
      final scene = Render3DScene()..instances.addAll([hand, wall]);
      device.log.clear();
      await renderer.render(scene, view, device.createSurface(640, 360));
      expect(renderer.stats.culled, 0);
      expect(renderer.stats.shadowCasters, 1, reason: 'the wall alone');
      // The scene's pass: the last with depth (bloom and tonemap have none).
      final mainPass = device.log.lastIndexWhere(
        (l) => l.startsWith('pass ') && l.endsWith('+depth'),
      );
      expect(
        device.log
            .sublist(mainPass)
            .where((l) => l.startsWith('drawIndexed'))
            .toList(),
        ['drawIndexed 6 x1', 'drawIndexed 3 x1'],
        reason: 'the wall, then the hand over it',
      );
    });

    test('a shadow-only body casts but is never seen', () async {
      renderer.shadows.cascades = 1;
      final body = quad(renderer)..shadowOnly = true;
      final scene = Render3DScene()..instances.add(body);
      device.log.clear();
      await renderer.render(scene, view, device.createSurface(640, 360));
      expect(renderer.stats.shadowCasters, 1);
      expect(renderer.stats.shadowDrawCalls, 1);
      expect(renderer.stats.instances, 0, reason: 'nothing in the main pass');
    });

    test("the hands' depth is squeezed into the nearest share", () {
      expect(Render3DView.viewmodelDepth, lessThan(0.2));
      final hand = Matrix4.identity()
        ..setPerspectiveYDown(math.pi / 3, 1, 0.01, 10);
      final s = hand.storage;
      const k = Render3DView.viewmodelDepth;
      for (final i in const [2, 6, 10, 14]) {
        s[i] *= k;
      }
      for (final z in const [0.02, 0.5, 9.0]) {
        // Clip z and w of the point (0, 0, z) on the lens's axis.
        final depth = (s[10] * z + s[14]) / (s[11] * z + s[15]);
        expect(depth, inInclusiveRange(0, k));
      }
      // Reversed, as the renderer writes it, in a buffer's 32-bit floats:
      // what is a millimetre apart at arm's length is told apart.
      double written(double z) =>
          (Float32List(1)..[0] = 1 - (s[10] * z + s[14]) / (s[11] * z + s[15]))[0];
      const step = 1 / (1 << 24);
      for (final z in const [0.2, 0.5, 0.9]) {
        expect((written(z) - written(z + 0.001)) / step, greaterThan(10));
      }
    });
  });

  test('alpha-masked casters are cut out in the shadow map too', () async {
    final leaf = renderer.uploader.material(
      const Material3DData(alphaMode: AlphaMode.mask, alphaCutoff: 0.4),
    );
    final square = _face(renderer, const [
      (-1, -1, 0),
      (1, -1, 0),
      (1, 1, 0),
      (-1, 1, 0),
    ]);
    final scene = Render3DScene()
      ..instances.add(MeshInstance(square, leaf, Matrix4.identity()))
      ..batches.add(
        InstanceBatch(square, leaf)
          ..setInstances([Matrix4.translationValues(3, 0, 0)]),
      );
    renderer.shadows.cascades = 1;
    device.log.clear();
    await renderer.render(scene, view, device.createSurface(640, 360));
    final masked = device.log.indexOf(
      'setPipeline ShadowMaskedVertex+ShadowMaskedFragment',
    );
    expect(masked, isNot(-1));
    expect(
      device.log,
      isNot(contains('setPipeline ShadowVertex+ShadowFragment')),
    );
    // Within the shadow pass: the mask's cutoff and base colour bound.
    final after = device.log.sublist(masked);
    final shadowPass = after.sublist(
      0,
      after.indexWhere((l) => l.startsWith('pass ')),
    );
    expect(shadowPass, contains('uniforms ShadowMask 32'));
    expect(shadowPass, contains('texture base_color_texture'));
    expect(
      renderer.stats.shadowDrawCalls,
      2,
      reason: 'the instance, the batch',
    );
  });

  group("a skinned mesh's edges follow its pose", () {
    for (final mode in SkinningMode.values) {
      test('palettes in ${mode.name}', () async {
        renderer
          ..shadows.enabled = false
          ..skinning = mode
          ..uploader.keepEdges = true;
        final bar = await renderer.uploader.upload(
          await loadModelData(skinnedBarGlb(), name: 'bar'),
        );
        final posed = PosedModel(bar);
        final scene = Render3DScene()
          ..addModel(bar, Matrix4.identity(), posed: posed);
        final instance = scene.instances.single;
        scene.overlays.add(
          OverlayDraw(instance.primitive, instance.world, skin: instance.skin),
        );
        renderer.viewMode = Render3DViewMode.wireframe;
        device.log.clear();
        await renderer.render(scene, view, device.createSurface(640, 360));
        final pipeline = mode == SkinningMode.texture
            ? 'setPipeline WireSkinnedVertex+ColorFragment'
            : 'setPipeline WireSkinnedUniformVertex+ColorFragment';
        expect(
          device.log.where((l) => l == pipeline),
          isNotEmpty,
          reason: 'the wireframe and the overlay, both posed',
        );
        expect(
          device.log,
          isNot(contains('setPipeline WireVertex+ColorFragment')),
        );
        expect(
          device.log,
          contains(
            mode == SkinningMode.texture
                ? 'texture joint_texture (vertex)'
                : 'uniforms Skin 3072',
          ),
        );
      });
    }
  });

  test('frames in flight: counted until the GPU finishes them', () async {
    final surface = device.createSurface(640, 360);
    final scene = Render3DScene();
    expect(renderer.isBusy, isFalse);
    final a = renderer.render(scene, view, surface);
    final b = renderer.render(scene, view, surface);
    expect(renderer.framesInFlight, 2);
    expect(renderer.isBusy, isTrue, reason: 'maxFramesInFlight is 2');
    await Future.wait([a, b]);
    expect(renderer.framesInFlight, 0);
    expect(renderer.isBusy, isFalse);
  });

  test('a frame that fails while recording gives back what it took', () async {
    final failing = _FailingDevice(NullGpuDevice(shaders: rendererNullShaders));
    final r = await Renderer3D.create(failing);
    r.shadows.enabled = false;
    final scene = Render3DScene()
      ..addModel(await _triangleModel(r, 1), Matrix4.identity());
    final surface = failing.createSurface(640, 360);
    expect(() => r.render(scene, view, surface), throwsStateError);
    expect(failing.discarded, 1, reason: 'the frame, unpresented');
    expect(failing.abandoned, 1, reason: 'the commands, unsubmitted');
    expect(r.framesInFlight, 0);
    // The targets went back to the pool: the next frame makes none.
    final textures = failing.inner.log
        .where((l) => l.startsWith('texture GpuTextureDesc'))
        .length;
    failing.failing = false;
    expect(await r.render(scene, view, surface), isTrue);
    expect(
      failing.inner.log
          .where((l) => l.startsWith('texture GpuTextureDesc'))
          .length,
      textures,
    );
  });

  test('views drawn in one displayed frame share it: targets age by '
      'displayed frames', () async {
    renderer.shadows.enabled = false;
    final scene = Render3DScene();
    // Four views of different sizes, each its own surface, every frame.
    final views = [
      for (var v = 0; v < 4; v++)
        Render3DView()
          ..width = 100 + v
          ..height = 100
          ..projection.setPerspectiveYDown(1, 1, 0.1, 100),
    ];
    final surfaces = [
      for (final v in views) device.createSurface(v.width, 100),
    ];
    int textures() =>
        device.log.where((l) => l.startsWith('texture GpuTextureDesc')).length;
    var made = 0;
    for (var frame = 0; frame < 6; frame++) {
      for (var v = 0; v < views.length; v++) {
        await renderer.render(scene, views[v], surfaces[v], frame: frame);
      }
      if (frame == 0) made = textures();
    }
    expect(textures(), made, reason: 'nothing made again after frame 0');
  });

  test("an environment map keeps the spacing its levels were blurred "
      "with", () {
    final full = EnvironmentMapData.build((x, y, z, out) {}, size: 64);
    final uploaded = GpuEnvironmentMap.upload(device, full);
    expect(uploaded.levelCount, 6, reason: '64 … 2, all the device takes');
    expect(uploaded.maxLod, 5);
    // Blurred down to 1×1 (7 levels): the device takes 6, and a fully
    // rough surface still reads the level blurred for it, clamped.
    final seven = EnvironmentMapData.build(
      (x, y, z, out) {},
      levels: 7,
      size: 64,
    );
    final clipped = GpuEnvironmentMap.upload(device, seven);
    expect(clipped.levelCount, 6);
    expect(clipped.maxLod, 6);
  });

  test("each renderer uploads a batch's instances to its own device", () async {
    final other = NullGpuDevice(shaders: rendererNullShaders);
    final second = await Renderer3D.create(other);
    final batch = InstanceBatch(
      _face(renderer, const [(-1, -1, 0), (1, -1, 0), (0, 1, 0)]),
      renderer.uploader.material(Material3DData.fallback),
    )..setInstances([Matrix4.identity()]);
    final scene = Render3DScene()..batches.add(batch);
    const bytes = 'buffer ${kBatchInstanceFloats * 4}';
    device.log.clear();
    await renderer.render(scene, view, device.createSurface(640, 360));
    await second.render(scene, view, other.createSurface(640, 360));
    expect(device.log.where((l) => l == bytes), hasLength(1));
    expect(other.log.where((l) => l == bytes), hasLength(1));
  });
}
