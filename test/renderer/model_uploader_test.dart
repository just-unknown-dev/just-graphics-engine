// Uploading models on the null device: textures decoded once, or not at
// all where nothing draws; images let go of once on the GPU; images made in
// code; material previews sharing a model's buffers.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

Future<Uint8List> _png(int w, int h, ui.Color color) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = color,
  );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// A triangle with a base colour map of [png], in two materials.
Future<ModelData> _textured(Uint8List png) {
  final w = GlbWriter();
  final texture = w.addTexture(w.addImage(png));
  final position = w.addFloats(
    [0, 0, 0, 1, 0, 0, 0, 1, 0],
    'VEC3',
    withBounds: true,
  );
  Map<String, dynamic> primitive(int material) => {
    'attributes': {'POSITION': position},
    'material': material,
  };
  final a = w.addMaterial({
    'pbrMetallicRoughness': {
      'baseColorTexture': {'index': texture},
    },
  });
  final b = w.addMaterial({'name': 'plain'});
  w.setScene([
    w.addNode({
      'mesh': w.addMesh([primitive(a), primitive(b)]),
    }),
  ]);
  return loadModelData(w.toGlb(), name: 'textured');
}

int _hostTextures(NullGpuDevice device) => device.log
    .where((l) => l.startsWith('texture GpuTextureDesc') && l.contains('host'))
    .length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NullGpuDevice device;
  late Renderer3D renderer;

  setUp(() async {
    device = NullGpuDevice(shaders: rendererNullShaders);
    renderer = await Renderer3D.create(device);
  });

  test('a texture is decoded, mipped and uploaded once', () async {
    final data = await _textured(
      await _png(16, 16, const ui.Color(0xFF00FF00)),
    );
    final before = _hostTextures(device);
    final model = await renderer.uploader.upload(data);
    expect(_hostTextures(device) - before, 1);
    expect(
      device.log.lastWhere((l) => l.startsWith('texture')),
      contains('mips ${device.maxMipLevels(16, 16)}'),
    );
    expect(
      model.materials.first.textures.first.$1,
      isNot(same(renderer.defaults.whiteSrgb)),
    );
  });

  test('where nothing is drawn, no texture is decoded', () async {
    final data = await _textured(
      await _png(16, 16, const ui.Color(0xFF00FF00)),
    );
    renderer.uploader.decodeTextures = false;
    final before = _hostTextures(device);
    final model = await renderer.uploader.upload(data);
    expect(_hostTextures(device), before, reason: 'the defaults stand in');
    expect(
      model.materials.first.textures.first.$1,
      same(renderer.defaults.whiteSrgb),
    );
    expect(
      await renderer.uploader.uploadImage(
        await _png(4, 4, const ui.Color(0xFFFFFFFF)),
      ),
      isNull,
    );
  });

  test("an uploaded model keeps no image's pixels", () async {
    final png = await _png(8, 8, const ui.Color(0xFF0000FF));
    final data = await _textured(png);
    expect(data.images.single.bytes, isNotEmpty);
    final model = await renderer.uploader.upload(data);
    final image = model.data.images.single;
    expect(image.bytes, isEmpty);
    expect(image.levels, isNull);
    expect(image.mimeType, 'image/png');
    expect(model.data.meshes, same(data.meshes), reason: 'the rest is kept');
  });

  test('an image made in code: mipped, or null when it is no image', () async {
    final texture = await renderer.uploader.uploadImage(
      await _png(32, 8, const ui.Color(0xFF808080)),
      srgb: false,
    );
    expect(texture, isNotNull);
    expect(texture!.desc.width, 32);
    expect(texture.desc.format, GpuFormat.rgba8);
    expect(texture.desc.mipLevels, device.maxMipLevels(32, 8));
    expect(
      await renderer.uploader.uploadImage(Uint8List.fromList([1, 2, 3])),
      isNull,
    );
  });

  test("a model's material values are swapped without uploading", () async {
    final data = await _textured(await _png(4, 4, const ui.Color(0xFFFF0000)));
    final model = await renderer.uploader.upload(data);
    final calls = device.log.length;
    final shiny = model.withMaterialValues([
      for (final m in data.materials) m.copyWith(roughness: 0.1),
    ]);
    expect(device.log.length, calls, reason: 'nothing uploaded');
    expect(shiny.meshes, same(model.meshes));
    expect(shiny.materials.first.data.roughness, 0.1);
    expect(
      shiny.materials.first.textures.first.$1,
      same(model.materials.first.textures.first.$1),
    );
    expect(
      () => model.withMaterialValues(const [Material3DData()]),
      throwsArgumentError,
    );
  });
}
