import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import 'cooked_model.dart';
import 'model_data.dart';
import 'model_import_settings.dart';
import 'model_lods.dart';
import 'model_loader.dart';
import 'texture_cooker.dart';
import 'texture_decode.dart';
import 'texture_image.dart';

/// What [cookModel] made.
final class CookedResult {
  /// [bytes] of the cooked file, with what to tell the author.
  const CookedResult(
    this.bytes,
    this.warnings, {
    required this.textureBytes,
    required this.stamp,
  });

  /// The cooked file (`.jmodel`).
  final Uint8List bytes;

  /// Things the author should know: a feature not cooked, a texture shrunk.
  final List<String> warnings;

  /// Bytes of texture data in it, all levels.
  final int textureBytes;

  /// What it was cooked from; see [cookStamp].
  final String stamp;
}

/// The version of what [cookModel] makes. Bumped with every change to
/// cooking (how textures are decoded, what the cooked file holds), so a
/// model cooked before has another [cookStamp] and is cooked again.
///
/// 2: textures keep straight alpha; materials keep their UV mode and
/// layers. 3: morph targets. 4: levels of detail.
const int cookerVersion = 4;

/// A short fingerprint of what a cooked model is made from: the model file
/// [source], every file it refers to ([files]: a `.gltf`'s buffers and
/// images, by the paths [modelFilesOf] lists), its [settings] and the
/// [cookerVersion]. A cooked model carries it ([CookedModel.stampOf]), so a
/// tool can tell when it needs cooking again: a texture repainted, a
/// buffer exported again or the cooker changed, as well as the file or its
/// settings. The same on every platform, the web included.
///
/// [compression] is what the settings' [TextureCompression.auto] means, as
/// [cookModel] is given it.
String cookStamp(
  Uint8List source,
  ModelImportSettings settings, {
  Map<String, Uint8List> files = const {},
  ModelLodBuilder? lodBuilder,
  TextureCompression compression = TextureCompression.none,
}) {
  // FNV-1a, 32 bits. The multiply by the FNV prime (2^24 + 0x193) is split
  // so no product passes 2^53: exact where integers are doubles (the web).
  var h = 0x811C9DC5;
  void eat(List<int> bytes) {
    for (final b in bytes) {
      h ^= b;
      h = (h * 0x193 + ((h << 24) & 0xFFFFFFFF)) & 0xFFFFFFFF;
    }
  }

  eat(source);
  for (final path in files.keys.toList()..sort()) {
    eat(utf8.encode(path));
    eat(const [0]);
    eat(files[path]!);
  }
  // Said only when textures are packed: a model cooked before they could be
  // is as it would be cooked now.
  final packing = settings.textureCompression.or(compression);
  final packed = packing != TextureCompression.none;
  eat(
    utf8.encode(
      jsonEncode({
        ...settings.toJson(),
        if (!packed) ...{'formatVersion': 2, 'textureCompression': 'none'},
      }),
    ),
  );
  eat(utf8.encode('cooker $cookerVersion'));
  if (lodBuilder != null && settings.lods != null && !settings.lods!.isEmpty) {
    eat(utf8.encode('lods ${lodBuilder.id}'));
  }
  if (packed) eat(utf8.encode('textures ${packing.name}'));
  return '${source.length.toRadixString(16)}-${h.toRadixString(16).padLeft(8, '0')}';
}

