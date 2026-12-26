// Import settings and cooked models: settings saved and read back, lengths
// scaled through every part of a model, materials changed by name, the
// cooked format reading back what was written, and cooking a textured
// model into ready mip levels.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/testing.dart';

Future<Uint8List> _png(int w, int h, ui.Color colour) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = colour,
  );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// A textured quad: a base colour map of [png] and a normal map of it too.
Uint8List _texturedQuad(Uint8List png) {
  final w = GlbWriter();
  final image = w.addImage(png);
  final texture = w.addTexture(image);
  final mesh = w.addMesh([
    {
      'attributes': {
        'POSITION': w.addFloats(
          [0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0],
          'VEC3',
          withBounds: true,
        ),
        'TEXCOORD_0': w.addFloats([0, 0, 1, 0, 1, 1, 0, 1], 'VEC2'),
      },
      'indices': w.addInts([0, 1, 2, 0, 2, 3], 'SCALAR', 5123, indices: true),
      'material': w.addMaterial({
        'name': 'paint',
        'pbrMetallicRoughness': {
          'baseColorTexture': {'index': texture},
        },
        'normalTexture': {'index': texture},
      }),
    },
  ]);
  w.setScene([
    w.addNode({
      'mesh': mesh,
      'translation': [0, 2, 0],
    }),
  ]);
  return w.toGlb();
}

/// An empty model holding only [materials].
ModelData _withMaterials(List<Material3DData> materials) => ModelData(
  name: 'x',
  meshes: const [],
  materials: materials,
  textures: const [],
  images: const [],
  nodes: const [],
  roots: const [],
  lights: const [],
  bounds: Aabb3(),
);

