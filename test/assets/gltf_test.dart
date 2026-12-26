import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/src/assets/gltf/gltf_to_model.dart'
    show decodeDataUri, externalUris;
import 'package:just_graphics_engine/testing.dart';

/// A right triangle in the XY plane with normals facing +Z.
Map<String, dynamic> _triangle(
  GlbWriter w, {
  int? material,
  bool normals = true,
}) => {
  'attributes': {
    'POSITION': w.addFloats(
      [0, 0, 0, 1, 0, 0, 0, 1, 0],
      'VEC3',
      withBounds: true,
    ),
    if (normals) 'NORMAL': w.addFloats([0, 0, 1, 0, 0, 1, 0, 0, 1], 'VEC3'),
  },
  'material': ?material,
};

Future<ModelData> _load(Uint8List bytes, {ModelFetch? fetch}) =>
    loadModelData(bytes, name: 'test', fetch: fetch);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a node hierarchy composes transforms, and bounds follow them',
    () async {
      final w = GlbWriter();
      final mesh = w.addMesh([_triangle(w)]);
      final child = w.addNode({
        'mesh': mesh,
        'translation': [10, 0, 0],
      });
      final root = w.addNode({
        'children': [child],
        'scale': [2, 2, 2],
      });
      w.setScene([root]);
      final model = await _load(w.toGlb());

      expect(model.roots, [root]);
      expect(model.meshes.single.primitives.single.vertexCount, 3);
      // Child at x 10 inside a root scaled 2: the triangle spans x 20..22.
      expect(model.bounds.min.x, closeTo(20, 1e-9));
      expect(model.bounds.max.x, closeTo(22, 1e-9));
      expect(model.bounds.max.y, closeTo(2, 1e-9));
      final seen = <int>[];
      model.forEachNode((node, _) => seen.add(node));
      expect(seen, [root, child]);
    },
  );

  test(
    'primitives keep their own materials; defaults follow the spec',
    () async {
      final w = GlbWriter();
      final red = w.addMaterial({
        'pbrMetallicRoughness': {
          'baseColorFactor': [1, 0, 0, 1],
          'metallicFactor': 0,
          'roughnessFactor': 0.5,
        },
        'alphaMode': 'MASK',
        'alphaCutoff': 0.25,
        'doubleSided': true,
        'emissiveFactor': [1, 1, 0],
        'extensions': {
          'KHR_materials_emissive_strength': {'emissiveStrength': 4},
          'KHR_materials_unlit': <String, dynamic>{},
        },
        'extras': {'glowsAtNight': 1},
      });
      final plain = w.addMaterial(<String, dynamic>{});
      w.setScene([
        w.addNode({
          'mesh': w.addMesh([
            _triangle(w, material: red),
            _triangle(w, material: plain),
          ]),
        }),
      ]);
      final model = await _load(w.toGlb());

      final primitives = model.meshes.single.primitives;
      expect(primitives.map((p) => p.material), [red, plain]);
      final m = model.materials[red];
      expect(m.baseColor, (1.0, 0.0, 0.0, 1.0));
      expect((m.metallic, m.roughness), (0.0, 0.5));
      expect(
        (m.alphaMode, m.alphaCutoff, m.doubleSided),
        (AlphaMode.mask, 0.25, true),
      );
      expect(
        (m.emissive, m.emissiveStrength, m.unlit),
        ((1.0, 1.0, 0.0), 4.0, true),
      );
      expect(m.glowsAtNight, isTrue);
      final d = model.materials[plain];
      expect(
        (d.metallic, d.roughness, d.alphaMode, d.unlit),
        (1.0, 1.0, AlphaMode.opaque, false),
      );
      expect(d.glowsAtNight, isFalse);
    },
  );

  test(
    'quantized positions (KHR_mesh_quantization) and normalized UVs',
    () async {
      final w = GlbWriter()..json['extensionsUsed'] = ['KHR_mesh_quantization'];
      final mesh = w.addMesh([
        {
          'attributes': {
            'POSITION': w.addInts(
              [0, 0, 0, 100, 0, 0, 0, 100, 0],
              'VEC3',
              5122,
            ),
            'NORMAL': w.addFloats([0, 0, 1, 0, 0, 1, 0, 0, 1], 'VEC3'),
            'TEXCOORD_0': w.addInts(
              [0, 0, 65535, 0, 0, 65535],
              'VEC2',
              5123,
              normalized: true,
            ),
          },
        },
      ]);
      w.setScene([
        w.addNode({
          'mesh': mesh,
          'scale': [0.01, 0.01, 0.01],
        }),
      ]);
      final model = await _load(w.toGlb());
      final v = model.meshes.single.primitives.single.vertices;
      expect(v[kVertexFloats], 100, reason: 'raw quantized x of vertex 1');
      expect(
        v[kVertexFloats + 10],
        closeTo(1, 1e-6),
        reason: 'u of vertex 1, normalized',
      );
      expect(
        model.bounds.max.x,
        closeTo(1, 1e-9),
        reason: 'the node scale dequantizes',
      );
    },
  );

  test(
    'a sparse accessor starts as zeros and substitutes its values',
    () async {
      final w = GlbWriter();
      final mesh = w.addMesh([
        {
          'attributes': {
            'POSITION': w.addSparse(3, 'VEC3', [1, 2], [1, 0, 0, 0, 1, 0]),
            'NORMAL': w.addFloats([0, 0, 1, 0, 0, 1, 0, 0, 1], 'VEC3'),
          },
        },
      ]);
      w.setScene([
        w.addNode({'mesh': mesh}),
      ]);
      final p = (await _load(w.toGlb())).meshes.single.primitives.single;
      expect([p.vertices[0], p.vertices[16], p.vertices[33]], [0, 1, 1]);
      expect(p.bounds.max.x, 1);
    },
  );

  test('missing normals become flat normals, one vertex per corner', () async {
    final w = GlbWriter();
    final mesh = w.addMesh([
      {
        ..._triangle(w, normals: false),
        'indices': w.addInts([0, 1, 2], 'SCALAR', 5123, indices: true),
      },
    ]);
    w.setScene([
      w.addNode({'mesh': mesh}),
    ]);
    final p = (await _load(w.toGlb())).meshes.single.primitives.single;
    expect(p.vertexCount, 3);
    for (var v = 0; v < 3; v++) {
      expect(p.vertices.sublist(v * kVertexFloats + 3, v * kVertexFloats + 6), [
        0,
        0,
        1,
      ]);
    }
    expect(p.hasTangents, isFalse);
  });

  test('a triangle strip becomes a list with consistent winding', () async {
    final w = GlbWriter();
    final mesh = w.addMesh([
      {
        'mode': 5,
        'attributes': {
          'POSITION': w.addFloats(
            [0, 0, 0, 0, 1, 0, 1, 0, 0, 1, 1, 0],
            'VEC3',
            withBounds: true,
          ),
          'NORMAL': w.addFloats(
            List.filled(12, 0)
              ..[2] = 1
              ..[5] = 1
              ..[8] = 1
              ..[11] = 1,
            'VEC3',
          ),
        },
      },
    ]);
    w.setScene([
      w.addNode({'mesh': mesh}),
    ]);
    final p = (await _load(w.toGlb())).meshes.single.primitives.single;
    expect(p.indices, [0, 1, 2, 2, 1, 3]);
  });

  test('textures, samplers and KHR_texture_transform', () async {
    final w = GlbWriter();
    final image = w.addImage(Uint8List.fromList([1, 2, 3]));
    final texture = w.addTexture(
      image,
      sampler: {'magFilter': 9728, 'wrapS': 33071},
    );
    final material = w.addMaterial({
      'pbrMetallicRoughness': {
        'baseColorTexture': {
          'index': texture,
          'extensions': {
            'KHR_texture_transform': {
              'offset': [0.5, 0],
              'scale': [2, 2],
              'rotation': 1.5,
            },
          },
        },
      },
      'normalTexture': {'index': texture, 'scale': 0.5},
    });
    w.setScene([
      w.addNode({
        'mesh': w.addMesh([_triangle(w, material: material)]),
      }),
    ]);
    final model = await _load(w.toGlb());
    final ref = model.materials.single.baseColorTexture!;
    expect(
      (ref.offset, ref.scale, ref.rotation),
      ((0.5, 0.0), (2.0, 2.0), 1.5),
    );
    expect(ref.hasTransform, isTrue);
    expect(model.materials.single.normalScale, 0.5);
    expect(model.textures.single.sampler.magFilter, 9728);
    expect(model.textures.single.sampler.wrapS, 33071);
    expect(model.images.single.bytes, [1, 2, 3]);
  });

  test('punctual lights hang off nodes', () async {
    final w = GlbWriter()
      ..json['extensions'] = {
        'KHR_lights_punctual': {
          'lights': [
            {
              'type': 'spot',
              'color': [1, 0.5, 0],
              'intensity': 20,
              'range': 9,
              'spot': {'outerConeAngle': 0.5},
            },
          ],
        },
      };
    w.setScene([
      w.addNode({
        'extensions': {
          'KHR_lights_punctual': {'light': 0},
        },
      }),
    ]);
    final model = await _load(w.toGlb());
    final light = model.lights.single;
    expect(
      (light.kind, light.intensity, light.range, light.outerConeAngle),
      (Light3DKind.spot, 20.0, 9.0, 0.5),
    );
    expect(model.nodes.single.light, 0);
  });

  test('a file that needs Draco is refused with a message saying so', () async {
    final w = GlbWriter()
      ..json['extensionsRequired'] = ['KHR_draco_mesh_compression'];
    w.setScene([w.addNode(<String, dynamic>{})]);
    await expectLater(
      _load(w.toGlb()),
      throwsA(
        isA<UnsupportedError>().having(
          (e) => e.message,
          'message',
          contains('Draco'),
        ),
      ),
    );
  });

  test('.gltf with its buffer inline, and with an external .bin', () async {
    final w = GlbWriter();
    w.setScene([
      w.addNode({
        'mesh': w.addMesh([_triangle(w)]),
      }),
    ]);
    final (inline, _) = w.toGltf();
    final a = await _load(Uint8List.fromList(utf8.encode(inline)));
    expect(a.meshes.single.primitives.single.vertexCount, 3);

    final (external, bin) = w.toGltf(bufferUri: 'model%20data.bin');
    final fetched = <String>[];
    final b = await _load(
      Uint8List.fromList(utf8.encode(external)),
      fetch: (uri) async {
        fetched.add(uri);
        return bin;
      },
    );
    expect(fetched, ['model data.bin']);
    expect(b.bounds.max, Vector3(1, 1, 0));
  });

  group('data and file URIs', () {
    test('a data URI decodes from base64 or from percent-escaped bytes', () {
      expect(decodeDataUri('data:application/octet-stream;base64,AQID'), [
        1,
        2,
        3,
      ]);
      // Not UTF-8: each escape is one byte.
      expect(decodeDataUri('data:application/octet-stream,%FF%00A'), [
        0xFF,
        0,
        0x41,
      ]);
      expect(() => decodeDataUri('data:nothing'), throwsFormatException);
    });

    test('the files a model refers to: each once, decoded, data URIs '
        'not counted', () {
      final json = {
        'buffers': [
          {'uri': 'a%20b.bin'},
          {'uri': 'data:application/octet-stream;base64,AA=='},
        ],
        'images': [
          {'uri': 'tex.png'},
          {'uri': 'a%20b.bin'},
          {'bufferView': 0},
        ],
      };
      expect(externalUris(json), ['a%20b.bin', 'tex.png', 'a%20b.bin']);
      expect(modelFilesOf(Uint8List.fromList(utf8.encode(jsonEncode(json)))), [
        'a b.bin',
        'tex.png',
      ]);
    });

    test('each file is fetched once, all at once', () async {
      final w = GlbWriter();
      final image = w.addImage(Uint8List.fromList([9]));
      final texture = w.addTexture(image);
      w.setScene([
        w.addNode({
          'mesh': w.addMesh([
            _triangle(
              w,
              material: w.addMaterial({
                'pbrMetallicRoughness': {
                  'baseColorTexture': {'index': texture},
                },
                'emissiveTexture': {'index': texture},
              }),
            ),
          ]),
        }),
      ]);
      final (text, bin) = w.toGltf(bufferUri: 'model.bin');
      final json = jsonDecode(text) as Map<String, dynamic>;
      // Two images on one file, both external.
      (json['images'] as List)
        ..clear()
        ..addAll([
          {'uri': 'tex.png'},
          {'uri': 'tex.png'},
        ]);
      (json['textures'] as List).add({'source': 1});
      final asked = <String>[];
      var waiting = 0, mostWaiting = 0;
      final model = await _load(
        Uint8List.fromList(utf8.encode(jsonEncode(json))),
        fetch: (path) async {
          asked.add(path);
          waiting++;
          mostWaiting = waiting > mostWaiting ? waiting : mostWaiting;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          waiting--;
          return path == 'model.bin' ? bin : Uint8List.fromList([7]);
        },
      );
      expect(asked..sort(), ['model.bin', 'tex.png']);
      expect(mostWaiting, 2, reason: 'fetched side by side, not in turn');
      expect(model.images.map((i) => i.bytes), [
        [7],
        [7],
      ]);
    });

    test('a model that refers to files, loaded with no fetch, says so', () {
      final w = GlbWriter();
      w.setScene([
        w.addNode({
          'mesh': w.addMesh([_triangle(w)]),
        }),
      ]);
      final (text, _) = w.toGltf(bufferUri: 'model.bin');
      expect(
        _load(Uint8List.fromList(utf8.encode(text))),
        throwsA(isA<StateError>()),
      );
    });
  });

  test(
    'an image is copied out of the GLB, so the file can be let go of',
    () async {
      final w = GlbWriter();
      w.addImage(Uint8List.fromList([1, 2, 3, 4]));
      w.setScene([
        w.addNode({
          'mesh': w.addMesh([_triangle(w)]),
        }),
      ]);
      final glb = w.toGlb();
      final model = await _load(glb);
      final bytes = model.images.single.bytes;
      expect(bytes, [1, 2, 3, 4]);
      expect(bytes.lengthInBytes, bytes.buffer.lengthInBytes);
    },
  );

  group('clip names', () {
    /// A model whose animations are: `walk`; one with no name; one that
    /// moves only morph weights; one on a node the model does not have; one
    /// named "" — of which the loader makes clips of the first two and the
    /// last.
    GlbWriter animated() {
      final w = GlbWriter();
      final node = w.addNode({
        'mesh': w.addMesh([_triangle(w)]),
      });
      w.setScene([node]);
      final times = w.addFloats([0, 1], 'SCALAR');
      Map<String, dynamic> animation(String path, int target) => {
        'samplers': [
          {
            'input': times,
            'output': path == 'weights'
                ? w.addFloats([0, 1], 'SCALAR')
                : w.addFloats([0, 0, 0, 1, 0, 0], 'VEC3'),
          },
        ],
        'channels': [
          {
            'sampler': 0,
            'target': {'node': target, 'path': path},
          },
        ],
      };
      w
        ..addAnimation({'name': 'walk', ...animation('translation', node)})
        ..addAnimation(animation('scale', node))
        ..addAnimation({'name': 'blink', ...animation('weights', node)})
        ..addAnimation({'name': 'lost', ...animation('translation', 7)})
        ..addAnimation({'name': '', ...animation('translation', node)});
      return w;
    }

    test('are the names the loader gives the clips it makes', () async {
      final glb = animated().toGlb();
      final model = await _load(glb);
      expect(modelClipNamesOf(glb), ['walk', 'animation 1', '']);
      expect(modelClipNamesOf(glb), [for (final a in model.animations) a.name]);
    });

    test('of a .gltf, and of a .glb cut after its JSON chunk', () {
      final w = animated();
      final glb = w.toGlb();
      final (gltf, _) = w.toGltf();
      expect(modelClipNamesOf(Uint8List.fromList(utf8.encode(gltf))), [
        'walk',
        'animation 1',
        '',
      ]);
      // Header (12 bytes), the JSON chunk's own header (8) and its JSON.
      final jsonLength = ByteData.sublistView(glb).getUint32(12, Endian.little);
      final cut = Uint8List.sublistView(glb, 0, 20 + jsonLength);
      expect(modelClipNamesOf(cut), ['walk', 'animation 1', '']);
      expect(
        () => modelClipNamesOf(Uint8List.sublistView(glb, 0, 30)),
        throwsFormatException,
      );
    });
  });

  group('what the loader drops, it says', () {
    test('a texture read with a second UV set', () async {
      final w = GlbWriter();
      final texture = w.addTexture(w.addImage(Uint8List.fromList([1])));
      w.setScene([
        w.addNode({
          'mesh': w.addMesh([
            _triangle(
              w,
              material: w.addMaterial({
                'name': 'baked',
                'occlusionTexture': {'index': texture, 'texCoord': 1},
              }),
            ),
          ]),
        }),
      ]);
      final model = await _load(w.toGlb());
      expect(model.materials.single.occlusionTexture!.texCoord, 1);
      expect(model.warnings.join(), contains('baked reads a second UV set'));
    });

    test('joint influences past the fourth', () async {
      final w = GlbWriter();
      final triangle = _triangle(w);
      final four = w.addFloats(List.filled(12, 0), 'VEC4');
      triangle['attributes'] = <String, dynamic>{
        ...(triangle['attributes'] as Map<String, dynamic>),
        'JOINTS_0': four,
        'WEIGHTS_0': four,
        'JOINTS_1': four,
        'WEIGHTS_1': four,
      };
      w.setScene([
        w.addNode({
          'mesh': w.addMesh([triangle], name: 'hand'),
        }),
      ]);
      final model = await _load(w.toGlb());
      expect(
        model.warnings.join(),
        contains('hand: vertices with more than four joint influences'),
      );
    });
  });

  group('malformed files fail the load with a FormatException', () {
    test('an accessor that runs past its buffer view', () async {
      final w = GlbWriter();
      final triangle = _triangle(w);
      final position =
          (triangle['attributes'] as Map<String, dynamic>)['POSITION'] as int;
      // Three positions claimed as thirty.
      ((w.json['accessors'] as List)[position] as Map)['count'] = 30;
      w.setScene([
        w.addNode({
          'mesh': w.addMesh([triangle]),
        }),
      ]);
      await expectLater(_load(w.toGlb()), throwsFormatException);
    });

    test('an animation sampler with fewer values than its keys need', () async {
      final w = GlbWriter();
      final node = w.addNode({
        'mesh': w.addMesh([_triangle(w)]),
      });
      w.setScene([node]);
      w.addAnimation({
        'name': 'short',
        'channels': [
          {
            'sampler': 0,
            'target': {'node': node, 'path': 'translation'},
          },
        ],
        'samplers': [
          {
            'input': w.addFloats([0, 1, 2], 'SCALAR'),
            // Three keys need nine floats; six are given.
            'output': w.addFloats([0, 0, 0, 1, 1, 1], 'VEC3'),
          },
        ],
      });
      await expectLater(
        _load(w.toGlb()),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('sampler 0 has 6 values; its 3 keys need 9'),
          ),
        ),
      );
    });
  });
}
