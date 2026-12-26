import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../gpu_caps.dart';
import '../gpu_device.dart';
import '../gpu_formats.dart';

/// A [GpuDevice] that draws nothing and records what it was asked to do.
///
/// Renderer logic (sorting, batching, uniform packing, culling) is tested on
/// it without a GPU, and it stands in when no GPU is available, so code
/// that renders keeps running headless. [log] holds one line per command
/// while it [record]s.
final class NullGpuDevice implements GpuDevice {
  /// A null device reporting [caps], whose shader libraries hold [shaders]
  /// (name → uniform blocks, each block name → member offsets and size).
  ///
  /// With [record] off it keeps no [log]: standing in for a GPU for a whole
  /// session (the web), where nothing reads the log.
  NullGpuDevice({
    this.caps = GpuCaps.all,
    this.shaders = const {},
    this.record = true,
  });

  /// Whether each command is added to [log].
  final bool record;

  /// Shader name → its uniform blocks by GLSL type name.
  final Map<String, Map<String, NullUniformBlock>> shaders;
  final Map<(GpuShader, GpuShader, String), _NullPipeline> _pipelines = {};

  @override
  final GpuCaps caps;

  /// Every command, in order (empty when not [record]ing).
  final List<String> log = [];

  /// Draw commands recorded since the last [clearLog] (0 when not
  /// [record]ing).
  int get drawCount => log.where((l) => l.startsWith('draw')).length;

  /// How many pipelines were created (each distinct one counts once).
  int get pipelineCount => _pipelines.length;

  /// Bytes copied through [frameData] since the last [beginFrame].
  int frameBytes = 0;

  /// Empties [log].
  void clearLog() => log.clear();

  @override
  GpuBuffer createBuffer(ByteData data) {
    if (record) log.add('buffer ${data.lengthInBytes}');
    return _NullBuffer(data.lengthInBytes);
  }

  @override
  GpuBuffer createHostBuffer(int sizeInBytes) {
    if (record) log.add('hostBuffer $sizeInBytes');
    return _NullBuffer(sizeInBytes);
  }

  @override
  bool srgbDecode = true;

  @override
  GpuTexture createTexture(GpuTextureDesc desc) {
    if (record) log.add('texture $desc');
    return _NullTexture(desc);
  }

  /// As Flutter GPU allows, so tests see the counts a GPU takes:
  /// `floor(log2(min(width, height)))`, one fewer than a full chain (no
  /// 1×1 level), and at least one.
  @override
  int maxMipLevels(int width, int height) {
    if (width < 1 || height < 1) return 1;
    final count = math.min(width, height).bitLength - 1;
    return count > 0 ? count : 1;
  }

  @override
  Future<GpuShaderLibrary> loadShaderLibrary(String fileName) async =>
      _NullLibrary(shaders);

  @override
  GpuPipeline pipeline(
    GpuShader vertex,
    GpuShader fragment, {
    GpuVertexLayout? layout,
  }) => _pipelines.putIfAbsent((vertex, fragment, layout?.key ?? ''), () {
    if (record) log.add('pipeline ${vertex.name}+${fragment.name}');
    return _NullPipeline(vertex, fragment);
  });

  @override
  void beginFrame() {
    frameBytes = 0;
    if (record) log.add('beginFrame');
  }

  @override
  GpuBufferView frameData(ByteData data) {
    final view = _NullView(frameBytes, data.lengthInBytes);
    frameBytes += data.lengthInBytes;
    return view;
  }

  @override
  GpuCommands commands() => _NullCommands(this);

  @override
  GpuSurface createSurface(int width, int height) =>
      _NullSurface(width, height);
}

/// A uniform block a [NullGpuDevice] shader declares.
final class NullUniformBlock implements GpuUniformBlock {
  /// A block of [sizeInBytes] with member [offsets].
  const NullUniformBlock(this.name, this.sizeInBytes, this.offsets);

  @override
  final String name;

  @override
  final int sizeInBytes;

  /// Member name → byte offset.
  final Map<String, int> offsets;

  @override
  int? offsetOf(String member) => offsets[member];
}

final class _NullBuffer implements GpuBuffer {
  _NullBuffer(this.sizeInBytes);

  @override
  final int sizeInBytes;

  @override
  GpuBufferView view([int offset = 0, int? length]) =>
      _NullView(offset, length ?? sizeInBytes - offset);

  @override
  void write(ByteData data, {int offset = 0}) {
    if (offset + data.lengthInBytes > sizeInBytes) {
      throw StateError('Buffer write out of range.');
    }
  }
}

final class _NullView implements GpuBufferView {
  _NullView(this.offset, this.length);

  @override
  final int offset;

  @override
  final int length;

  @override
  GpuBufferView part(int start, int length) {
    RangeError.checkValidRange(start, start + length, this.length);
    return _NullView(offset + start, length);
  }
}

final class _NullTexture implements GpuTexture {
  _NullTexture(this.desc);

