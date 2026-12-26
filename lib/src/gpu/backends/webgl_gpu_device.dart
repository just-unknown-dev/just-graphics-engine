// The WebGL 2 backend, for the web, where there is no Flutter GPU. It reads
// the same shader bundle (its OpenGL ES stages) and draws into a canvas off
// the page; each finished frame is handed to Flutter as an image.
//
// Web builds only: gpu.dart exports it `if (dart.library.js_interop)`.
import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart' show rootBundle;

import '../frame_arenas.dart';
import '../gpu_caps.dart';
import '../gpu_device.dart';
import '../gpu_formats.dart';
import '../read_back.dart';
import '../shader_bundle_file.dart';
import 'webgl_bindings.dart';

/// Creates a WebGL 2 device, or returns null and calls [onUnsupported] with
/// the reason where the browser has no WebGL 2 that can draw off the page.
GpuDevice? createGpuDevice({void Function(String reason)? onUnsupported}) {
  final context = _Context.shared();
  if (context == null) {
    onUnsupported?.call(
      'This browser has no WebGL 2 (or it is turned off); 3D needs it.',
    );
    return null;
  }
  return _WebGlDevice(context);
}

/// The page's one WebGL 2 context: browsers allow few, so every device
/// shares it.
final class _Context {
  _Context._(this.canvas, this.gl)
    : colorFloat = gl.getExtension('EXT_color_buffer_float') != null,
      colorHalfFloat = gl.getExtension('EXT_color_buffer_half_float') != null,
      floatLinear = gl.getExtension('OES_texture_float_linear') != null,
      astc = gl.getExtension('WEBGL_compressed_texture_astc') != null,
      etc2 = gl.getExtension('WEBGL_compressed_texture_etc') != null,
      bptc = gl.getExtension('EXT_texture_compression_bptc') != null,
      maxAnisotropy = gl.getExtension('EXT_texture_filter_anisotropic') == null
          ? 1
          : _number(gl.getParameter(GlConst.maxTextureMaxAnisotropy), 1) {
    canvas.addEventListener(
      'webglcontextlost',
      ((DomEvent event) => lost = true).toJS,
    );
    gl
      ..pixelStorei(GlConst.unpackAlignment, 1)
      ..pixelStorei(GlConst.packAlignment, 1);
    final clip = gl.getExtension('EXT_clip_control');
    if (clip != null) {
      (clip as ClipControl).clipControlEXT(GlConst.lowerLeft, GlConst.zeroToOne);
    }
    zeroToOne = clip != null;
  }

  /// Whether clip z runs from 0 to 1, as the shaders are written, and not
  /// from OpenGL's -1: then vertex shaders keep it as it is
  /// ([_Shader.compiled]), and with it all of a float depth's precision.
  late final bool zeroToOne;

  static _Context? _shared;

  /// The context, made when first asked for, or again once the browser took
  /// the last one away. Null where there is no WebGL 2.
  static _Context? shared() {
    final last = _shared;
    if (last != null && !last.lost) return last;
    try {
      final canvas = OffscreenCanvas(1, 1);
      final gl = canvas.getContext(
        'webgl2',
        const {
          'alpha': true,
          'antialias': false,
          'depth': false,
          'stencil': false,
          'premultipliedAlpha': true,
          'preserveDrawingBuffer': false,
          'powerPreference': 'high-performance',
        }.jsify(),
      );
      return _shared = gl == null ? null : _Context._(canvas, gl as Gl);
    } on Object {
      // No OffscreenCanvas in this browser.
      return null;
    }
  }

  static int _number(JSAny? value, int otherwise) => value.isA<JSNumber>()
      ? (value! as JSNumber).toDartDouble.toInt()
      : otherwise;

  int parameter(int name, int otherwise) =>
      _number(gl.getParameter(name), otherwise);

  final OffscreenCanvas canvas;
  final Gl gl;
  final bool colorFloat, colorHalfFloat, floatLinear, astc, etc2, bptc;
  final int maxAnisotropy;

  /// Whether the browser took the context away (a phone short of memory, a
  /// driver restarted). Nothing draws on it again.
  bool lost = false;

  // What the context holds now, so a call repeating it is skipped.
  JSObject? _program;
  int _activeUnit = -1;
  final Map<int, _Texture> _units = {};
  final Map<int, JSObject> _unitSamplers = {};
  final Map<int, bool> _switches = {};
  bool? _depthMask;
  int? _depthFunc, _cullFace, _frontFace;
  (int, int, int, int)? _blendFunc;

  // Attributes switched on, and their divisors.
  int enabledAttributes = 0;
  final Map<int, int> _divisors = {};

  void use(JSObject program) {
    if (identical(_program, program)) return;
    _program = program;
    gl.useProgram(program);
  }

  void toggle(int capability, bool on) {
    if (_switches[capability] == on) return;
    _switches[capability] = on;
    on ? gl.enable(capability) : gl.disable(capability);
  }

  void depth({required bool write, required int function}) {
    toggle(GlConst.depthTest, true);
    if (_depthMask != write) gl.depthMask(_depthMask = write);
    if (_depthFunc != function) gl.depthFunc(_depthFunc = function);
  }

  void cull(GpuCull cull, {required bool frontClockwise}) {
    toggle(GlConst.cullFace, cull != GpuCull.none);
    if (cull == GpuCull.none) return;
    final face = cull == GpuCull.front ? GlConst.front : GlConst.back;
    if (_cullFace != face) gl.cullFace(_cullFace = face);
    // The image is drawn upside down (see _Program), which turns every
    // triangle's winding round.
    final winding = frontClockwise
        ? GlConst.counterClockwise
        : GlConst.clockwise;
    if (_frontFace != winding) gl.frontFace(_frontFace = winding);
  }

  void blend(GpuBlend blend) {
    toggle(GlConst.blend, blend != GpuBlend.off);
    final factors = switch (blend) {
      GpuBlend.off => null,
      GpuBlend.premultiplied => (
        GlConst.one,
        GlConst.oneMinusSourceAlpha,
        GlConst.zero,
        GlConst.one,
      ),
      GpuBlend.alpha => (
        GlConst.sourceAlpha,
        GlConst.oneMinusSourceAlpha,
        GlConst.zero,
        GlConst.one,
      ),
      GpuBlend.additive => (GlConst.one, GlConst.one, GlConst.zero, GlConst.one),
      GpuBlend.multiply => (
        GlConst.destinationColor,
        GlConst.zero,
        GlConst.zero,
        GlConst.one,
      ),
    };
    if (factors == null || factors == _blendFunc) return;
    _blendFunc = factors;
    gl.blendFuncSeparate(factors.$1, factors.$2, factors.$3, factors.$4);
  }

