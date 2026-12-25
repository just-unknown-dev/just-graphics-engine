import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

/// A compiled shader bundle (`*.shaderbundle`), read without Flutter GPU:
/// the OpenGL ES stages of the shaders in it, for the WebGL 2 backend.
///
/// The file is a FlatBuffer that Flutter's shader compiler, `impellerc`,
/// writes (`impeller/shader_bundle/shader_bundle.fbs` in the Flutter
/// repository). It carries each shader's source with its inputs and uniform
/// blocks already reflected.
@internal
final class ShaderBundleFile {
  ShaderBundleFile._(this.shaders);

  /// The format this reads (`ShaderBundleFormatVersion.kVersion`).
  static const int formatVersion = 2;

  /// The shaders with an OpenGL ES stage, by name.
  final Map<String, BundledShader> shaders;

  /// Reads the bundle in [data]. Throws a [FormatException] for a file that
  /// is no shader bundle, or one of another format version.
  factory ShaderBundleFile.parse(ByteData data) {
    if (data.lengthInBytes < 8 ||
        data.getUint8(4) != 0x49 || // IPSB
        data.getUint8(5) != 0x50 ||
        data.getUint8(6) != 0x53 ||
        data.getUint8(7) != 0x42) {
      throw const FormatException('Not a shader bundle.');
    }
    final root = _Table(data, data.getUint32(0, Endian.little));
    final version = root.integer(1);
    if (version != formatVersion) {
      throw FormatException(
        'A shader bundle of format $version; this reads $formatVersion. '
        'Build it again with this Flutter SDK.',
      );
    }
    final shaders = <String, BundledShader>{};
    for (final shader in root.tables(0)) {
      final name = shader.string(0);
      final stage = shader.table(3);
      if (name == null || stage == null) continue;
      shaders[name] = BundledShader._read(name, stage);
    }
    return ShaderBundleFile._(shaders);
  }
}

/// One shader's OpenGL ES stage.
@internal
final class BundledShader {
  BundledShader._({
    required this.name,
    required this.isVertex,
    required this.source,
    required this.inputs,
    required this.blocks,
    required this.samplers,
  });

  factory BundledShader._read(String name, _Table stage) => BundledShader._(
    name: name,
    isVertex: stage.byte(0) == 0,
    source: utf8.decode(stage.bytes(5)),
    inputs: [
      for (final i in stage.tables(2))
        BundledInput._(
          name: i.string(0) ?? '',
          location: i.integer(1),
          type: i.integer(4),
          components: i.integer(6),
          offset: i.integer(8),
        ),
    ],
    blocks: {
      for (final b in stage.tables(3))
        b.string(0) ?? '': BundledBlock._(
          name: b.string(0) ?? '',
          sizeInBytes: b.integer(4),
          offsets: {
            for (final f in b.tables(5)) f.string(0) ?? '': f.integer(2),
          },
        ),
    },
    samplers: [for (final t in stage.tables(4)) t.string(0) ?? ''],
  );

  /// Its name in the bundle.
  final String name;

  /// Whether it is a vertex shader (else a fragment shader).
  final bool isVertex;

  /// GLSL ES 3.00 source.
  final String source;

  /// A vertex shader's inputs.
  final List<BundledInput> inputs;

  /// Uniform blocks, by their GLSL type name.
  final Map<String, BundledBlock> blocks;

  /// The names of its sampler uniforms.
  final List<String> samplers;
}

/// A vertex shader's `in` variable.
@internal
final class BundledInput {
  BundledInput._({
    required this.name,
    required this.location,
    required this.type,
    required this.components,
    required this.offset,
  });

  /// Its name.
  final String name;

  /// Its attribute location.
  final int location;

  /// `InputDataType` in the bundle's schema: 5 for `int`, 6 for `uint`, 9
  /// for `float`.
  final int type;

  /// 1 to 4.
  final int components;

  /// Where it starts when all inputs are interleaved in one buffer.
  final int offset;

  /// Whether the shader reads it as integers.
  bool get isInteger => type == 5 || type == 6;

  /// Whether those integers are unsigned.
  bool get isUnsigned => type == 6;
}

/// A uniform block's `std140` layout.
@internal
final class BundledBlock {
  BundledBlock._({
    required this.name,
    required this.sizeInBytes,
    required this.offsets,
  });

  /// Its GLSL type name.
  final String name;

  /// Its size, padding included.
  final int sizeInBytes;

  /// Where each member starts, by name.
  final Map<String, int> offsets;
}

/// A FlatBuffer table: fields by their place in the schema, absent ones
/// reading as their default (0, empty or null).
final class _Table {
  _Table(this._data, this._at) {
    _vtable = _at - _data.getInt32(_at, Endian.little);
    _vtableSize = _data.getUint16(_vtable, Endian.little);
  }

  final ByteData _data;
  final int _at;
  late final int _vtable;
  late final int _vtableSize;

  /// Where field [index] is, or 0 when it is absent.
  int _field(int index) {
    final entry = 4 + 2 * index;
    if (entry >= _vtableSize) return 0;
    final offset = _data.getUint16(_vtable + entry, Endian.little);
    return offset == 0 ? 0 : _at + offset;
  }

  int _follow(int at) => at + _data.getUint32(at, Endian.little);

  int byte(int index) {
    final at = _field(index);
    return at == 0 ? 0 : _data.getUint8(at);
  }

  /// A `uint32`, or a `uint64`'s low half: no size or place in a bundle
  /// comes near 2^32, and JavaScript has no 64-bit reads.
  int integer(int index) {
    final at = _field(index);
    return at == 0 ? 0 : _data.getUint32(at, Endian.little);
  }

  Uint8List bytes(int index) {
    final at = _field(index);
    if (at == 0) return Uint8List(0);
    final vector = _follow(at);
    return Uint8List.sublistView(
      _data,
      vector + 4,
      vector + 4 + _data.getUint32(vector, Endian.little),
    );
  }

  String? string(int index) =>
      _field(index) == 0 ? null : utf8.decode(bytes(index));

  _Table? table(int index) {
    final at = _field(index);
    return at == 0 ? null : _Table(_data, _follow(at));
  }

  List<_Table> tables(int index) {
    final at = _field(index);
    if (at == 0) return const [];
    final vector = _follow(at);
    final count = _data.getUint32(vector, Endian.little);
    return [
      for (var i = 0; i < count; i++)
        _Table(_data, _follow(vector + 4 + 4 * i)),
    ];
  }
}
