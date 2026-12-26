import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:meta/meta.dart';

import 'block_compression.dart';
import 'ktx2.dart';
import 'model_import_settings.dart' show TextureCompression;
import 'texture_decode.dart';
import 'texture_image.dart';

/// The version of what [cookTexture] makes: part of [textureStamp], so a
/// change to it has every texture cooked again.
const int _textureCookerVersion = 1;

/// The picture [encoded] (PNG, JPEG, WebP) as a KTX 2 file: decoded, given
/// its mip levels — averaged as light for a colour ([srgb]), as numbers for
/// a data map — and packed as [compression] says. [TextureCompression.auto]
/// is plain pixels here. A picture whose sides aren't multiples of 4 is
/// first drawn 1 to 3 pixels larger, or stays plain when under 64 pixels.
/// Loading it is an upload. It carries its [textureStamp].
///
/// Decodes with Flutter: run it on the main isolate.
Future<Uint8List> cookTexture(
  Uint8List encoded, {
  required bool srgb,
  TextureCompression compression = TextureCompression.none,
  int maxSize = 0,
}) async {
  final levels = await buildMips(
    await decodeImage(encoded),
    srgb: srgb,
    maxSize: maxSize,
    toBlocks:
        compression != TextureCompression.auto &&
        compression != TextureCompression.none,
  );
  return Ktx2.write(
    Ktx2Texture(
      await packLevels(levels, compression, srgb: srgb) ?? levels,
      srgb: srgb,
      stamp: textureStamp(
        encoded,
        srgb: srgb,
        compression: compression,
        maxSize: maxSize,
      ),
    ),
  );
}

/// A short fingerprint of what [cookTexture] makes a texture from: a tool
/// cooks it again when the copy it has says another ([Ktx2.stampOf]).
String textureStamp(
  Uint8List encoded, {
  required bool srgb,
  TextureCompression compression = TextureCompression.none,
  int maxSize = 0,
}) {
  // FNV-1a, 32 bits, the multiply split so it is exact on the web.
  var h = 0x811C9DC5;
  void eat(List<int> bytes) {
    for (final b in bytes) {
      h ^= b;
      h = (h * 0x193 + ((h << 24) & 0xFFFFFFFF)) & 0xFFFFFFFF;
    }
  }

  eat(encoded);
  eat(
    utf8.encode(
      'texture $_textureCookerVersion $srgb ${compression.name} $maxSize',
    ),
  );
  return '${encoded.length.toRadixString(16)}-${h.toRadixString(16).padLeft(8, '0')}';
}

/// [levels] packed as [compression], in another isolate: ETC2 without
/// alpha where every pixel is solid. Null when it means plain pixels, or
/// the largest level isn't whole blocks.
@internal
Future<List<LevelImage>?> packLevels(
  List<RgbaImage> levels,
  TextureCompression compression, {
  required bool srgb,
}) async {
  final top = levels.first;
  if (compression == TextureCompression.auto ||
      compression == TextureCompression.none ||
      top.width % 4 != 0 ||
      top.height % 4 != 0) {
    return null;
  }
  return compute(_pack, (levels, compression, srgb));
}

List<LevelImage> _pack((List<RgbaImage>, TextureCompression, bool) job) {
  final (levels, compression, srgb) = job;
  final format = compression == TextureCompression.bc7
      ? BlockFormat.bc7
      : _solid(levels.first.pixels)
      ? BlockFormat.etc2Rgb
      : BlockFormat.etc2Rgba;
  return [for (final l in levels) PackedImage.of(l, format, perceptual: srgb)];
}

bool _solid(Uint8List pixels) {
  for (var i = 3; i < pixels.length; i += 4) {
    if (pixels[i] != 255) return false;
  }
  return true;
}