  /// Binds [texture] to [unit]; null leaves the unit empty.
  void bindTexture(int unit, _Texture? texture) {
    final bound = _units[unit];
    if (identical(bound, texture)) return;
    if (_activeUnit != unit) {
      _activeUnit = unit;
      gl.activeTexture(GlConst.texture0 + unit);
    }
    // A unit holds a 2-D texture and a cube at once: the last one goes when
    // the next is of the other kind.
    if (bound != null && (texture == null || bound.target != texture.target)) {
      gl.bindTexture(bound.target, null);
    }
    if (texture == null) {
      _units.remove(unit);
    } else {
      _units[unit] = texture;
      gl.bindTexture(texture.target, texture.texture);
    }
  }

  /// Lets go of [texture] wherever it is bound: it is about to be drawn
  /// into, and WebGL refuses a draw that could read what it writes.
  void unbind(_Texture texture) {
    for (final MapEntry(:key, :value) in [..._units.entries]) {
      if (identical(value, texture)) bindTexture(key, null);
    }
  }

  void bindSampler(int unit, JSObject sampler) {
    if (identical(_unitSamplers[unit], sampler)) return;
    _unitSamplers[unit] = sampler;
    gl.bindSampler(unit, sampler);
  }

  void divisor(int attribute, int divisor) {
    if ((_divisors[attribute] ?? 0) == divisor) return;
    _divisors[attribute] = divisor;
    gl.vertexAttribDivisor(attribute, divisor);
  }

  final Map<
    (GpuFilter, GpuFilter, GpuFilter, GpuAddress, GpuAddress, int),
    JSObject?
  >
  _samplers = {};

  /// The sampler object for [s]; with [nearest], filtering is off (a 32-bit
  /// float texture the GPU can't filter would otherwise read as zero).
  JSObject? sampler(GpuSampler s, {required bool nearest}) {
    final min = nearest ? GpuFilter.nearest : s.minFilter;
    final mag = nearest ? GpuFilter.nearest : s.magFilter;
    final mip = nearest ? GpuFilter.nearest : s.mipFilter;
    final anisotropy = nearest ? 1 : math.min(s.maxAnisotropy, maxAnisotropy);
    final key = (min, mag, mip, s.addressU, s.addressV, anisotropy);
    final made = _samplers[key];
    if (made != null) return made;
    final sampler = gl.createSampler();
    if (sampler == null) return null;
    gl
      ..samplerParameteri(sampler, GlConst.textureMinFilter, switch ((
        min,
        mip,
      )) {
        (GpuFilter.nearest, GpuFilter.nearest) => GlConst.nearestMipmapNearest,
        (GpuFilter.linear, GpuFilter.nearest) => GlConst.linearMipmapNearest,
        (GpuFilter.nearest, GpuFilter.linear) => GlConst.nearestMipmapLinear,
        (GpuFilter.linear, GpuFilter.linear) => GlConst.linearMipmapLinear,
      })
      ..samplerParameteri(
        sampler,
        GlConst.textureMagFilter,
        mag == GpuFilter.linear ? GlConst.linear : GlConst.nearest,
      )
      ..samplerParameteri(sampler, GlConst.textureWrapS, _address(s.addressU))
      ..samplerParameteri(sampler, GlConst.textureWrapT, _address(s.addressV));
    if (anisotropy > 1) {
      gl.samplerParameterf(
        sampler,
        GlConst.textureMaxAnisotropy,
        anisotropy.toDouble(),
      );
    }
    return _samplers[key] = sampler;
  }

  /// [texture]'s picture as an image Flutter draws, the right way up.
  ui.Image imageOf(_Texture texture) {
    final width = texture.desc.width, height = texture.desc.height;
    if (canvas.width != width) canvas.width = width;
    if (canvas.height != height) canvas.height = height;
    gl
      ..bindFramebuffer(GlConst.readFramebuffer, texture.framebuffer(0, 0))
      ..bindFramebuffer(GlConst.drawFramebuffer, null)
      // A texture's first row is the top of its picture; a canvas's is the
      // bottom.
      ..blitFramebuffer(
        0,
        0,
        width,
        height,
        0,
        height,
        width,
        0,
        GlConst.colorBufferBit,
        GlConst.nearest,
      );
    final image = ui_web.createImageFromImageBitmap(
      canvas.transferToImageBitmap(),
    );
    if (image is ui.Image) return image;
    throw UnsupportedError(
      "Flutter's web renderer took the 3D picture in too late to draw it.",
    );
  }

  // ---- Waiting for the GPU ------------------------------------------------

  final List<(JSObject, Completer<bool>)> _fences = [];
  Timer? _poll;

  /// Completes once the GPU has done everything asked of it so far, with
  /// false when the context is lost.
  Future<bool> finished() {
    final fence = lost
        ? null
        : gl.fenceSync(GlConst.syncGpuCommandsComplete, 0);
    if (fence == null) return Future.value(false);
    gl.flush();
    final done = Completer<bool>();
    _fences.add((fence, done));
    // A fence changes only between the browser's tasks.
    _poll ??= Timer.periodic(const Duration(milliseconds: 1), (_) => _check());
    return done.future;
  }

  void _check() {
    while (_fences.isNotEmpty) {
      final (fence, done) = _fences.first;
      if (!lost && gl.clientWaitSync(fence, 0, 0) == GlConst.timeoutExpired) {
        return;
      }
      _fences.removeAt(0);
      gl.deleteSync(fence);
      done.complete(!lost);
    }
    _poll?.cancel();
    _poll = null;
  }
}

int _address(GpuAddress a) => switch (a) {
  GpuAddress.clamp => GlConst.clampToEdge,
  GpuAddress.repeat => GlConst.repeat,
  GpuAddress.mirror => GlConst.mirroredRepeat,
};

/// [GpuDevice] on WebGL 2.
final class _WebGlDevice implements GpuDevice {
  _WebGlDevice(this._context) : caps = _capsOf(_context) {
    _frames = FrameArenas<_Buffer>(
      alignment: caps.uniformAlignment,
      create: (size) => _Buffer(_context, Uint8List(size), host: true),
      sizeOf: (block) => block.sizeInBytes,
      write: (block, offset, data) => block.write(data, offset: offset),
    );
  }

