import 'dart:convert';
import 'dart:typed_data';

import 'block_compression.dart';
import 'texture_image.dart';

/// A texture ready for the GPU, as a KTX 2 file holds it: every mip level,
/// as pixels or blocks.
final class Ktx2Texture {
  /// [levels], largest first, all of a kind.
  const Ktx2Texture(this.levels, {required this.srgb, this.stamp});

  /// Its levels, largest first.
  final List<LevelImage> levels;

  /// Whether it holds colour (sRGB) rather than numbers.
  final bool srgb;

  /// What it was made from, as the tool that made it wrote down.
  final String? stamp;
}

/// Reads and writes KTX 2, Khronos' file for GPU textures: a PNG's or
/// JPEG's pixels decoded, mipped and packed beforehand, so loading it is
/// an upload.
///
/// Reads 2-D textures of RGBA8, ETC2 and BC7 without supercompression,
/// which is what [write] makes and other tools can export.
abstract final class Ktx2 {
  static const List<int> _magic = [
    0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A, //
  ];

  static const String _stampKey = 'JGEstamp';

  /// How a KTX 2 file's name ends.
  static const String extension = '.ktx2';

  /// Where the cooked form of the picture at [path] is kept; a game loads
  /// it in place of the picture when it is there.
  static String cookedOf(String path) => '$path$extension';

  /// Vulkan's numbers for the formats: plain, then sRGB. A null format is
  /// RGBA8.
  static const Map<BlockFormat?, (int, int)> _formats = {
    null: (37, 43),
    BlockFormat.etc2Rgb: (147, 148),
    BlockFormat.etc2Rgba: (151, 152),
    BlockFormat.bc7: (145, 146),
  };