/// Cooks the model file [source] (`.glb` or `.gltf`, named [name]; [fetch]
/// reads files a `.gltf` refers to) with [settings]: lengths scaled,
/// materials changed, every texture decoded, shrunk to
/// [ModelImportSettings.maxTextureSize] and given its mip levels (sRGB
/// averaged for colour maps, linear for data maps). The result loads with
/// no glTF parsing and no image decoding, and is stamped ([cookStamp]) with
/// every file it was made from.
///
/// With [ModelImportSettings.lods] and a [lodBuilder], its levels of detail
/// are built too (in another isolate) and kept in the cooked file; without
/// a builder they are not, and a warning says so.
///
/// Textures are packed as [ModelImportSettings.textureCompression] says,
/// [compression] being what its `auto` means: plain pixels, unless a
/// release for a platform is cooked. One whose sides aren't whole blocks (4
/// pixels) is first drawn 1 to 3 pixels larger, or stays plain when it is
/// under 64 pixels.
///
/// Decodes images with Flutter: run it on the main isolate.
Future<CookedResult> cookModel(
  Uint8List source, {
  required String name,
  ModelFetch? fetch,
  ModelImportSettings settings = const ModelImportSettings(),
  ModelLodBuilder? lodBuilder,
  TextureCompression compression = TextureCompression.none,
}) async {
  // What the model refers to, as read: the stamp covers it.
  final files = <String, Uint8List>{};
  var data = settings.apply(
    await loadModelData(
      source,
      name: name,
      fetch: fetch == null
          ? null
          : (path) async => files[path] = await fetch(path),
    ),
  );
  final warnings = <String>[];
  final lods = settings.lods;
  if (lods != null && !lods.isEmpty) {
    if (lodBuilder == null) {
      warnings.add('Its levels of detail are not built: nothing to build them with was given to the cooker.');
    } else {
      data = await compute(_buildLods, (lodBuilder, data, lods));
    }
  }
  final packing = settings.textureCompression.or(compression);

  // Which images are colour (sRGB) and which hold data.
  final color = <int>{}, plain = <int>{};
  void use(TextureRef? ref, {required bool srgb}) {
    if (ref == null || ref.texture >= data.textures.length) return;
    final image = data.textures[ref.texture].image;
    if (image == null) return;
    (srgb ? color : plain).add(image);
  }

  for (final m in data.materials) {
    use(m.baseColorTexture, srgb: true);
    use(m.emissiveTexture, srgb: true);
    use(m.metallicRoughnessTexture, srgb: false);
    use(m.normalTexture, srgb: false);
    use(m.occlusionTexture, srgb: false);
  }

  var textureBytes = 0;
  final images = <ImageData>[];
  for (var i = 0; i < data.images.length; i++) {
    final image = data.images[i];
    if (image.bytes.isEmpty || (!color.contains(i) && !plain.contains(i))) {
      // Unused, or nothing to decode: kept as it is (unused: dropped).
      images.add(ImageData(Uint8List(0), image.mimeType, image.name));
      continue;
    }
    final srgb = color.contains(i);
    if (srgb && plain.contains(i)) {
      warnings.add(
        'Image ${image.name ?? i} is both a colour and a data map; its levels are averaged as colour.',
      );
    }
    final RgbaImage top;
    try {
      top = await decodeImage(image.bytes);
    } on Object catch (error) {
      warnings.add(
        'Image ${image.name ?? i} could not be decoded ($error); it is left out.',
      );
      images.add(ImageData(Uint8List(0), image.mimeType, image.name));
      continue;
    }
    // Shrunk to the limit and mipped in a background isolate.
    var levels = <LevelImage>[
      ...await buildMips(
        top,
        srgb: srgb,
        maxLevels: settings.mipmaps ? null : 1,
        maxSize: settings.maxTextureSize,
        toBlocks: packing != TextureCompression.none,
      ),
    ];
    final first = levels.first;
    if (first.width < top.width || first.height < top.height) {
      warnings.add(
        'Image ${image.name ?? i} shrunk from ${top.width}×${top.height} to '
        '${first.width}×${first.height}.',
      );
    }
    if (packing != TextureCompression.none) {
      final packed = await packLevels(levels.cast(), packing, srgb: srgb);
      // Null for a small one whose sides are not whole blocks: it stays plain.
      if (packed != null) levels = packed;
    }
    for (final l in levels) {
      textureBytes += l.data.length;
    }
    images.add(
      ImageData(
        Uint8List(0),
        image.mimeType,
        image.name,
        levels: levels,
        levelsSrgb: srgb,
      ),
    );
  }

  final stamp = cookStamp(source, settings, files: files, lodBuilder: lodBuilder, compression: compression);
  final cooked = ModelData(
    name: data.name,
    meshes: data.meshes,
    materials: data.materials,
    textures: data.textures,
    images: images,
    nodes: data.nodes,
    roots: data.roots,
    lights: data.lights,
    bounds: data.bounds,
    skins: data.skins,
    animations: data.animations,
    warnings: [...data.warnings, ...warnings],
    lods: data.lods,
  );
  return CookedResult(
    CookedModel.write(cooked, stamp: stamp),
    [...data.warnings, ...warnings],
    textureBytes: textureBytes,
    stamp: stamp,
  );
}

/// The cooked model [cooked], one a tool made with no model file behind it
/// (an HLOD's proxies), with its textures packed as [compression] and the
/// rest as it was. Its stamp is [cookStamp] of [cooked] itself.
///
/// Throws a [FormatException] for a file [CookedModel.read] refuses.
Future<CookedResult> repackModel(
  Uint8List cooked, {
  required String name,
  required TextureCompression compression,
}) async {
  final data = CookedModel.read(cooked, name: name);
  final warnings = <String>[];
  final images = <ImageData>[];
  var textureBytes = 0;
  for (final image in data.images) {
    var levels = image.levels;
    if (levels != null && levels.every((l) => l is RgbaImage)) {
      final packed = await packLevels(levels.cast(), compression, srgb: image.levelsSrgb);
      if (packed != null) {
        levels = packed;
      } else if (compression != TextureCompression.none && compression != TextureCompression.auto) {
        warnings.add(
          'Image ${image.name ?? images.length} is ${levels.first.width}×${levels.first.height}: not packed, as its '
          'sides are not multiples of 4 pixels.',
        );
      }
    }
    for (final l in levels ?? const <LevelImage>[]) {
      textureBytes += l.data.length;
    }
    images.add(
      ImageData(image.bytes, image.mimeType, image.name, levels: levels, levelsSrgb: image.levelsSrgb),
    );
  }
  final stamp = cookStamp(cooked, const ModelImportSettings(), compression: compression);
  return CookedResult(
    CookedModel.write(
      ModelData(
        name: data.name,
        meshes: data.meshes,
        materials: data.materials,
        textures: data.textures,
        images: images,
        nodes: data.nodes,
        roots: data.roots,
        lights: data.lights,
        bounds: data.bounds,
        skins: data.skins,
        animations: data.animations,
        warnings: data.warnings,
        lods: data.lods,
      ),
      stamp: stamp,
    ),
    warnings,
    textureBytes: textureBytes,
    stamp: stamp,
  );
}

ModelData _buildLods((ModelLodBuilder, ModelData, ModelLodSettings) job) => job.$1.build(job.$2, job.$3);