  final _Context _context;
  late final FrameArenas<_Buffer> _frames;
  final Map<String, Future<GpuShaderLibrary>> _libraries = {};
  final Map<(GpuShader, GpuShader, String), _Program> _pipelines = {};

  @override
  final GpuCaps caps;

  static GpuCaps _capsOf(_Context c) => GpuCaps(
    backend: 'webgl2',
    api: GpuApi.webGl2,
    colorFormat: GpuFormat.rgba8,
    depthFormat: GpuFormat.depth32fStencil8,
    msaa: c.parameter(GlConst.maxSamples, 0) >= 4,
    renderToMipLevel: true,
    manualMipLevels: true,
    maxAnisotropy: c.maxAnisotropy,
    uniformAlignment: c.parameter(GlConst.uniformBufferOffsetAlignment, 256),
    compression: {
      if (c.bptc) GpuCompression.bc,
      if (c.etc2) GpuCompression.etc2,
      if (c.astc) GpuCompression.astc,
    },
    hdrRenderTarget: c.colorFloat || c.colorHalfFloat,
    floatTextures: c.parameter(GlConst.maxVertexTextureImageUnits, 0) > 0,
  );

  @override
  bool srgbDecode = true;

  @override
  GpuBuffer createBuffer(ByteData data) => _Buffer(
    _context,
    Uint8List.fromList(Uint8List.sublistView(data)),
    host: false,
  );

  @override
  GpuBuffer createHostBuffer(int sizeInBytes) =>
      _Buffer(_context, Uint8List(sizeInBytes), host: true);

  @override
  GpuTexture createTexture(GpuTextureDesc desc) => _Texture(
    _context,
    desc,
    srgbDecode || desc.renderTarget ? desc.format : desc.format.plain,
  );

  @override
  int maxMipLevels(int width, int height) =>
      GpuTextureDesc.fullMipCount(width, height);

  @override
  Future<GpuShaderLibrary> loadShaderLibrary(String fileName) =>
      _libraries[fileName] ??= _load(fileName).catchError((Object error) {
        // A failed load is tried again next time.
        _libraries.remove(fileName);
        throw error;
      });

  /// The bundle under the key an app sees it by, then under the one the
  /// package's own apps do.
  Future<GpuShaderLibrary> _load(String fileName) async {
    final failures = <String>[];
    for (final key in [
      'packages/just_graphics_engine/build/shaderbundles/$fileName',
      'build/shaderbundles/$fileName',
    ]) {
      final ByteData data;
      try {
        data = await rootBundle.load(key);
      } on Object catch (e) {
        failures.add('  $key: $e');
        continue;
      }
      return _Library(ShaderBundleFile.parse(data));
    }
    throw StateError(
      'Could not load the shader bundle "$fileName". Tried:\n'
      '${failures.join('\n')}',
    );
  }

  @override
  GpuPipeline pipeline(
    GpuShader vertex,
    GpuShader fragment, {
    GpuVertexLayout? layout,
  }) => _pipelines[(vertex, fragment, layout?.key ?? '')] ??= _Program(
    _context,
    vertex as _Shader,
    fragment as _Shader,
    layout,
  );

  @override
  void beginFrame() => _frames.beginFrame();

  @override
  GpuBufferView frameData(ByteData data) {
    final (block, offset) = _frames.place(data);
    return _View(block, offset, data.lengthInBytes);
  }

  @override
  GpuCommands commands() => _Commands(_context, _frames);

  @override
  GpuSurface createSurface(int width, int height) =>
      _Surface(_context, width, height);
}

// ---- Buffers --------------------------------------------------------------

/// Whether this is a WebAssembly build, where Dart's lists are not
/// JavaScript's and passing one to the browser copies it.
const bool _wasm = bool.fromEnvironment('dart.tool.dart2wasm');

/// [bytes] for the browser: as whole words where a build has to copy them,
/// which copies four times fewer elements.
JSObject _toJs(Uint8List bytes) =>
    _wasm && bytes.offsetInBytes % 4 == 0 && bytes.length % 4 == 0
    ? Uint32List.sublistView(bytes).toJS
    : bytes.toJS;

/// GPU memory. WebGL keeps a buffer of indices apart from every other kind,
/// so each is made when a draw first uses it so, from the bytes kept here.
final class _Buffer implements GpuBuffer {
  _Buffer(this._context, Uint8List bytes, {required this.host})
    : _bytes = bytes,
      sizeInBytes = bytes.length;

  final _Context _context;
  final bool host;

  @override
  final int sizeInBytes;

  /// The contents: a host buffer's always, another's until it is uploaded.
  Uint8List? _bytes;
  _GlBuffer? _data, _indices;

  /// How far a host buffer has been written.
  int _written = 0;

  @override
  GpuBufferView view([int offset = 0, int? length]) =>
      _View(this, offset, length ?? sizeInBytes - offset);

  @override
  void write(ByteData data, {int offset = 0}) {
    if (!host) throw StateError('Only host buffers can be written.');
    final end = offset + data.lengthInBytes;
    if (offset < 0 || end > sizeInBytes) {
      throw StateError('Buffer write out of range.');
    }
    _bytes!.setRange(offset, end, Uint8List.sublistView(data));
    _written = math.max(_written, end);
    _data?.changed(offset, end);
    _indices?.changed(offset, end);
  }

  /// Vertices or uniforms, uploaded as they are now.
  JSObject? get data => (_data ??= _make(GlConst.arrayBuffer)).upToDate(this);

  /// Indices, uploaded as they are now.
  JSObject? get indices =>
      (_indices ??= _make(GlConst.elementArrayBuffer)).upToDate(this);

  _GlBuffer _make(int target) {
    final gl = _context.gl;
    final made = _GlBuffer(target, gl.createBuffer());
    gl.bindBuffer(target, made.buffer);
    if (host) {
      gl.bufferData(target, sizeInBytes.toJS, GlConst.dynamicDraw);
      made.changed(0, _written);
    } else {
      gl.bufferData(target, _toJs(_bytes ?? _readBack()), GlConst.staticDraw);
      _bytes = null;
    }
    return made;
  }

  /// A buffer drawn from both as indices and as something else, whose bytes
  /// were let go after its first upload.
  Uint8List _readBack() {
    final from = (_data ?? _indices)!;
    final into = JSUint8Array.withLength(sizeInBytes);
    _context.gl
      ..bindBuffer(from.target, from.buffer)
      ..getBufferSubData(from.target, 0, into);
    return Uint8List.fromList(into.toDart);
  }
}