  /// Whether [bytes] start like a KTX 2 file.
  static bool isKtx2(Uint8List bytes) {
    if (bytes.length < 80) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  /// [texture] as a file.
  static Uint8List write(Ktx2Texture texture) {
    final levels = texture.levels;
    final format = switch (levels.first) {
      PackedImage(:final format) => format,
      RgbaImage() => null,
    };
    final blockBytes = format?.blockBytes ?? 4;
    final description = _description(format, texture.srgb);
    final pairs = _pairs({
      _stampKey: ?texture.stamp,
      'KTXwriter': 'Just Game Engine',
    });
    final described = 80 + levels.length * 24;
    final paired = described + description.length;
    int aligned(int n) => (n + blockBytes - 1) ~/ blockBytes * blockBytes;
    var length = aligned(paired + pairs.length);
    // The smallest level first, as the format has it.
    final at = List.filled(levels.length, 0);
    for (var i = levels.length - 1; i >= 0; i--) {
      at[i] = length;
      length = aligned(length + levels[i].data.length);
    }
    final out = Uint8List(length)..setAll(0, _magic);
    final view = ByteData.sublistView(out);
    final (plain, srgb) = _formats[format]!;
    for (final (i, v) in [
      texture.srgb ? srgb : plain,
      1, // bytes in a unit an endian swap would turn round
      levels.first.width,
      levels.first.height,
      0, // depth
      0, // layers
      1, // faces
      levels.length,
      0, // no supercompression
      described,
      description.length,
      paired,
      pairs.length,
    ].indexed) {
      view.setUint32(12 + i * 4, v, Endian.little);
    }
    for (final (i, level) in levels.indexed) {
      final entry = 80 + i * 24;
      view
        ..setUint32(entry, at[i], Endian.little)
        ..setUint32(entry + 8, level.data.length, Endian.little)
        ..setUint32(entry + 16, level.data.length, Endian.little);
      out.setAll(at[i], level.data);
    }
    out
      ..setAll(described, description)
      ..setAll(paired, pairs);
    return out;
  }

  /// What [bytes] were made from ([Ktx2Texture.stamp]); null when they
  /// don't say.
  static String? stampOf(Uint8List bytes) {
    if (!isKtx2(bytes)) return null;
    final view = ByteData.sublistView(bytes);
    var at = view.getUint32(56, Endian.little);
    final end = at + view.getUint32(60, Endian.little);
    if (end > bytes.length) return null;
    while (at + 4 <= end) {
      final length = view.getUint32(at, Endian.little);
      at += 4;
      if (at + length > end) return null;
      final pair = Uint8List.sublistView(bytes, at, at + length);
      final zero = pair.indexOf(0);
      if (zero > 0 && ascii.decode(pair.sublist(0, zero), allowInvalid: true) == _stampKey) {
        return utf8.decode(
          pair.sublist(zero + 1, pair.length - (pair.last == 0 ? 1 : 0)),
          allowMalformed: true,
        );
      }
      at += (length + 3) & ~3;
    }
    return null;
  }

  /// The texture in [bytes], its levels views into them. Throws a
  /// [FormatException] that says what is wrong for a file that is not
  /// KTX 2, is cut short, or holds something not read here; [name] is
  /// what the message calls it.
  static Ktx2Texture read(Uint8List bytes, {String? name}) {
    Never bad(String why) =>
        throw FormatException('${name ?? 'This texture'} $why');
    if (!isKtx2(bytes)) bad('is not a KTX 2 file.');
    final view = ByteData.sublistView(bytes);
    int word(int i) => view.getUint32(12 + i * 4, Endian.little);
    final number = word(0);
    BlockFormat? format;
    bool? srgb;
    for (final MapEntry(:key, value: (plain, coloured)) in _formats.entries) {
      if (number != plain && number != coloured) continue;
      format = key;
      srgb = number == coloured;
    }
    if (srgb == null) {
      bad(
        'has a format not read here (Vulkan\'s $number): save it as RGBA8, '
        'ETC2 or BC7.',
      );
    }
    final width = word(2), height = word(3), count = word(7);
    if (width == 0 || height == 0 || word(4) > 1 || word(5) > 1 || word(6) != 1) {
      bad('is not one 2-D picture.');
    }
    if (word(8) != 0) {
      bad('is supercompressed: save it without Basis, Zstandard or ZLIB.');
    }
    // Zero levels: one, the rest left to be made.
    final levels = <LevelImage>[];
    for (var i = 0; i < (count == 0 ? 1 : count); i++) {
      final entry = 80 + i * 24;
      if (entry + 24 > bytes.length) bad('is cut short.');
      final at = view.getUint32(entry, Endian.little);
      final length = view.getUint32(entry + 8, Endian.little);
      final w = width >> i == 0 ? 1 : width >> i;
      final h = height >> i == 0 ? 1 : height >> i;
      final needs = format?.bytesFor(w, h) ?? w * h * 4;
      if (length < needs ||
          at + length > bytes.length ||
          view.getUint32(entry + 4, Endian.little) != 0) {
        bad('is cut short.');
      }
      final data = Uint8List.sublistView(bytes, at, at + needs);
      levels.add(
        format == null
            ? RgbaImage(w, h, data)
            : PackedImage(w, h, format, data),
      );
    }
    return Ktx2Texture(levels, srgb: srgb, stamp: stampOf(bytes));
  }

  /// The basic data format descriptor: what a tool without Vulkan's list
  /// reads the format from.
  static Uint8List _description(BlockFormat? format, bool srgb) {
    // Each sample: its first bit, its length in bits less one, its channel,
    // the highest value.
    final (model, samples) = switch (format) {
      null => (
        1,
        [
          for (final (i, c) in const [0, 1, 2, 15].indexed) (i * 8, 7, c, 255),
        ],
      ),
      BlockFormat.etc2Rgb => (161, [(0, 63, 2, 0xFFFFFFFF)]),
      BlockFormat.etc2Rgba => (
        161,
        [(0, 63, 15, 0xFFFFFFFF), (64, 63, 2, 0xFFFFFFFF)],
      ),
      BlockFormat.bc7 => (134, [(0, 127, 0, 0xFFFFFFFF)]),
    };
    final size = 24 + samples.length * 16;
    final out = Uint8List(4 + size);
    final view = ByteData.sublistView(out)
      ..setUint32(0, 4 + size, Endian.little)
      ..setUint16(8, 2, Endian.little)
      ..setUint16(10, size, Endian.little);
    out
      ..[12] = model
      ..[13] =
          1 // BT.709's colours
      ..[14] = srgb ? 2 : 1
      ..[16] = format == null ? 0 : 3
      ..[17] = format == null ? 0 : 3
      ..[20] = format?.blockBytes ?? 4;
    for (final (i, (bit, length, channel, most)) in samples.indexed) {
      final at = 28 + i * 16;
      view.setUint16(at, bit, Endian.little);
      out
        ..[at + 2] = length
        // Alpha is never sRGB: marked linear.
        ..[at + 3] = channel | (channel == 15 && srgb ? 0x10 : 0);
      view.setUint32(at + 12, most, Endian.little);
    }
    return out;
  }

  static Uint8List _pairs(Map<String, String> pairs) {
    final out = BytesBuilder();
    for (final MapEntry(:key, :value) in pairs.entries) {
      final pair = [...utf8.encode(key), 0, ...utf8.encode(value), 0];
      out
        ..add(
          Uint8List(4)
            ..buffer.asByteData().setUint32(0, pair.length, Endian.little),
        )
        ..add(pair)
        ..add(Uint8List(-pair.length & 3));
    }
    return out.takeBytes();
  }
}
