// Pictures cooked into KTX 2 files: decoded, mipped and packed beforehand,
// with a stamp of what they were made from.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/assets.dart';

Future<Uint8List> _png(int width, int height, ui.Color color) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = color,
  );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return Uint8List.sublistView(data!);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a picture is cooked with its levels, packed as asked', () async {
    final solid = await _png(16, 8, const ui.Color(0xFF3366CC));
    final clear = await _png(16, 8, const ui.Color(0x803366CC));
    Future<Ktx2Texture> cook(Uint8List png, TextureCompression c, {bool srgb = true}) async =>
        Ktx2.read(await cookTexture(png, srgb: srgb, compression: c));

    final plain = await cook(solid, TextureCompression.none);
    expect([for (final l in plain.levels) (l.width, l.height)], [(16, 8), (8, 4), (4, 2), (2, 1), (1, 1)]);
    expect(plain.levels.first.data, plain.levels.first.unpacked().pixels);
    expect(plain.srgb, isTrue);

    final etc2 = await cook(solid, TextureCompression.etc2, srgb: false);
    expect(etc2.levels.first.packing, BlockFormat.etc2Rgb);
    expect(etc2.srgb, isFalse);
    expect((await cook(clear, TextureCompression.etc2)).levels.first.packing, BlockFormat.etc2Rgba);
    final bc7 = await cook(clear, TextureCompression.bc7);
    expect(bc7.levels.first.packing, BlockFormat.bc7);
    final p = bc7.levels.first.unpacked().pixels;
    for (final (i, want) in [0x33, 0x66, 0xCC, 0x80].indexed) {
      expect(p[i], closeTo(want, 3));
    }
    final odd = await cook(await _png(10, 8, const ui.Color(0xFF3366CC)), TextureCompression.etc2);
    expect(odd.levels.first, isA<RgbaImage>(), reason: 'its sides are not whole blocks');
  });

  test('its stamp says when to cook it again', () async {
    final png = await _png(8, 8, const ui.Color(0xFF3366CC));
    final cooked = await cookTexture(png, srgb: true, compression: TextureCompression.etc2);
    final stamp = textureStamp(png, srgb: true, compression: TextureCompression.etc2);
    expect(Ktx2.stampOf(cooked), stamp);
    expect(
      {
        stamp,
        textureStamp(png, srgb: false, compression: TextureCompression.etc2),
        textureStamp(png, srgb: true),
        textureStamp(await _png(8, 8, const ui.Color(0xFF3366CD)), srgb: true, compression: TextureCompression.etc2),
      },
      hasLength(4),
    );
    expect(Ktx2.cookedOf('assets/maps/wall.png'), 'assets/maps/wall.png.ktx2');
  });
}
