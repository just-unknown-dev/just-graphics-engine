@Tags(['gpu'])
library;

// The GPU layer on a GPU, drawing with the shaders every app ships
// (the bundle holds no test-only ones): WireVertex + ColorFragment for flat
// colour, FullscreenVertex + FxaaFragment to read a texture back.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/testing.dart';

const _size = 32;

/// Positions given straight in the engine's clip space (y down, depth 0..1),
/// flipped once for the GPU.
Matrix4 _engineClip() {
  final m = Matrix4.identity();
  ClipFixup.flipY(m, m);
  return m;
}

ByteData _floats(List<double> values) =>
    Float32List.fromList(values).buffer.asByteData();

/// Positions (slot 0), then a model matrix per instance (slot 1).
const _wireLayout = GpuVertexLayout([
  GpuVertexBufferLayout(
    stride: 12,
    attributes: [GpuVertexAttribute('position', GpuVertexFormat.float3, 0)],
  ),
  GpuVertexBufferLayout(
    stride: 64,
    perInstance: true,
    attributes: [
      GpuVertexAttribute('model_0', GpuVertexFormat.float4, 0),
      GpuVertexAttribute('model_1', GpuVertexFormat.float4, 16),
      GpuVertexAttribute('model_2', GpuVertexFormat.float4, 32),
      GpuVertexAttribute('model_3', GpuVertexFormat.float4, 48),
    ],
  ),
]);

const _fullscreenLayout = GpuVertexLayout([
  GpuVertexBufferLayout(
    stride: 8,
    attributes: [GpuVertexAttribute('position', GpuVertexFormat.float2, 0)],
  ),
]);

/// The `Overlay` block: [viewProjection] and a flat [color].
ByteData _overlay(
  GpuPipeline pipeline,
  Matrix4 viewProjection, [
  List<double> color = const [1, 1, 1, 1],
]) {
  final block = pipeline.uniformBlock('Overlay')!;
  return (UniformWriter(block.sizeInBytes)
        ..matrix4(block.offsetOf('view_projection')!, viewProjection)
        ..vec4(block.offsetOf('color')!, color[0], color[1], color[2], color[3])
        ..vec4(block.offsetOf('options')!, 0, 0, 0, 0))
      .bytes;
}

/// A colour and depth target of [_size] squared, plus the targets for a pass.
(GpuTexture, GpuRenderTargets) _targets(GpuDevice device, {int samples = 1}) {
  final color = device.createTexture(
    const GpuTextureDesc(width: _size, height: _size, renderTarget: true),
  );
  final depth = device.createTexture(
    GpuTextureDesc(
      width: _size,
      height: _size,
      format: device.caps.depthFormat,
      storage: GpuStorage.transient,
      renderTarget: true,
      shaderRead: false,
      samples: samples,
    ),
  );
  if (samples == 1) {
    return (
      color,
      GpuRenderTargets([
        GpuColorTarget(color, clear: (0, 0, 0, 1)),
      ], depth: GpuDepthTarget(depth)),
    );
  }
  final msaa = device.createTexture(
    GpuTextureDesc(
      width: _size,
      height: _size,
      storage: GpuStorage.transient,
      renderTarget: true,
      shaderRead: false,
      samples: samples,
    ),
  );
  return (
    color,
    GpuRenderTargets([
      GpuColorTarget(
        msaa,
        clear: (0, 0, 0, 1),
        resolve: color,
        store: GpuStore.resolve,
      ),
    ], depth: GpuDepthTarget(depth)),
  );
}

