// Pictures packed into a GPU's 4 x 4 blocks and back: how close they come,
// at sizes that are not whole blocks too, and that a solid colour, a
// gradient and an alpha edge are what each mode is for.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/src/assets/block_compression.dart';

/// Decibels [b] is off [a] by, over [channels]: 30 is fair, 40 good.
double _close(Uint8List a, Uint8List b, List<int> channels) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i += 4) {
    for (final c in channels) {
      sum += (a[i + c] - b[i + c]) * (a[i + c] - b[i + c]);
    }
  }
  final mean = sum / (a.length / 4 * channels.length);
  return mean == 0 ? 99 : 10 * math.log(255 * 255 / mean) / math.ln10;
}

Uint8List _picture(int w, int h, List<int> Function(int x, int y) at) {
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      out.setAll((y * w + x) * 4, at(x, y));
    }
  }
  return out;
}

void main() {
  Uint8List back(Uint8List rgba, int w, int h, BlockFormat f) {
    final blocks = BlockCompression.encode(rgba, w, h, f);
    expect(blocks.length, f.bytesFor(w, h));
    return BlockCompression.decode(blocks, w, h, f);
  }

  test('blocks take a half or a whole byte a pixel', () {
    expect(BlockFormat.etc2Rgb.bytesFor(256, 256), 256 * 256 ~/ 2);
    expect(BlockFormat.etc2Rgba.bytesFor(256, 256), 256 * 256);
    expect(BlockFormat.bc7.bytesFor(256, 256), 256 * 256);
    // The small levels are whole blocks still.
    expect(BlockFormat.etc2Rgb.bytesFor(1, 1), 8);
    expect(BlockFormat.bc7.bytesFor(5, 3), 32);
  });

  for (final format in BlockFormat.values) {
    final all = format == BlockFormat.etc2Rgb ? [0, 1, 2] : [0, 1, 2, 3];

    test('${format.name}: every colour alone comes back near itself', () {
      final random = math.Random(3);
      for (var i = 0; i < 300; i++) {
        final c = [for (var k = 0; k < 4; k++) random.nextInt(256)];
        final got = back(_picture(4, 4, (_, _) => c), 4, 4, format);
        for (final k in all) {
          expect(got[k], closeTo(c[k], 5), reason: '$c channel $k');
        }
      }
    });

    test('${format.name}: a gradient, and noise over it', () {
      final random = math.Random(5);
      final smooth = _picture(
        64,
        48,
        (x, y) => [x * 4, y * 5, 255 - x * 2 - y, 255 - x * 3],
      );
      final rough = _picture(64, 48, (x, y) {
        final n = random.nextInt(40);
        return [60 + x * 2 + n, 40 + y * 2 + n, 90 + n, 255];
      });
      expect(
        _close(smooth, back(smooth, 64, 48, format), all),
        greaterThan(38),
      );
      expect(_close(rough, back(rough, 64, 48, format), all), greaterThan(37));
    });

    test('${format.name}: a side that is no whole block', () {
      final p = _picture(13, 7, (x, y) => [x * 9, y * 20, 128, 255]);
      final got = back(p, 13, 7, format);
      expect(got.length, p.length);
      expect(_close(p, got, all), greaterThan(33));
    });
  }

  test('an edge in the alpha stays an edge', () {
    final leaf = _picture(
      32,
      32,
      (x, y) => [70, 120, 40, (x - 16) * (x - 16) + (y - 16) * (y - 16) < 100 ? 255 : 0],
    );
    for (final format in [BlockFormat.etc2Rgba, BlockFormat.bc7]) {
      final got = back(leaf, 32, 32, format);
      for (var i = 3; i < leaf.length; i += 4) {
        expect(got[i], closeTo(leaf[i], 3), reason: format.name);
      }
    }
  });

  test('a solid picture stays solid', () {
    final random = math.Random(1);
    final p = _picture(
      16,
      16,
      (_, _) => [
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
        255,
      ],
    );
    for (final format in BlockFormat.values) {
      final got = back(p, 16, 16, format);
      for (var i = 3; i < got.length; i += 4) {
        expect(got[i], 255, reason: format.name);
      }
    }
  });

  test('blocks cut short, and of a mode not written here, are told', () {
    expect(
      () => BlockCompression.decode(Uint8List(8), 8, 8, BlockFormat.etc2Rgb),
      throwsFormatException,
    );
    expect(
      () => BlockCompression.decode(Uint8List(16), 4, 4, BlockFormat.bc7),
      throwsFormatException,
    );
  });
}