  @override
  final GpuTextureDesc desc;

  @override
  void upload(ByteData data, {int mipLevel = 0, int slice = 0}) {}

  @override
  ui.Image toImage() =>
      throw UnsupportedError('The null GPU device draws nothing.');
}

final class _NullLibrary implements GpuShaderLibrary {
  _NullLibrary(this._shaders);

  final Map<String, Map<String, NullUniformBlock>> _shaders;
  final Map<String, _NullShader> _cache = {};

  @override
  GpuShader? operator [](String name) {
    final blocks = _shaders[name];
    if (blocks == null) return null;
    return _cache.putIfAbsent(name, () => _NullShader(name, blocks));
  }
}

final class _NullShader implements GpuShader {
  _NullShader(this.name, this._blocks);

  final Map<String, NullUniformBlock> _blocks;

  @override
  final String name;

  @override
  GpuUniformBlock? uniformBlock(String typeName) => _blocks[typeName];
}

final class _NullPipeline implements GpuPipeline {
  _NullPipeline(this.vertex, this.fragment);

  @override
  final GpuShader vertex;

  @override
  final GpuShader fragment;

  @override
  GpuUniformBlock? uniformBlock(String typeName) =>
      vertex.uniformBlock(typeName) ?? fragment.uniformBlock(typeName);
}

final class _NullCommands implements GpuCommands {
  _NullCommands(this._device);

  final NullGpuDevice _device;

  @override
  GpuPass beginPass(GpuRenderTargets targets) {
    assert(debugLoadsAsKept(targets));
    if (_device.record) {
      _device.log.add(
        'pass ${targets.color.length} colour${targets.depth == null ? '' : ' +depth'}',
      );
    }
    return _NullPass(_device);
  }

  @override
  Future<bool> submit({GpuSurfaceFrame? present}) async {
    if (_device.record) {
      _device.log.add(present == null ? 'submit' : 'submit+present');
    }
    return true;
  }

  @override
  void abandon() {
    if (_device.record) _device.log.add('abandon');
  }
}

final class _NullPass implements GpuPass {
  _NullPass(this._device);

  final NullGpuDevice _device;
  GpuPipeline? _pipeline;

  void _log(String line) {
    if (_device.record) _device.log.add(line);
  }

  @override
  void setPipeline(GpuPipeline pipeline) {
    _pipeline = pipeline;
    _log('setPipeline ${pipeline.vertex.name}+${pipeline.fragment.name}');
  }

  @override
  void setVertexBuffer(int slot, GpuBufferView view) =>
      _log('vertexBuffer $slot ${view.length}');

  @override
  void setIndexBuffer(GpuBufferView view, GpuIndexType type) =>
      _log('indexBuffer ${type.name} ${view.length}');

  @override
  void setUniforms(String typeName, GpuBufferView view) {
    final pipeline = _pipeline ?? (throw StateError('Call setPipeline first.'));
    if (pipeline.uniformBlock(typeName) == null) {
      throw ArgumentError.value(typeName, 'typeName', 'No such uniform block');
    }
    _log('uniforms $typeName ${view.length}');
  }

  @override
  void setTexture(
    String name,
    GpuTexture texture, {
    GpuSampler sampler = GpuSampler.linearClamp,
    bool vertexStage = false,
  }) => _log('texture $name${vertexStage ? ' (vertex)' : ''}');

  @override
  void setDepth({
    bool test = true,
    bool write = true,
    GpuCompare compare = GpuCompare.less,
  }) => _log('depth test:$test write:$write ${compare.name}');

  @override
  void setCull(GpuCull cull, {bool frontClockwise = false}) =>
      _log('cull ${cull.name}${frontClockwise ? ' cw' : ' ccw'}');

  @override
  void setBlend(GpuBlend blend) => _log('blend ${blend.name}');

  @override
  void setTopology(GpuTopology topology) => _log('topology ${topology.name}');

  @override
  void setRegion(int x, int y, int width, int height) =>
      _log('region $x $y $width $height');

  @override
  void draw(int vertexCount, {int instances = 1}) =>
      _log('draw $vertexCount x$instances');

  @override
  void drawIndexed(int indexCount, {int instances = 1}) =>
      _log('drawIndexed $indexCount x$instances');
}

final class _NullSurface implements GpuSurface {
  _NullSurface(this.width, this.height);

  @override
  int width;

  @override
  int height;

  @override
  void resize(int width, int height) {
    this.width = width;
    this.height = height;
  }

  @override
  GpuSurfaceFrame acquire() => _NullSurfaceFrame(
    _NullTexture(
      GpuTextureDesc(width: width, height: height, renderTarget: true),
    ),
  );

  @override
  ui.Image? get image => null;
}

final class _NullSurfaceFrame implements GpuSurfaceFrame {
  _NullSurfaceFrame(this.texture);

  @override
  final GpuTexture texture;

  @override
  void discard() {}
}