void main() {
  final skip = gpuUnavailableReason();
  late GpuDevice device;
  late GpuShaderLibrary core;

  setUpAll(() async {
    if (skip != null) return;
    device = createGpuDevice()!;
    core = await device.loadShaderLibrary('core.shaderbundle');
  });

  GpuPipeline wire() => device.pipeline(
    core['WireVertex']!,
    core['ColorFragment']!,
    layout: _wireLayout,
  );

  /// One instance, placed where its vertices say.
  GpuBufferView identity() => device.frameData(
    Float32List.fromList(Matrix4.identity().storage).buffer.asByteData(),
  );

  /// A quad from (x0, y0) to (x1, y1) at depth z, as two triangles.
  List<double> quad(double x0, double y0, double x1, double y1, double z) => [
    x0, y0, z, x1, y0, z, x1, y1, z, //
    x0, y0, z, x1, y1, z, x0, y1, z,
  ];

  test('the device reports its capabilities', () {
    expect(device.caps.backend, kIsWeb ? 'webgl2' : 'flutter_gpu');
    expect(device.caps.uniformAlignment, greaterThan(0));
    expect(device.caps.depthFormat.isDepth, isTrue);
  }, skip: skip);

  test('engine clip space: (-1,-1) is the top-left of the image', () async {
    final pipeline = wire();
    final (color, targets) = _targets(device);
    device.beginFrame();
    final commands = device.commands();
    final pass = commands.beginPass(targets)
      ..setPipeline(pipeline)
      ..setTopology(GpuTopology.triangles)
      ..setVertexBuffer(1, identity())
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none);
    for (final (x0, y0, rgba) in [
      (-1.0, -1.0, [1.0, 0.0, 0.0, 1.0]), // top-left red
      (0.0, -1.0, [0.0, 1.0, 0.0, 1.0]), // top-right green
      (-1.0, 0.0, [0.0, 0.0, 1.0, 1.0]), // bottom-left blue
      (0.0, 0.0, [1.0, 1.0, 1.0, 1.0]), // bottom-right white
    ]) {
      pass
        ..setVertexBuffer(
          0,
          device.frameData(_floats(quad(x0, y0, x0 + 1, y0 + 1, 0.5))),
        )
        ..setUniforms(
          'Overlay',
          device.frameData(_overlay(pipeline, _engineClip(), rgba)),
        )
        ..draw(6);
    }
    expect(await commands.submit(), isTrue);

    final px = await readPixels(color.toImage());
    for (final (fx, fy, want) in [
      (0.25, 0.25, [255, 0, 0, 255]),
      (0.75, 0.25, [0, 255, 0, 255]),
      (0.25, 0.75, [0, 0, 255, 255]),
      (0.75, 0.75, [255, 255, 255, 255]),
    ]) {
      expect(
        colorClose(px.atFraction(fx, fy), want),
        isTrue,
        reason: '($fx, $fy) is ${px.atFraction(fx, fy)}, not $want',
      );
    }
  }, skip: skip);

  test('a region is drawn into alone, counted from the top left', () async {
    final pipeline = wire();
    final (color, targets) = _targets(device);
    device.beginFrame();
    final commands = device.commands();
    final pass = commands.beginPass(targets)
      ..setPipeline(pipeline)
      ..setTopology(GpuTopology.triangles)
      ..setVertexBuffer(1, identity())
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none)
      // The top right quarter, then the bottom left one: each covered by
      // what reaches far past clip space.
      ..setRegion(_size ~/ 2, 0, _size ~/ 2, _size ~/ 2)
      ..setVertexBuffer(0, device.frameData(_floats(quad(-5, -5, 5, 5, 0.5))))
      ..setUniforms(
        'Overlay',
        device.frameData(_overlay(pipeline, _engineClip(), [1, 0, 0, 1])),
      )
      ..draw(6)
      ..setRegion(0, _size ~/ 2, _size ~/ 2, _size ~/ 2);
    // Clip space covers the region: its top left quarter.
    pass
      ..setVertexBuffer(0, device.frameData(_floats(quad(-1, -1, 0, 0, 0.5))))
      ..setUniforms(
        'Overlay',
        device.frameData(_overlay(pipeline, _engineClip(), [0, 0, 1, 1])),
      )
      ..draw(6);
    expect(await commands.submit(), isTrue);
    final px = await readPixels(color.toImage());
    for (final (fx, fy, want) in [
      (0.25, 0.25, [0, 0, 0, 255]),
      (0.55, 0.05, [255, 0, 0, 255]),
      (0.95, 0.45, [255, 0, 0, 255]),
      (0.12, 0.62, [0, 0, 255, 255]),
      (0.38, 0.62, [0, 0, 0, 255]),
      (0.12, 0.88, [0, 0, 0, 255]),
      (0.75, 0.75, [0, 0, 0, 255]),
    ]) {
      expect(
        colorClose(px.atFraction(fx, fy), want),
        isTrue,
        reason: '($fx, $fy) is ${px.atFraction(fx, fy)}, not $want',
      );
    }
  }, skip: skip);

  test('passes draw over what a kept texture holds', () async {
    final pipeline = wire();
    final color = device.createTexture(
      const GpuTextureDesc(
        width: _size,
        height: _size,
        renderTarget: true,
        kept: true,
      ),
    );
    void cover(
      GpuCommands commands,
      (int, int, int, int) region,
      List<double> rgba,
    ) =>
        commands.beginPass(
            GpuRenderTargets([GpuColorTarget(color, load: GpuLoad.load)]),
          )
          ..setPipeline(pipeline)
          ..setTopology(GpuTopology.triangles)
          ..setVertexBuffer(1, identity())
          ..setDepth(test: false, write: false)
          ..setCull(GpuCull.none)
          ..setRegion(region.$1, region.$2, region.$3, region.$4)
          ..setVertexBuffer(
            0,
            device.frameData(_floats(quad(-1, -1, 1, 1, 0.5))),
          )
          ..setUniforms(
            'Overlay',
            device.frameData(_overlay(pipeline, _engineClip(), rgba)),
          )
          ..draw(6);
    const half = _size ~/ 2;
    // In one submission, and in the next.
    device.beginFrame();
    final first = device.commands();
    cover(first, (0, 0, _size, _size), [0, 1, 0, 1]);
    cover(first, (0, 0, half, _size), [1, 0, 0, 1]);
    expect(await first.submit(), isTrue);
    device.beginFrame();
    final second = device.commands();
    cover(second, (half, half, half, half), [0, 0, 1, 1]);
    expect(await second.submit(), isTrue);
    final px = await readPixels(color.toImage());
    expect(px.atFraction(0.25, 0.25), [255, 0, 0, 255]);
    expect(px.atFraction(0.25, 0.75), [255, 0, 0, 255]);
    expect(px.atFraction(0.75, 0.25), [0, 255, 0, 255]);
    expect(px.atFraction(0.75, 0.75), [0, 0, 255, 255]);
  }, skip: skip);

  test('clip +Y is the top of the image, and texture row 0 is v = 0 '
      'there', () async {
    final pipeline = device.pipeline(
      core['FullscreenVertex']!,
      core['FxaaFragment']!,
      layout: _fullscreenLayout,
    );
    final texture = device.createTexture(
      const GpuTextureDesc(width: 2, height: 2, storage: GpuStorage.host),
    );
    texture.upload(
      Uint8List.fromList([
        255, 0, 0, 255, 0, 255, 0, 255, // row 0: red, green
        0, 0, 255, 255, 255, 255, 255, 255, // row 1: blue, white
      ]).buffer.asByteData(),
    );
    final triangle = device.createBuffer(_floats([-1, -1, 3, -1, -1, 3]));
    final block = pipeline.uniformBlock('Fxaa')!;
    final fxaa = UniformWriter(block.sizeInBytes)
      ..vec4(block.offsetOf('texel')!, 1 / _size, 1 / _size, 0, 0);
    final (color, targets) = _targets(device);

    device.beginFrame();
    final commands = device.commands();
    commands.beginPass(targets)
      ..setPipeline(pipeline)
      ..setVertexBuffer(0, triangle.view())
      ..setUniforms('Fxaa', device.frameData(fxaa.bytes))
      ..setTexture('source', texture, sampler: GpuSampler.nearestClamp)
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none)
      ..draw(3);
    expect(await commands.submit(), isTrue);

    // Inside each texel's quarter FXAA sees no edge and passes it through.
    final px = await readPixels(color.toImage());
    for (final (fx, fy, want) in [
      (0.25, 0.25, [255, 0, 0, 255]),
      (0.75, 0.25, [0, 255, 0, 255]),
      (0.25, 0.75, [0, 0, 255, 255]),
      (0.75, 0.75, [255, 255, 255, 255]),
    ]) {
      expect(
        colorClose(px.atFraction(fx, fy), want),
        isTrue,
        reason: '($fx, $fy) is ${px.atFraction(fx, fy)}, not $want',
      );
    }
  }, skip: skip);

  test('depth: a near quad drawn first hides a far one drawn after', () async {
    final pipeline = wire();
    final near = device.createBuffer(_floats(quad(-0.5, -0.5, 0.5, 0.5, 0.2)));
    final far = device.createBuffer(_floats(quad(-1, -1, 1, 1, 0.8)));
    final (color, targets) = _targets(device);

    device.beginFrame();
    final commands = device.commands();
    commands.beginPass(targets)
      ..setPipeline(pipeline)
      ..setTopology(GpuTopology.triangles)
      ..setVertexBuffer(1, identity())
      ..setDepth()
      ..setCull(GpuCull.none)
      ..setVertexBuffer(0, near.view())
      ..setUniforms(
        'Overlay',
        device.frameData(_overlay(pipeline, _engineClip(), [1, 0, 0, 1])),
      )
      ..draw(6)
      ..setVertexBuffer(0, far.view())
      ..setUniforms(
        'Overlay',
        device.frameData(_overlay(pipeline, _engineClip(), [0, 1, 0, 1])),
      )
      ..draw(6);
    expect(await commands.submit(), isTrue);

    final px = await readPixels(color.toImage());
    expect(
      colorClose(px.atFraction(0.5, 0.5), [255, 0, 0, 255]),
      isTrue,
      reason: 'centre ${px.atFraction(0.5, 0.5)}',
    );
    expect(
      colorClose(px.at(1, 1), [0, 255, 0, 255]),
      isTrue,
      reason: 'corner ${px.at(1, 1)}',
    );
  }, skip: skip);

  test(
    'frames recorded before the GPU ran them keep their own frame data',
    () async {
      // An editor draws the scene several times a frame (a split view, a
      // preview through the game camera), none waiting for the GPU. Frame
      // data written over by a later frame drew one view with another's
      // camera and sky. Here every frame is recorded before any is
      // submitted, so the GPU is sure to run each after the later ones
      // were written.
      final pipeline = wire();
      final vertices = device.createBuffer(_floats(quad(-1, -1, 1, 1, 0.5)));
      const tints = [
        [1.0, 0.0, 0.0, 1.0],
        [0.0, 1.0, 0.0, 1.0],
        [0.0, 0.0, 1.0, 1.0],
        [1.0, 1.0, 0.0, 1.0],
        [0.0, 1.0, 1.0, 1.0],
        [1.0, 0.0, 1.0, 1.0],
        [1.0, 1.0, 1.0, 1.0],
        [0.5, 0.5, 0.5, 1.0],
      ];
      final frames = <(GpuTexture, GpuCommands)>[];
      for (final tint in tints) {
        final (color, targets) = _targets(device);
        device.beginFrame();
        final commands = device.commands();
        commands.beginPass(targets)
          ..setPipeline(pipeline)
          ..setTopology(GpuTopology.triangles)
          ..setVertexBuffer(0, vertices.view())
          ..setVertexBuffer(1, identity())
          ..setUniforms(
            'Overlay',
            device.frameData(_overlay(pipeline, _engineClip(), tint)),
          )
          ..setDepth(test: false, write: false)
          ..setCull(GpuCull.none)
          ..draw(6);
        frames.add((color, commands));
      }
      final done = [for (final (_, commands) in frames) commands.submit()];
      for (var i = 0; i < tints.length; i++) {
        final (color, _) = frames[i];
        expect(await done[i], isTrue);
        final px = await readPixels(color.toImage());
        final want = [for (final c in tints[i]) (c * 255).round()];
        expect(
          colorClose(px.atFraction(0.5, 0.5), want),
          isTrue,
          reason: 'frame $i drew ${px.atFraction(0.5, 0.5)}, not $want',
        );
      }
    },
    skip: skip,
  );

  test('instancing: one draw, four instances, four quadrants', () async {
    final pipeline = wire();
    const h = 0.4;
    final positions = device.createBuffer(_floats(quad(-h, -h, h, h, 0.5)));
    final instances = [
      for (final (x, y) in [(-0.5, -0.5), (0.5, -0.5), (-0.5, 0.5), (0.5, 0.5)])
        ...Matrix4.translationValues(x, y, 0).storage,
    ];
    final (color, targets) = _targets(device);

    device.beginFrame();
    final commands = device.commands();
    commands.beginPass(targets)
      ..setPipeline(pipeline)
      ..setTopology(GpuTopology.triangles)
      ..setVertexBuffer(0, positions.view())
      ..setVertexBuffer(1, device.frameData(_floats(instances)))
      ..setUniforms(
        'Overlay',
        device.frameData(_overlay(pipeline, _engineClip())),
      )
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none)
      ..draw(6, instances: 4);
    expect(await commands.submit(), isTrue);

    final px = await readPixels(color.toImage());
    for (final (fx, fy) in [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75)]) {
      expect(
        colorClose(px.atFraction(fx, fy), [255, 255, 255, 255]),
        isTrue,
        reason: 'instance at ($fx, $fy): ${px.atFraction(fx, fy)}',
      );
    }
    expect(
      colorClose(px.atFraction(0.75, 0.75), [255, 255, 255, 255]),
      isTrue,
      reason: 'the fourth instance ${px.atFraction(0.75, 0.75)}',
    );
    expect(
      colorClose(px.atFraction(0.5, 0.5), [0, 0, 0, 255]),
      isTrue,
      reason: 'gap between instances ${px.atFraction(0.5, 0.5)}',
    );
  }, skip: skip);

  test('4x MSAA resolves a slanted edge to partial coverage', () async {
    if (!device.caps.msaa) {
      markTestSkipped('No offscreen MSAA on this device.');
      return;
    }
    final pipeline = wire();
    // A thin sliver with a shallow slanted edge.
    final vertices = device.createBuffer(
      _floats([-1, -1, 0.5, 1, -1, 0.5, -1, 1, 0.5]),
    );
    final (color, targets) = _targets(device, samples: 4);

    device.beginFrame();
    final commands = device.commands();
    commands.beginPass(targets)
      ..setPipeline(pipeline)
      ..setTopology(GpuTopology.triangles)
      ..setVertexBuffer(0, vertices.view())
      ..setVertexBuffer(1, identity())
      ..setUniforms(
        'Overlay',
        device.frameData(_overlay(pipeline, _engineClip())),
      )
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none)
      ..draw(3);
    expect(await commands.submit(), isTrue);

    final px = await readPixels(color.toImage());
    var partial = 0;
    for (var y = 0; y < _size; y++) {
      for (var x = 0; x < _size; x++) {
        final r = px.at(x, y)[0];
        if (r > 20 && r < 235) partial++;
      }
    }
    expect(partial, greaterThan(_size ~/ 2), reason: 'antialiased edge pixels');
  }, skip: skip);

  test('back-face culling keeps a triangle that faces the camera', () async {
    final pipeline = wire();
    final projection = Matrix4.zero()
      ..setPerspectiveYDown(math.pi / 2, 1, 0.1, 100);
    ClipFixup.flipY(projection, projection);
    // View space is the engine's: x right, y down, looking along +z. The
    // order a, c, b winds around a normal pointing back at the camera (-z).
    final a = [-2.0, -2.0, 5.0], b = [2.0, -2.0, 5.0], c = [0.0, 2.0, 5.0];
    final facing = device.createBuffer(_floats([...a, ...c, ...b]));
    final away = device.createBuffer(_floats([...a, ...b, ...c]));

    Future<List<int>> centre(GpuBuffer triangle) async {
      final (color, targets) = _targets(device);
      device.beginFrame();
      final commands = device.commands();
      commands.beginPass(targets)
        ..setPipeline(pipeline)
        ..setTopology(GpuTopology.triangles)
        ..setVertexBuffer(0, triangle.view())
        ..setVertexBuffer(1, identity())
        ..setUniforms(
          'Overlay',
          device.frameData(_overlay(pipeline, projection)),
        )
        ..setDepth(test: false, write: false)
        ..setCull(GpuCull.back, frontClockwise: ClipFixup.frontFaceIsClockwise)
        ..draw(3);
      expect(await commands.submit(), isTrue);
      return (await readPixels(color.toImage())).atFraction(0.5, 0.5);
    }

    expect(await centre(facing), [
      255,
      255,
      255,
      255,
    ], reason: 'front face kept');
    expect(await centre(away), [0, 0, 0, 255], reason: 'back face culled');
  }, skip: skip);

  test('an abandoned command list lets go of its frame data', () async {
    // A frame that fails while recording drops its commands: frame data
    // written after it lands where it should, and nothing hangs.
    final pipeline = wire();
    final vertices = device.createBuffer(_floats(quad(-1, -1, 1, 1, 0.5)));
    final (_, failedTargets) = _targets(device);
    device.beginFrame();
    final failed = device.commands();
    failed.beginPass(failedTargets).setPipeline(pipeline);
    failed.abandon();

    final (color, targets) = _targets(device);
    device.beginFrame();
    final commands = device.commands();
    commands.beginPass(targets)
      ..setPipeline(pipeline)
      ..setTopology(GpuTopology.triangles)
      ..setVertexBuffer(0, vertices.view())
      ..setVertexBuffer(1, identity())
      ..setUniforms(
        'Overlay',
        device.frameData(_overlay(pipeline, _engineClip(), [0, 1, 0, 1])),
      )
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none)
      ..draw(6);
    expect(await commands.submit(), isTrue);
    final px = await readPixels(color.toImage());
    expect(colorClose(px.atFraction(0.5, 0.5), [0, 255, 0, 255]), isTrue);
  }, skip: skip);
}