final class _GlBuffer {
  _GlBuffer(this.target, this.buffer);

  final int target;
  final JSObject? buffer;

  // What has been written and not uploaded.
  int _from = 0, _to = 0;

  void changed(int from, int to) {
    if (from >= to) return;
    final clean = _from == _to;
    _from = clean ? from : math.min(_from, from);
    _to = clean ? to : math.max(_to, to);
  }

  JSObject? upToDate(_Buffer of) {
    if (_from < _to) {
      // On whole words, for _toJs.
      final from = _from & ~3;
      final to = math.min((_to + 3) & ~3, of.sizeInBytes);
      of._context.gl
        ..bindBuffer(target, buffer)
        ..bufferSubData(
          target,
          from,
          _toJs(Uint8List.sublistView(of._bytes!, from, to)),
        );
      _from = _to = 0;
    }
    return buffer;
  }
}

final class _View implements GpuBufferView {
  _View(this.buffer, this.offset, this.length);

  final _Buffer buffer;

  @override
  final int offset;

  @override
  final int length;

  @override
  GpuBufferView part(int start, int length) =>
      _View(buffer, offset + start, length);

  bool sameAs(_View? other) =>
      other != null &&
      identical(buffer, other.buffer) &&
      offset == other.offset &&
      length == other.length;
}

// ---- Textures -------------------------------------------------------------

final class _Texture implements ReadableGpuTexture {
  _Texture(this._context, this.desc, this._format) {
    final gl = _context.gl;
    final (internal, _, _) = _formats[_format]!;
    if (desc.samples > 1 ||
        desc.storage == GpuStorage.transient ||
        !desc.shaderRead) {
      renderbuffer = gl.createRenderbuffer();
      gl
        ..bindRenderbuffer(GlConst.renderbuffer, renderbuffer)
        ..renderbufferStorageMultisample(
          GlConst.renderbuffer,
          desc.samples > 1 ? desc.samples : 0,
          internal,
          desc.width,
          desc.height,
        );
    } else {
      texture = gl.createTexture();
      _context.bindTexture(0, this);
      gl.texStorage2D(
        target,
        desc.mipLevels,
        internal,
        desc.width,
        desc.height,
      );
    }
  }

  final _Context _context;
  final GpuFormat _format;

  @override
  final GpuTextureDesc desc;

  /// The texture, or null when it is a [renderbuffer]: one that is only
  /// drawn into.
  JSObject? texture;
  JSObject? renderbuffer;

  int get target => desc.cube ? GlConst.textureCubeMap : GlConst.texture2D;

  /// Whether the GPU can't filter it.
  bool get unfilterable =>
      !_context.floatLinear &&
      (_format == GpuFormat.rgba32f || _format == GpuFormat.r32f);

  @override
  void upload(ByteData data, {int mipLevel = 0, int slice = 0}) {
    if (_context.lost) return;
    final (internal, format, type) = _formats[_format]!;
    final width = math.max(1, desc.width >> mipLevel);
    final height = math.max(1, desc.height >> mipLevel);
    final face = desc.cube ? GlConst.textureCubeMapPositiveX + slice : target;
    final gl = _context.gl;
    _context.bindTexture(0, this);
    if (_format.isCompressed) {
      gl.compressedTexSubImage2D(
        face,
        mipLevel,
        0,
        0,
        width,
        height,
        internal,
        _toJs(Uint8List.sublistView(data)),
      );
    } else {
      gl.texSubImage2D(
        face,
        mipLevel,
        0,
        0,
        width,
        height,
        format,
        type,
        _texels(data),
      );
    }
  }

  /// [data] as the typed array WebGL asks for this format's texels in.
  JSObject _texels(ByteData data) {
    // A Float32List or Uint16List starts on a whole element.
    final aligned = data.offsetInBytes % 4 == 0
        ? data
        : ByteData.sublistView(Uint8List.fromList(Uint8List.sublistView(data)));
    switch (_format) {
      case GpuFormat.rgba32f || GpuFormat.r32f:
        return Float32List.sublistView(aligned).toJS;
      case GpuFormat.rgba16f:
        return Uint16List.sublistView(aligned).toJS;
      case GpuFormat.bgra8 || GpuFormat.bgra8Srgb:
        // WebGL has no BGRA: kept as RGBA.
        final out = Uint8List.fromList(Uint8List.sublistView(data));
        for (var i = 0; i + 3 < out.length; i += 4) {
          final blue = out[i];
          out[i] = out[i + 2];
          out[i + 2] = blue;
        }
        return out.toJS;
      default:
        return Uint8List.sublistView(data).toJS;
    }
  }

  @override
  ui.Image toImage() => _context.imageOf(this);

  @override
  Uint8List? readRgba() {
    if (_context.lost) return null;
    final gl = _context.gl;
    final width = desc.width, height = desc.height;
    gl.bindFramebuffer(GlConst.readFramebuffer, framebuffer(0, 0));
    if (_formats[_format]!.$3 == GlConst.unsignedByte) {
      final into = JSUint8Array.withLength(width * height * 4);
      gl.readPixels(
        0,
        0,
        width,
        height,
        GlConst.rgba,
        GlConst.unsignedByte,
        into,
      );
      return Uint8List.fromList(into.toDart);
    }
    final into = JSFloat32Array.withLength(width * height * 4);
    gl.readPixels(0, 0, width, height, GlConst.rgba, GlConst.float, into);
    final values = into.toDart;
    return Uint8List.fromList([
      for (final v in values) (v.clamp(0.0, 1.0) * 255).round(),
    ]);
  }

  // The framebuffers drawing into this texture first, by mip level, slice
  // and depth.
  final Map<(int, int, _Texture?), JSObject?> _framebuffers = {};

  /// A framebuffer of this texture alone, or with [depth].
  JSObject? framebuffer(int mipLevel, int slice, [_Texture? depth]) {
    final key = (mipLevel, slice, depth);
    if (_framebuffers.containsKey(key)) return _framebuffers[key];
    // Targets come and go in pools; what an old one was drawn with is let go.
    if (_framebuffers.length >= 16) _deleteFramebuffers();
    return _framebuffers[key] = _makeFramebuffer(_context, [
      (this, mipLevel, slice),
    ], depth);
  }

