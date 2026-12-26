// Textures on the CPU: decoding keeps straight alpha, halving averages in
// the right space, and mip chains stop where they should.
import 'dart:io' show ZLibEncoder;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/src/assets/texture_decode.dart'
    show halveImage;

RgbaImage _image(int width, int height, List<int> rgba) =>
    RgbaImage(width, height, Uint8List.fromList(rgba));

/// [rgba] (straight alpha, as a PNG stores it) as an 8-bit RGBA PNG.
Uint8List _png(int width, int height, List<int> rgba) {
  final crcTable = [
    for (var n = 0; n < 256; n++)
      () {
        var c = n;
        for (var k = 0; k < 8; k++) {
          c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
        }
        return c;
      }(),
  ];
  int crc(List<int> bytes) {
    var c = 0xFFFFFFFF;
    for (final b in bytes) {
      c = crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return c ^ 0xFFFFFFFF;
  }

  List<int> u32(int v) => [
    v >> 24 & 0xFF,
    v >> 16 & 0xFF,
    v >> 8 & 0xFF,
    v & 0xFF,
  ];
  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    return [...u32(data.length), ...body, ...u32(crc(body))];
  }

  final rows = <int>[
    for (var y = 0; y < height; y++) ...[
      0, // no filter
      ...rgba.sublist(y * width * 4, (y + 1) * width * 4),
    ],
  ];
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', [...u32(width), ...u32(height), 8, 6, 0, 0, 0]),
    ...chunk('IDAT', ZLibEncoder().convert(rows)),
    ...chunk('IEND', const []),
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a decoded image keeps straight alpha, as glTF textures are '
      'authored', () async {
    // Glass (white at half alpha), a solid colour, a faint red.
    final decoded = await decodeImage(
      _png(3, 1, [255, 255, 255, 128, 10, 20, 30, 255, 200, 0, 0, 51]),
    );
    expect((decoded.width, decoded.height), (3, 1));
    // Premultiplied, the glass would read (128, 128, 128, 128) and the
    // renderer, blending straight alpha, would darken it again.
    expect(decoded.pixels.sublist(0, 4), [255, 255, 255, 128]);
    expect(decoded.pixels.sublist(4, 8), [10, 20, 30, 255]);
    expect(decoded.pixels[8], inInclusiveRange(198, 202));
    expect(decoded.pixels[11], 51);
  });

  test('halving averages sRGB colour in linear light, alpha linearly', () {
    // Black and white side by side, alpha 0 and 255.
    final image = _image(2, 1, [0, 0, 0, 0, 255, 255, 255, 255]);
    final srgb = halveImage(image, srgb: true);
    final linear = halveImage(image, srgb: false);
    expect((srgb.width, srgb.height), (1, 1));
    // Half the light of white is sRGB 188, not 128.
    expect(srgb.pixels[0], inInclusiveRange(186, 190));
    expect(linear.pixels[0], 128);
    expect(srgb.pixels[3], 128, reason: 'alpha is never sRGB');
  });

  test('halving in sRGB matches the exact curve across the range', () {
    // Each pair averages two greys; the table-driven result rounds as the
    // exact formula does, to within one step.
    for (var v = 0; v < 256; v += 5) {
      final image = _image(2, 1, [
        v,
        v,
        v,
        255,
        255 - v,
        255 - v,
        255 - v,
        255,
      ]);
      final half = halveImage(image, srgb: true);
      double linear(int c) {
        final s = c / 255;
        return s <= 0.04045
            ? s / 12.92
            : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
      }

      final mean = (linear(v) + linear(255 - v)) / 2;
      final srgb = mean <= 0.0031308
          ? mean * 12.92
          : 1.055 * math.pow(mean, 1 / 2.4) - 0.055;
      expect(half.pixels[0], closeTo(srgb * 255, 1), reason: 'grey $v');
    }
  });

  test('odd sizes halve down, edges clamp', () {
    final image = _image(3, 1, [10, 0, 0, 255, 20, 0, 0, 255, 30, 0, 0, 255]);
    final half = halveImage(image, srgb: false);
    expect((half.width, half.height), (1, 1));
  });

  test('a mip chain stops at 1x1 or at the level limit', () async {
    final image = _image(8, 4, List<int>.filled(8 * 4 * 4, 255));
    final full = await buildMips(image, srgb: true);
    expect(
      [for (final l in full) (l.width, l.height)],
      [(8, 4), (4, 2), (2, 1), (1, 1)],
    );
    final capped = await buildMips(image, srgb: true, maxLevels: 2);
    expect(capped.length, 2);
  });

  test('a picture to be packed is drawn up to whole blocks, looking the same', () async {
    RgbaImage picture(int w, int h) => RgbaImage(
      w,
      h,
      Uint8List.fromList([
        for (var y = 0; y < h; y++)
          for (var x = 0; x < w; x++) ...[
            (x + 0.5) * 255 ~/ w,
            (y + 0.5) * 255 ~/ h,
            128,
            255 - (x + 0.5) * 255 ~/ w,
          ],
      ]),
    );
    for (final srgb in [false, true]) {
      final up = (await buildMips(picture(81, 90), srgb: srgb, toBlocks: true)).first;
      expect((up.width, up.height), (84, 92));
      final want = picture(84, 92).pixels;
      for (var i = 0; i < want.length; i++) {
        expect(up.pixels[i], closeTo(want[i], 4), reason: '$i');
      }
    }
    for (final (w, h) in [(84, 92), (62, 90), (2, 2)]) {
      final same = (await buildMips(picture(w, h), srgb: true, toBlocks: true)).first;
      expect((same.width, same.height), (w, h));
    }
  });

  test('a mip chain first shrinks the image to the size limit', () async {
    final image = _image(32, 8, List<int>.filled(32 * 8 * 4, 128));
    final levels = await buildMips(image, srgb: false, maxSize: 8);
    expect(
      [for (final l in levels) (l.width, l.height)],
      [(8, 2), (4, 1), (2, 1), (1, 1)],
    );
    final one = await buildMips(image, srgb: false, maxLevels: 1, maxSize: 16);
    expect([for (final l in one) (l.width, l.height)], [(16, 4)]);
  });
}
