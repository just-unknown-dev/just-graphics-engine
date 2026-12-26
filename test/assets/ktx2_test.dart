// KTX 2 files: what is written reads back level by level, the header is
// what other tools expect, and a file that can't be used says why.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/assets.dart';

RgbaImage _image(int w, int h) => RgbaImage(
  w,
  h,
  Uint8List.fromList([
    for (var i = 0; i < w * h; i++) ...[i * 7 & 255, i * 3 & 255, 90, 255],
  ]),
);

void main() {
  List<LevelImage> chain(BlockFormat? format) => [
    for (final (w, h) in [(16, 8), (8, 4), (4, 2), (2, 1), (1, 1)])
      format == null
          ? _image(w, h)
          : PackedImage.of(_image(w, h), format),
  ];

  for (final format in [null, ...BlockFormat.values]) {
    test('${format?.name ?? 'rgba8'} is read back level by level', () {
      final levels = chain(format);
      final bytes = Ktx2.write(
        Ktx2Texture(levels, srgb: format != BlockFormat.bc7, stamp: 'as42'),
      );
      expect(Ktx2.isKtx2(bytes), isTrue);
      expect(Ktx2.stampOf(bytes), 'as42');
      final back = Ktx2.read(bytes);
      expect(back.srgb, format != BlockFormat.bc7);
      expect(back.stamp, 'as42');
      expect(back.levels, hasLength(levels.length));
      for (final (i, level) in back.levels.indexed) {
        expect((level.width, level.height), (levels[i].width, levels[i].height));
        expect(level.data, levels[i].data);
        expect(
          switch (level) {
            PackedImage(:final format) => format,
            RgbaImage() => null,
          },
          format,
        );
      }
    });
  }

  test('the header is what the format says', () {
    final bytes = Ktx2.write(
      Ktx2Texture(chain(BlockFormat.etc2Rgba), srgb: true),
    );
    final view = ByteData.sublistView(bytes);
    int word(int at) => view.getUint32(at, Endian.little);
    expect(word(12), 152, reason: 'VK_FORMAT_ETC2_R8G8B8A8_SRGB_BLOCK');
    expect((word(20), word(24), word(28)), (16, 8, 0));
    expect((word(32), word(36), word(40)), (0, 1, 5));
    // The levels lie on whole blocks, the smallest first.
    var last = bytes.length;
    for (var i = 0; i < 5; i++) {
      final at = word(80 + i * 24);
      expect(at % 16, 0);
      expect(at, lessThan(last));
      last = at;
    }
    // The data format descriptor's own size, and its transfer: sRGB.
    final dfd = word(48);
    expect(word(dfd), word(52));
    expect((bytes[dfd + 12], bytes[dfd + 14]), (161, 2));
    expect(Ktx2.stampOf(bytes), isNull);
  });

  test('a file that can\'t be used says why', () {
    final good = Ktx2.write(Ktx2Texture(chain(null), srgb: false));
    Matcher says(String text) =>
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains(text)));
    expect(() => Ktx2.read(Uint8List(200), name: 'a.png'), says('a.png is not a KTX 2'));
    expect(
      () => Ktx2.read(Uint8List.sublistView(good, 0, good.length - 40)),
      says('cut short'),
    );
    Uint8List changed(int at, int value) => Uint8List.fromList(good)
      ..buffer.asByteData().setUint32(at, value, Endian.little);
    expect(() => Ktx2.read(changed(12, 9)), says('format not read here'));
    expect(() => Ktx2.read(changed(44, 2)), says('supercompressed'));
    expect(() => Ktx2.read(changed(36, 6)), says('2-D'));
  });
}