  void attach(int attachment, int mipLevel, int slice) {
    if (renderbuffer != null) {
      _context.gl.framebufferRenderbuffer(
        GlConst.framebuffer,
        attachment,
        GlConst.renderbuffer,
        renderbuffer,
      );
    } else {
      _context.gl.framebufferTexture2D(
        GlConst.framebuffer,
        attachment,
        desc.cube ? GlConst.textureCubeMapPositiveX + slice : target,
        texture,
        mipLevel,
      );
    }
  }

  /// Frees it now rather than when it is collected.
  void delete() {
    final gl = _context.gl;
    _context.unbind(this);
    _deleteFramebuffers();
    gl
      ..deleteTexture(texture)
      ..deleteRenderbuffer(renderbuffer);
  }

  void _deleteFramebuffers() {
    for (final framebuffer in _framebuffers.values) {
      _context.gl.deleteFramebuffer(framebuffer);
    }
    _framebuffers.clear();
  }
}

JSObject? _makeFramebuffer(
  _Context context,
  List<(_Texture, int, int)> color,
  _Texture? depth,
) {
  final gl = context.gl;
  final framebuffer = gl.createFramebuffer();
  gl.bindFramebuffer(GlConst.framebuffer, framebuffer);
  for (final (i, (texture, mipLevel, slice)) in color.indexed) {
    texture.attach(GlConst.colorAttachment0 + i, mipLevel, slice);
  }
  depth?.attach(GlConst.depthStencilAttachment, 0, 0);
  if (color.length > 1) {
    gl.drawBuffers(
      [
        for (var i = 0; i < color.length; i++)
          (GlConst.colorAttachment0 + i).toJS,
      ].toJS,
    );
  }
  final status = gl.checkFramebufferStatus(GlConst.framebuffer);
  if (status != GlConst.framebufferComplete && !context.lost) {
    gl
      ..bindFramebuffer(GlConst.framebuffer, null)
      ..deleteFramebuffer(framebuffer);
    throw StateError(
      'WebGL can not draw into ${[for (final (texture, _, _) in color) texture.desc].join(', ')}${depth == null ? '' : ' with ${depth.desc}'} '
      '(0x${status.toRadixString(16)}).',
    );
  }
  return framebuffer;
}

/// Each format as WebGL's internal format, format and type.
const _formats = <GpuFormat, (int, int, int)>{
  GpuFormat.rgba8: (GlConst.rgba8, GlConst.rgba, GlConst.unsignedByte),
  GpuFormat.rgba8Srgb: (
    GlConst.srgb8Alpha8,
    GlConst.rgba,
    GlConst.unsignedByte,
  ),
  GpuFormat.bgra8: (GlConst.rgba8, GlConst.rgba, GlConst.unsignedByte),
  GpuFormat.bgra8Srgb: (
    GlConst.srgb8Alpha8,
    GlConst.rgba,
    GlConst.unsignedByte,
  ),
  GpuFormat.rgba16f: (GlConst.rgba16f, GlConst.rgba, GlConst.halfFloat),
  GpuFormat.rgba32f: (GlConst.rgba32f, GlConst.rgba, GlConst.float),
  GpuFormat.r32f: (GlConst.r32f, GlConst.red, GlConst.float),
  GpuFormat.depth24Stencil8: (
    GlConst.depth24Stencil8,
    GlConst.depthStencil,
    GlConst.unsignedInt248,
  ),
  GpuFormat.depth32fStencil8: (
    GlConst.depth32fStencil8,
    GlConst.depthStencil,
    GlConst.float32UnsignedInt248Rev,
  ),
  // Compressed: WEBGL_compressed_texture_etc, _astc and
  // EXT_texture_compression_bptc.
  GpuFormat.etc2Rgb8: (0x9274, 0, 0),
  GpuFormat.etc2Rgb8Srgb: (0x9275, 0, 0),
  GpuFormat.etc2Rgba8: (0x9278, 0, 0),
  GpuFormat.etc2Rgba8Srgb: (0x9279, 0, 0),
  GpuFormat.astc4x4: (0x93B0, 0, 0),
  GpuFormat.astc4x4Srgb: (0x93D0, 0, 0),
  GpuFormat.astc8x8: (0x93B7, 0, 0),
  GpuFormat.astc8x8Srgb: (0x93D7, 0, 0),
  GpuFormat.bc7: (0x8E8C, 0, 0),
  GpuFormat.bc7Srgb: (0x8E8D, 0, 0),
};

// ---- Shaders --------------------------------------------------------------

final class _Library implements GpuShaderLibrary {
  _Library(this._file);

  final ShaderBundleFile _file;
  final Map<String, _Shader?> _shaders = {};

  @override
  GpuShader? operator [](String name) => _shaders.putIfAbsent(name, () {
    final shader = _file.shaders[name];
    return shader == null ? null : _Shader(shader);
  });
}

final class _Shader implements GpuShader {
  _Shader(this.bundled);

  // The line the shader compiler ends every vertex shader with for OpenGL:
  // clip z from 0..w to -w..w.
  static final RegExp _toMinusOne = RegExp(
    r'gl_Position\.z\s*=\s*2\.0\s*\*\s*gl_Position\.z\s*-\s*gl_Position\.w\s*;',
  );

  final BundledShader bundled;
  final Map<String, _Block?> _blocks = {};
  JSObject? _compiled;

  @override
  String get name => bundled.name;

  @override
  _Block? uniformBlock(String typeName) => _blocks.putIfAbsent(typeName, () {
    final block = bundled.blocks[typeName];
    return block == null ? null : _Block(block);
  });

  /// The shader, compiling: whether it compiled is asked when a program of
  /// it is first drawn with, so browsers can compile many at once.
  JSObject? compiled(_Context context) {
    final gl = context.gl;
    if (_compiled != null) return _compiled;
    final shader = gl.createShader(
      bundled.isVertex ? GlConst.vertexShader : GlConst.fragmentShader,
    );
    if (shader == null) return null;
    gl
      ..shaderSource(
        shader,
        context.zeroToOne && bundled.isVertex
            ? bundled.source.replaceAll(_toMinusOne, '')
            : bundled.source,
      )
      ..compileShader(shader);
    return _compiled = shader;
  }
}

final class _Block implements GpuUniformBlock {
  _Block(this._block);

  final BundledBlock _block;

  @override
  String get name => _block.name;

  @override
  int get sizeInBytes => _block.sizeInBytes;