/// The stamp as the format pins it: FNV-1a over the source, each file (its
/// path, a zero, its bytes) in path order, the settings as saved and the
/// cooker's version, worked out with exact big integers.
String _referenceStamp(
  Uint8List source,
  ModelImportSettings settings,
  Map<String, Uint8List> files,
) {
  var h = BigInt.from(0x811C9DC5);
  final prime = BigInt.from(0x01000193), mask = BigInt.from(0xFFFFFFFF);
  void eat(List<int> bytes) {
    for (final b in bytes) {
      h = ((h ^ BigInt.from(b)) * prime) & mask;
    }
  }

  eat(source);
  for (final path in files.keys.toList()..sort()) {
    eat(utf8.encode(path));
    eat(const [0]);
    eat(files[path]!);
  }
  final packed = settings.textureCompression == TextureCompression.etc2 || settings.textureCompression == TextureCompression.bc7;
  // Plain textures: as settings of format 2 said it.
  eat(utf8.encode(jsonEncode({
    ...settings.toJson(),
    if (!packed) ...{'formatVersion': 2, 'textureCompression': 'none'},
  })));
  eat(utf8.encode('cooker $cookerVersion'));
  if (packed) {
    eat(utf8.encode('textures ${settings.textureCompression.name}'));
  }
  return '${source.length.toRadixString(16)}-'
      '${h.toRadixString(16).padLeft(8, '0')}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('import settings', () {
    test('are saved and read back, and a newer format is refused', () {
      const settings = ModelImportSettings(
        scale: 0.01,
        maxTextureSize: 512,
        mipmaps: false,
        textureCompression: TextureCompression.etc2,
        materials: {
          'paint': Material3DOverride(baseColor: (1, 0, 0, 1), roughness: 0.2),
        },
      );
      final back = ModelImportSettings.fromJson(settings.toJson());
      expect(back.scale, 0.01);
      expect(back.maxTextureSize, 512);
      expect(back.mipmaps, isFalse);
      expect(back.textureCompression, TextureCompression.etc2);
      expect(back.materials['paint']!.baseColor, (1.0, 0.0, 0.0, 1.0));
      expect(back.materials['paint']!.metallic, isNull);
      expect(const ModelImportSettings().isDefault, isTrue);
      expect(
        ModelImportSettings.sidecarOf('assets/a.glb'),
        'assets/a.glb.import.json',
      );
      expect(
        ModelImportSettings.cookedOf('assets/a.glb'),
        'assets/a.glb.jmodel',
      );
      expect(
        () => ModelImportSettings.fromJson({
          'formatVersion': ModelImportSettings.formatVersion + 1,
        }),
        throwsFormatException,
      );
    });

    test(
      'scale reaches vertices, nodes, joints, animations and bounds',
      () async {
        final data = await loadModelData(mannequinGlb(), name: 'm');
        final half = ModelImportSettings.scaled(data, 0.5);
        expect(half.bounds.max.y, closeTo(data.bounds.max.y * 0.5, 1e-5));
        final v0 = data.meshes.first.primitives.first.vertices,
            v1 = half.meshes.first.primitives.first.vertices;
        expect(v1[1], closeTo(v0[1] * 0.5, 1e-6));
        expect(v1[3], v0[3], reason: 'normals untouched');
        final joint = data.nodes.indexWhere((n) => n.name == 'spine');
        expect(
          half.nodes[joint].translation!.y,
          closeTo(data.nodes[joint].translation!.y * 0.5, 1e-6),
        );
        expect(
          half.nodes[joint].local.storage[13],
          closeTo(data.nodes[joint].local.storage[13] * 0.5, 1e-6),
        );
        expect(
          half.skins.first.inverseBindMatrices[13],
          closeTo(data.skins.first.inverseBindMatrices[13] * 0.5, 1e-6),
        );
        final walk = data.animations.firstWhere((a) => a.name == 'walk');
        final walkHalf = half.animations.firstWhere((a) => a.name == 'walk');
        for (final c in walk.channels.where(
          (c) => c.path == AnimationPath.translation,
        )) {
          expect(
            walkHalf.samplers[c.sampler].output.first,
            closeTo(walk.samplers[c.sampler].output.first * 0.5, 1e-6),
          );
        }
        for (final c in walk.channels.where(
          (c) => c.path == AnimationPath.rotation,
        )) {
          expect(
            identical(walkHalf.samplers[c.sampler], walk.samplers[c.sampler]),
            isTrue,
          );
        }
      },
    );
  });

  group('the cooked format', () {
    test('reads back what was written', () async {
      final data = await loadModelData(mannequinGlb(), name: 'm');
      final bytes = CookedModel.write(data, stamp: 'abc');
      expect(CookedModel.isCooked(bytes), isTrue);
      expect(CookedModel.stampOf(bytes), 'abc');
      // Not at a 4-byte boundary: views are copied, not misread.
      final shifted = Uint8List(bytes.length + 1)..setAll(1, bytes);
      for (final input in [bytes, Uint8List.sublistView(shifted, 1)]) {
        final back = CookedModel.read(input, name: 'm');
        expect(back.meshes.length, data.meshes.length);
        expect(
          back.meshes.first.primitives.first.vertices,
          data.meshes.first.primitives.first.vertices,
        );
        expect(
          back.meshes.first.primitives.first.indices,
          data.meshes.first.primitives.first.indices,
        );
        expect(
          back.meshes.first.primitives.first.skin,
          data.meshes.first.primitives.first.skin,
        );
        expect(back.nodes.map((n) => n.name), data.nodes.map((n) => n.name));
        expect(back.nodes[3].local.storage, data.nodes[3].local.storage);
        expect(back.skins.first.joints, data.skins.first.joints);
        expect(
          back.animations.map((a) => a.name),
          data.animations.map((a) => a.name),
        );
        expect(
          back.animations.first.samplers.first.output,
          data.animations.first.samplers.first.output,
        );
        expect(back.materials.first.baseColor, data.materials.first.baseColor);
        expect(back.bounds.max.y, data.bounds.max.y);
      }
    });

    test('a file cooked by an older version is not read: the model is '
        'loaded from its file and cooked again', () {
      final bytes = CookedModel.write(_withMaterials(const []), stamp: 's');
      expect(CookedModel.versionOf(bytes), CookedModel.version);
      // Format 1 stored its textures premultiplied.
      ByteData.sublistView(bytes).setUint32(4, 1, Endian.little);
      expect(CookedModel.versionOf(bytes), 1);
      expect(CookedModel.isCooked(bytes), isFalse);
      expect(CookedModel.stampOf(bytes), isNull, reason: 'so it reads stale');
      expect(
        () => CookedModel.read(bytes),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('an older version'),
          ),
        ),
      );
    });

    test('a file cooked in format 4, before textures were packed, is read', () {
      final bytes = CookedModel.write(_withMaterials(const []), stamp: 's');
      ByteData.sublistView(bytes).setUint32(4, 4, Endian.little);
      expect(CookedModel.isCooked(bytes), isTrue);
      expect(CookedModel.stampOf(bytes), 's', reason: 'so it is not cooked again');
      expect(CookedModel.read(bytes).materials, isNotNull);
    });

    test('a material keeps its UV mode, layers and glow at night', () {
      final bytes = CookedModel.write(
        _withMaterials(const [
          Material3DData(
            name: 'ground',
            uvMode: UvMode.world,
            layered: true,
            layerTiling: (1, 2, 3, 4),
          ),
          Material3DData(name: 'window', glowsAtNight: true),
        ]),
      );
      final materials = CookedModel.read(bytes).materials;
      final back = materials.first;
      expect(back.uvMode, UvMode.world);
      expect(back.layered, isTrue);
      expect(back.layerTiling, (1.0, 2.0, 3.0, 4.0));
      expect([for (final m in materials) m.glowsAtNight], [false, true]);
    });

    test('a file cut short is a FormatException, not a RangeError', () async {
      final data = await loadModelData(mannequinGlb(), name: 'm');
      final bytes = CookedModel.write(data);
      for (final length in [10, 40, bytes.length ~/ 2, bytes.length - 3]) {
        expect(
          () => CookedModel.read(Uint8List.sublistView(bytes, 0, length)),
          throwsFormatException,
          reason: 'cut at $length of ${bytes.length}',
        );
      }
    });

    test('geometry and animations are copied out of the file', () async {
      final data = await loadModelData(mannequinGlb(), name: 'm');
      final bytes = CookedModel.write(data);
      final back = CookedModel.read(bytes);
      final primitive = back.meshes.first.primitives.first;
      // A view would keep the whole file alive with the model.
      expect(identical(primitive.vertices.buffer, bytes.buffer), isFalse);
      expect(identical(primitive.indices.buffer, bytes.buffer), isFalse);
      expect(
        identical(
          back.animations.first.samplers.first.input.buffer,
          bytes.buffer,
        ),
        isFalse,
      );
      expect(
        identical(back.skins.first.inverseBindMatrices.buffer, bytes.buffer),
        isFalse,
      );
    });

    test('a file of a newer format is refused', () {
      final bytes = CookedModel.write(
        ModelData(
          name: 'x',
          meshes: const [],
          materials: const [],
          textures: const [],
          images: const [],
          nodes: const [],
          roots: const [],
          lights: const [],
          bounds: Aabb3(),
        ),
      );
      ByteData.sublistView(
        bytes,
      ).setUint32(4, CookedModel.version + 1, Endian.little);
      expect(() => CookedModel.read(bytes), throwsFormatException);
      expect(
        () => CookedModel.read(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8])),
        throwsFormatException,
      );
    });
  });

  test(
    'cooking decodes, shrinks and mips textures, and changes materials',
    () async {
      final png = await _png(64, 32, const ui.Color(0xFF3366CC));
      final source = _texturedQuad(png);
      const settings = ModelImportSettings(
        maxTextureSize: 16,
        materials: {'paint': Material3DOverride(roughness: 0.25)},
      );
      final result = await cookModel(
        source,
        name: 'quad.glb',
        settings: settings,
      );
      expect(result.warnings.join(), contains('shrunk from 64×32 to 16×8'));
      expect(result.stamp, cookStamp(source, settings));
      expect(
        cookStamp(source, const ModelImportSettings()),
        isNot(result.stamp),
      );

      final back = CookedModel.read(result.bytes);
      expect(CookedModel.stampOf(result.bytes), result.stamp);
      final levels = back.images.single.levels!;
      expect(
        [for (final l in levels) (l.width, l.height)],
        [(16, 8), (8, 4), (4, 2), (2, 1), (1, 1)],
      );
      expect(
        back.images.single.levelsSrgb,
        isTrue,
        reason: 'used as a colour map first',
      );
      expect(back.images.single.bytes, isEmpty);
      expect(
        result.textureBytes,
        levels.fold<int>(0, (n, l) => n + l.data.length),
      );
      // Blue-ish all the way down.
      final p = levels.last.data;
      expect(p[2], greaterThan(p[0]));
      expect(back.materials.single.roughness, 0.25);
      expect(result.warnings.join(), contains('both a colour and a data map'));

      final plain = await cookModel(
        source,
        name: 'quad.glb',
        settings: const ModelImportSettings(mipmaps: false),
      );
      expect(CookedModel.read(plain.bytes).images.single.levels, hasLength(1));
    },
  );

  test('textures are packed as a release asks, or as the settings do', () async {
    final source = _texturedQuad(await _png(64, 32, const ui.Color(0xFF3366CC)));
    Future<(CookedResult, List<LevelImage>)> cook(
      TextureCompression settings,
      TextureCompression release, {
      Uint8List? from,
    }) async {
      final r = await cookModel(
        from ?? source,
        name: 'quad.glb',
        settings: ModelImportSettings(textureCompression: settings),
        compression: release,
      );
      return (r, CookedModel.read(r.bytes).images.single.levels!);
    }

    const auto = TextureCompression.auto, none = TextureCompression.none;
    final (plain, plainLevels) = await cook(auto, none);
    expect(plainLevels.first, isA<RgbaImage>());
    final (etc2, etc2Levels) = await cook(auto, TextureCompression.etc2);
    expect([for (final l in etc2Levels) (l.width, l.height)], [for (final l in plainLevels) (l.width, l.height)]);
    expect({for (final l in etc2Levels) l.packing}, {BlockFormat.etc2Rgb}, reason: 'no alpha in it');
    expect(etc2.textureBytes, lessThan(plain.textureBytes / 7));
    final p = etc2Levels.last.unpacked().pixels;
    for (final (i, want) in [0x33, 0x66, 0xCC, 0xFF].indexed) {
      expect(p[i], closeTo(want, 6));
    }
    final (_, bc7Levels) = await cook(TextureCompression.bc7, TextureCompression.etc2);
    expect(bc7Levels.first.packing, BlockFormat.bc7, reason: 'the settings win over the release');
    expect((await cook(none, TextureCompression.etc2)).$2.first, isA<RgbaImage>());
    // The stamp says which.
    expect({plain.stamp, etc2.stamp}, hasLength(2));
    expect(etc2.stamp, cookStamp(source, const ModelImportSettings(), compression: TextureCompression.etc2));

    final odd = _texturedQuad(await _png(30, 32, const ui.Color(0xFF3366CC)));
    final (small, smallLevels) = await cook(auto, TextureCompression.etc2, from: odd);
    expect(smallLevels.first, isA<RgbaImage>(), reason: 'too small to be drawn larger');
    expect(small.warnings.where((w) => w.contains('pack')), isEmpty);
    final wheel = _texturedQuad(await _png(82, 74, const ui.Color(0xFF3366CC)));
    final (fitted, fittedLevels) = await cook(auto, TextureCompression.etc2, from: wheel);
    expect((fittedLevels.first.width, fittedLevels.first.height), (84, 76), reason: 'whole blocks');
    expect(fittedLevels.first.packing, BlockFormat.etc2Rgb);
    expect(fitted.warnings.where((w) => w.contains('shrunk')), isEmpty);
    expect((await cook(auto, none, from: wheel)).$2.first.width, 82, reason: 'plain pixels stay as they are');
  });

  test('settings saved before packing was made leave it open', () {
    TextureCompression read(Map<String, dynamic> json) => ModelImportSettings.fromJson(json).textureCompression;
    expect(read({'formatVersion': 2, 'textureCompression': 'none'}), TextureCompression.auto);
    expect(read({'formatVersion': 3, 'textureCompression': 'none'}), TextureCompression.none);
    expect(read({'formatVersion': 2, 'textureCompression': 'astc'}), TextureCompression.etc2);
    expect(read({'formatVersion': 3}), TextureCompression.auto);
    expect(const ModelImportSettings().isDefault, isTrue);
  });

  group('the cook stamp', () {
    test('covers every file a .gltf refers to, the settings and the '
        'cooker', () async {
      final w = GlbWriter();
      w.setScene([
        w.addNode({
          'mesh': w.addMesh([
            {
              'attributes': {
                'POSITION': w.addFloats(
                  [0, 0, 0, 1, 0, 0, 0, 1, 0],
                  'VEC3',
                  withBounds: true,
                ),
              },
            },
          ]),
        }),
      ]);
      final (json, bin) = w.toGltf(bufferUri: 'model%20data.bin');
      final source = Uint8List.fromList(utf8.encode(json));
      expect(modelFilesOf(source), ['model data.bin']);

      const settings = ModelImportSettings();
      final result = await cookModel(
        source,
        name: 'model.gltf',
        fetch: (path) async => bin,
        settings: settings,
      );
      expect(
        result.stamp,
        cookStamp(source, settings, files: {'model data.bin': bin}),
      );
      // The .bin exported again, the .gltf byte for byte the same: stale.
      final changed = Uint8List.fromList(bin)..[0] ^= 1;
      expect(
        cookStamp(source, settings, files: {'model data.bin': changed}),
        isNot(result.stamp),
      );
      expect(cookStamp(source, settings), isNot(result.stamp));
    });

    test('is FNV-1a worked out exactly, so every platform agrees', () {
      final source = Uint8List.fromList([
        for (var i = 0; i < 2000; i++) (i * 37 + 11) & 0xFF,
      ]);
      final files = {
        'b.png': Uint8List.fromList(List.filled(300, 0xFF)),
        'a.bin': Uint8List.fromList([1, 2, 3]),
      };
      const settings = ModelImportSettings(scale: 0.5);
      expect(
        cookStamp(source, settings, files: files),
        _referenceStamp(source, settings, files),
      );
      expect(
        cookStamp(source, settings),
        _referenceStamp(source, settings, const {}),
      );
    });
  });

  group('material overrides', () {
    test('change only what they name', () {
      const base = Material3DData(
        name: 'm',
        baseColorTexture: TextureRef(2),
        roughness: 0.9,
        alphaMode: AlphaMode.mask,
        uvMode: UvMode.world,
        layered: true,
        layerTiling: (1, 2, 3, 4),
      );
      final changed = const Material3DOverride(
        roughness: 0.25,
        unlit: true,
      ).applyTo(base);
      expect(changed.roughness, 0.25);
      expect(changed.unlit, isTrue);
      expect(changed.name, 'm');
      expect(changed.baseColorTexture!.texture, 2);
      expect(changed.alphaMode, AlphaMode.mask);
      expect(changed.uvMode, UvMode.world, reason: 'kept, not reset');
      expect(changed.layered, isTrue);
      expect(changed.layerTiling, (1.0, 2.0, 3.0, 4.0));
      expect(const Material3DOverride().isEmpty, isTrue);
      expect(
        Material3DOverride.fromJson(
          const Material3DOverride(metallic: 0.5).toJson(),
        ).metallic,
        0.5,
      );
    });
  });
}