  @override
  int? offsetOf(String member) => _block.offsets[member];
}

/// One vertex attribute as WebGL is told it.
typedef _Attribute = ({
  int location,
  int components,
  int type,
  bool integer,
  int offset,
});

/// A pipeline: a linked program, its uniforms' places and its vertex layout.
final class _Program implements GpuPipeline {
  _Program(this._context, this.vertex, this.fragment, GpuVertexLayout? layout) {
    final gl = _context.gl;
    // Linked now, asked about when first drawn with.
    if (gl.createProgram() case final JSObject program) {
      _program = program;
      for (final shader in [vertex, fragment]) {
        if (shader.compiled(_context) case final JSObject compiled) {
          gl.attachShader(program, compiled);
        }
      }
      gl.linkProgram(program);
    }
    var point = 0;
    for (final shader in [vertex, fragment]) {
      for (final name in shader.bundled.blocks.keys) {
        blockPoints.putIfAbsent(name, () => point++);
      }
      for (final name in shader.bundled.samplers) {
        samplerUnits.putIfAbsent(name, () => samplerUnits.length);
      }
    }
    _layOut(layout);
  }

  final _Context _context;
  JSObject? _program;
  bool _ready = false;

  @override
  final _Shader vertex;

  @override
  final _Shader fragment;

  /// Where each uniform block is bound, by type name.
  final Map<String, int> blockPoints = {};

  /// The texture unit of each sampler.
  final Map<String, int> samplerUnits = {};

  /// Each vertex buffer slot: its stride, divisor and attributes.
  final List<({int stride, int divisor, List<_Attribute> attributes})> slots =
      [];

  /// The attributes the slots feed, as bits.
  int attributes = 0;

  void _layOut(GpuVertexLayout? layout) {
    final inputs = {for (final i in vertex.bundled.inputs) i.name: i};
    if (layout == null) {
      // Interleaved in the order the shader declares them.
      if (inputs.isEmpty) return;
      slots.add((
        stride: inputs.values
            .map((i) => i.offset + i.components * 4)
            .reduce(math.max),
        divisor: 0,
        attributes: [
          for (final i in inputs.values)
            (
              location: i.location,
              components: i.components,
              type: i.isUnsigned
                  ? GlConst.unsignedInt
                  : i.isInteger
                  ? GlConst.int32
                  : GlConst.float,
              integer: i.isInteger,
              offset: i.offset,
            ),
        ],
      ));
    } else {
      for (final buffer in layout.buffers) {
        slots.add((
          stride: buffer.stride,
          divisor: buffer.perInstance ? 1 : 0,
          attributes: [
            for (final a in buffer.attributes)
              if (inputs[a.name] case final BundledInput input)
                (
                  location: input.location,
                  components: a.format.bytes ~/ 4,
                  type: switch (a.format) {
                    GpuVertexFormat.uint1 ||
                    GpuVertexFormat.uint4 => GlConst.unsignedInt,
                    GpuVertexFormat.sint1 ||
                    GpuVertexFormat.sint4 => GlConst.int32,
                    _ => GlConst.float,
                  },
                  integer: input.isInteger,
                  offset: a.offset,
                ),
          ],
        ));
      }
    }
    for (final slot in slots) {
      for (final a in slot.attributes) {
        attributes |= 1 << a.location;
      }
    }
  }

  @override
  GpuUniformBlock? uniformBlock(String typeName) =>
      vertex.uniformBlock(typeName) ?? fragment.uniformBlock(typeName);

  /// Makes it the program draws use.
  void use() {
    final program = _program;
    if (program == null) return;
    if (_ready) {
      _context.use(program);
      return;
    }
    final gl = _context.gl;
    final linked = gl.getProgramParameter(program, GlConst.linkStatus);
    if (!(linked.isA<JSBoolean>() && (linked! as JSBoolean).toDart)) {
      if (_context.lost) return;
      throw StateError(
        '${vertex.name}/${fragment.name} does not link: '
        '${gl.getProgramInfoLog(program)}\n'
        '${[
          for (final shader in [vertex, fragment])
            if (shader._compiled case final JSObject s) gl.getShaderInfoLog(s),
        ].join('\n')}',
      );
    }
    _context.use(program);
    // Draws go into textures, whose first row is the top of the picture:
    // the shaders turn clip space (+y up) over for that.
    gl.uniform1f(gl.getUniformLocation(program, '_impeller_y_flip'), -1);
    for (final MapEntry(:key, :value) in blockPoints.entries) {
      final block = gl.getUniformBlockIndex(program, key);
      if (block != GlConst.invalidIndex) {
        gl.uniformBlockBinding(program, block, value);
      }
    }
    for (final MapEntry(:key, :value) in samplerUnits.entries) {
      gl.uniform1i(gl.getUniformLocation(program, key), value);
    }
    _ready = true;
  }
}

// ---- Recording ------------------------------------------------------------

/// Commands for one submission, kept as calls and made when submitted: the
/// frame's data is then uploaded in one go, and commands given up cost
/// nothing.
final class _Commands implements GpuCommands {
  _Commands(this._context, this._frames) {
    _held.add(_frames.hold(_frames.current));
  }

  final _Context _context;
  final FrameArenas<_Buffer> _frames;
  final List<FrameArena<_Buffer>> _held = [];
  final List<_Pass> _passes = [];

  @override
  GpuPass beginPass(GpuRenderTargets targets) {
    assert(debugLoadsAsKept(targets));
    final pass = _Pass(_context, targets);
    _passes.add(pass);
    return pass;
  }

  @override
  Future<bool> submit({GpuSurfaceFrame? present}) {
    final current = _frames.current;
    if (!_held.any((arena) => identical(arena, current))) {
      _held.add(_frames.hold(current));
    }
    final held = [..._held];
    _held.clear();
    final passes = [..._passes];
    _passes.clear();
    try {
      if (!_context.lost) {
        for (final pass in passes) {
          pass.run();
        }
        if (present != null) (present as _SurfaceFrame).present();
        if (kDebugMode) _checkErrors();
      }
    } on Object {
      for (final arena in held) {
        _frames.release(arena);
      }
      rethrow;
    }
    return _context.finished().then((ok) {
      for (final arena in held) {
        _frames.release(arena);
      }
      return ok;
    });
  }

  void _checkErrors() {
    final error = _context.gl.getError();
    if (error == GlConst.noError || error == GlConst.contextLost) return;
    throw StateError('WebGL error 0x${error.toRadixString(16)}.');
  }

  @override
  void abandon() {
    _passes.clear();
    for (final arena in _held) {
      _frames.release(arena);
    }
    _held.clear();
  }
}

final class _Pass implements GpuPass {
  _Pass(this._context, this._targets);

  final _Context _context;
  final GpuRenderTargets _targets;
  final List<void Function()> _calls = [];

  // What is set as the pass is recorded, so a call repeating it is skipped.
  _Program? _program;
  final List<_View?> _vertexBuffers = [];
  (_View, GpuIndexType)? _indexBuffer;
  final Map<String, _View> _uniforms = {};
  final Map<String, (GpuTexture, GpuSampler)> _textures = {};
  (bool, bool, GpuCompare)? _depth;
  (GpuCull, bool)? _cull;
  GpuBlend? _blend;

  // Only used at a draw.
  int _mode = GlConst.triangles;

  @override
  void setPipeline(GpuPipeline pipeline) {
    if (identical(_program, pipeline)) return;
    final program = _program = pipeline as _Program;
    _vertexBuffers.clear();
    _indexBuffer = null;
    _uniforms.clear();
    _textures.clear();
    _calls.add(() {
      program.use();
      final unused = _context.enabledAttributes & ~program.attributes;
      final missing = program.attributes & ~_context.enabledAttributes;
      for (var i = 0; i < 16; i++) {
        if (unused & (1 << i) != 0) _context.gl.disableVertexAttribArray(i);
        if (missing & (1 << i) != 0) _context.gl.enableVertexAttribArray(i);
      }
      _context.enabledAttributes = program.attributes;
    });
  }

  @override
  void setVertexBuffer(int slot, GpuBufferView view) {
    final program = _requirePipeline();
    while (_vertexBuffers.length <= slot) {
      _vertexBuffers.add(null);
    }
    final v = view as _View;
    if (v.sameAs(_vertexBuffers[slot])) return;
    _vertexBuffers[slot] = v;
    if (slot >= program.slots.length) return;
    final (:stride, :divisor, :attributes) = program.slots[slot];
    _calls.add(() {
      final gl = _context.gl..bindBuffer(GlConst.arrayBuffer, v.buffer.data);
      // The upload may have bound it already, or another; bound here it is
      // the one the attributes read.
      for (final a in attributes) {
        final offset = v.offset + a.offset;
        if (a.integer) {
          gl.vertexAttribIPointer(
            a.location,
            a.components,
            a.type,
            stride,
            offset,
          );
        } else {
          gl.vertexAttribPointer(
            a.location,
            a.components,
            a.type,
            false,
            stride,
            offset,
          );
        }
        _context.divisor(a.location, divisor);
      }
    });
  }

  @override
  void setIndexBuffer(GpuBufferView view, GpuIndexType type) {
    final v = view as _View;
    final last = _indexBuffer;
    if (last != null && last.$2 == type && v.sameAs(last.$1)) return;
    _indexBuffer = (v, type);
    // Bound at the draw: making another index buffer in between binds that.
  }

  @override
  void setUniforms(String typeName, GpuBufferView view) {
    final program = _requirePipeline();
    final point = program.blockPoints[typeName];
    if (point == null) {
      throw ArgumentError.value(
        typeName,
        'typeName',
        'No uniform block in ${program.vertex.name}/${program.fragment.name}',
      );
    }
    final v = view as _View;
    if (v.sameAs(_uniforms[typeName])) return;
    _uniforms[typeName] = v;
    _calls.add(
      () => _context.gl.bindBufferRange(
        GlConst.uniformBuffer,
        point,
        v.buffer.data,
        v.offset,
        v.length,
      ),
    );
  }

  @override
  void setTexture(
    String name,
    GpuTexture texture, {
    GpuSampler sampler = GpuSampler.linearClamp,
    bool vertexStage = false,
  }) {
    final program = _requirePipeline();
    final unit = program.samplerUnits[name];
    if (unit == null) {
      throw ArgumentError.value(
        name,
        'name',
        'No sampler in ${program.vertex.name}/${program.fragment.name}',
      );
    }
    final last = _textures[name];
    if (last != null &&
        identical(last.$1, texture) &&
        identical(last.$2, sampler)) {
      return;
    }
    _textures[name] = (texture, sampler);
    final t = texture as _Texture;
    _calls.add(() {
      _context.bindTexture(unit, t);
      if (_context.sampler(sampler, nearest: t.unfilterable)
          case final JSObject made) {
        _context.bindSampler(unit, made);
      }
    });
  }

  @override
  void setDepth({
    bool test = true,
    bool write = true,
    GpuCompare compare = GpuCompare.less,
  }) {
    if (_depth == (test, write, compare)) return;
    _depth = (test, write, compare);
    final function = _compare(test ? compare : GpuCompare.always);
    _calls.add(() => _context.depth(write: write, function: function));
  }

  @override
  void setCull(GpuCull cull, {bool frontClockwise = false}) {
    if (_cull == (cull, frontClockwise)) return;
    _cull = (cull, frontClockwise);
    _calls.add(() => _context.cull(cull, frontClockwise: frontClockwise));
  }

  @override
  void setBlend(GpuBlend blend) {
    if (_blend == blend) return;
    _blend = blend;
    _calls.add(() => _context.blend(blend));
  }

  @override
  void setRegion(int x, int y, int width, int height) => _calls.add(() {
    // A texture's first row is the top of the picture: no turning round.
    _context.gl
      ..enable(GlConst.scissorTest)
      ..scissor(x, y, width, height)
      ..viewport(x, y, width, height);
  });

  @override
  void setTopology(GpuTopology topology) => _mode = switch (topology) {
    GpuTopology.triangles => GlConst.triangles,
    GpuTopology.triangleStrip => GlConst.triangleStrip,
    GpuTopology.lines => GlConst.lines,
    GpuTopology.lineStrip => GlConst.lineStrip,
    GpuTopology.points => GlConst.points,
  };

  @override
  void draw(int vertexCount, {int instances = 1}) {
    _requirePipeline();
    final mode = _mode;
    _calls.add(
      () => _context.gl.drawArraysInstanced(mode, 0, vertexCount, instances),
    );
  }

  @override
  void drawIndexed(int indexCount, {int instances = 1}) {
    _requirePipeline();
    final (view, type) =
        _indexBuffer ?? (throw StateError('Call setIndexBuffer first.'));
    final mode = _mode;
    _calls.add(
      () => _context.gl
        ..bindBuffer(GlConst.elementArrayBuffer, view.buffer.indices)
        ..drawElementsInstanced(
          mode,
          indexCount,
          type == GpuIndexType.uint16
              ? GlConst.unsignedShort
              : GlConst.unsignedInt,
          view.offset,
          instances,
        ),
    );
  }

  _Program _requirePipeline() =>
      _program ?? (throw StateError('Call setPipeline first.'));

  /// Makes the calls recorded, between the targets' load and store actions.
  void run() {
    final gl = _context.gl;
    final color = _targets.color;
    final depth = _targets.depth;
    final depthTexture = depth?.texture as _Texture?;
    for (final c in color) {
      _context.unbind(c.texture as _Texture);
    }
    if (depthTexture != null) _context.unbind(depthTexture);

    final JSObject? framebuffer;
    final single = color.length == 1;
    if (single) {
      final c = color.single;
      framebuffer = (c.texture as _Texture).framebuffer(
        c.mipLevel,
        c.slice,
        depthTexture,
      );
    } else {
      framebuffer = _makeFramebuffer(_context, [
        for (final c in color) (c.texture as _Texture, c.mipLevel, c.slice),
      ], depthTexture);
    }
    gl.bindFramebuffer(GlConst.framebuffer, framebuffer);

    // Every pass starts from the same state.
    _context
      ..depth(write: true, function: GlConst.always)
      ..cull(GpuCull.none, frontClockwise: false)
      ..blend(GpuBlend.off);
    final size = color.isEmpty ? depth!.texture.desc : color.first.texture.desc;
    final mip = color.isEmpty ? 0 : color.first.mipLevel;
    gl.viewport(
      0,
      0,
      math.max(1, size.width >> mip),
      math.max(1, size.height >> mip),
    );
    final dropped = <JSNumber>[];
    for (final (i, c) in color.indexed) {
      switch (c.load) {
        case GpuLoad.clear:
          final (r, g, b, a) = c.clear;
          gl.clearBufferfv(
            GlConst.color,
            i,
            Float32List.fromList([r, g, b, a]).toJS,
          );
        case GpuLoad.dontCare:
          dropped.add((GlConst.colorAttachment0 + i).toJS);
        case GpuLoad.load:
      }
    }
    if (depth != null) {
      switch (depth.load) {
        case GpuLoad.clear:
          gl.clearBufferfi(GlConst.depthStencil, 0, depth.clearDepth, 0);
        case GpuLoad.dontCare:
          dropped.add(GlConst.depthStencilAttachment.toJS);
        case GpuLoad.load:
      }
    }
    if (dropped.isNotEmpty) {
      gl.invalidateFramebuffer(GlConst.framebuffer, dropped.toJS);
    }
    _context.depth(write: false, function: GlConst.always);

    for (final call in _calls) {
      call();
    }
    // A region holds clears and copies back too.
    gl.disable(GlConst.scissorTest);

    // Resolve, then drop what is not kept.
    final done = <JSNumber>[];
    for (final (i, c) in color.indexed) {
      if (c.resolve case final _Texture resolve) {
        _context.unbind(resolve);
        final into = resolve.framebuffer(c.mipLevel, c.slice);
        final w = math.max(1, resolve.desc.width >> c.mipLevel);
        final h = math.max(1, resolve.desc.height >> c.mipLevel);
        gl
          ..bindFramebuffer(GlConst.readFramebuffer, framebuffer)
          ..readBuffer(GlConst.colorAttachment0 + i)
          ..bindFramebuffer(GlConst.drawFramebuffer, into)
          ..blitFramebuffer(
            0,
            0,
            w,
            h,
            0,
            0,
            w,
            h,
            GlConst.colorBufferBit,
            GlConst.nearest,
          );
      }
      if (c.store == GpuStore.dontCare || c.store == GpuStore.resolve) {
        done.add((GlConst.colorAttachment0 + i).toJS);
      }
    }
    if (depth != null && depth.store == GpuStore.dontCare) {
      done.add(GlConst.depthStencilAttachment.toJS);
    }
    gl.bindFramebuffer(GlConst.framebuffer, framebuffer);
    if (done.isNotEmpty) {
      gl.invalidateFramebuffer(GlConst.framebuffer, done.toJS);
    }
    if (!single) gl.deleteFramebuffer(framebuffer);
  }
}

int _compare(GpuCompare c) => switch (c) {
  GpuCompare.never => GlConst.never,
  GpuCompare.always => GlConst.always,
  GpuCompare.less => GlConst.less,
  GpuCompare.equal => GlConst.equal,
  GpuCompare.lessEqual => GlConst.lessEqual,
  GpuCompare.greater => GlConst.greater,
  GpuCompare.notEqual => GlConst.notEqual,
  GpuCompare.greaterEqual => GlConst.greaterEqual,
};

// ---- Surfaces -------------------------------------------------------------

/// A surface's frames are copied out as they are presented, so a texture is
/// free for the next frame at once.
final class _Surface implements GpuSurface {
  _Surface(this._context, this._width, this._height);

  final _Context _context;
  final List<_Texture> _spare = [];
  int _width, _height;
  ui.Image? _image;

  @override
  int get width => _width;

  @override
  int get height => _height;

  @override
  void resize(int width, int height) {
    if (width == _width && height == _height) return;
    _width = width;
    _height = height;
    for (final texture in _spare) {
      texture.delete();
    }
    _spare.clear();
  }

  @override
  GpuSurfaceFrame acquire() => _SurfaceFrame(
    this,
    _spare.isNotEmpty
        ? _spare.removeLast()
        : _Texture(
            _context,
            GpuTextureDesc(width: _width, height: _height, renderTarget: true),
            GpuFormat.rgba8,
          ),
  );

  void _give(_Texture texture) {
    if (texture.desc.width == _width && texture.desc.height == _height) {
      _spare.add(texture);
    } else {
      texture.delete();
    }
  }

  void _show(_Texture texture) {
    final last = _image;
    _image = _context.imageOf(texture);
    last?.dispose();
  }

  @override
  ui.Image? get image => _image?.clone();
}

final class _SurfaceFrame implements GpuSurfaceFrame {
  _SurfaceFrame(this._surface, this.texture);

  final _Surface _surface;

  @override
  final _Texture texture;

  void present() {
    _surface
      .._show(texture)
      .._give(texture);
  }

  @override
  void discard() => _surface._give(texture);
}
