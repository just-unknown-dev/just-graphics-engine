// Texture data goes to the GPU together, not a submission a mip level: on a
// Pixel 8 the hundreds a level's models sent hung the GPU about one load in
// three.
@Tags(['gpu'])
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/testing.dart';

void main() {
  final skip = gpuUnavailableReason();

  GpuTexture texture(GpuDevice device, int size) =>
      device.createTexture(GpuTextureDesc(width: size, height: size, storage: GpuStorage.host));

  test('many textures sent together each keep their own pixels', () async {
    final device = createGpuDevice()!;
    // One buffer for all: what was given to upload is copied there and then.
    final pixels = Uint8List(4 * 4 * 4);
    final made = <(GpuTexture, List<int>)>[];
    for (var i = 0; i < 200; i++) {
      final colour = [i, 255 - i, (i * 7) % 256, 255];
      for (var p = 0; p < pixels.length; p++) {
        pixels[p] = colour[p % 4];
      }
      made.add((texture(device, 4)..upload(pixels.buffer.asByteData()), colour));
    }
    pixels.fillRange(0, pixels.length, 0);
    for (final i in [0, 1, 99, 198, 199]) {
      final (t, colour) = made[i];
      final seen = await readPixels(t.toImage());
      expect(colorClose(seen.at(3, 3), colour), isTrue, reason: 'texture $i is ${seen.at(3, 3)}, not $colour');
    }
  }, skip: skip);

  test('more than fits one submission arrives whole', () async {
    final device = createGpuDevice()!;
    // 48 MB in three.
    final made = <GpuTexture>[];
    for (var i = 0; i < 3; i++) {
      final pixels = Uint32List(2048 * 2048)..fillRange(0, 2048 * 2048, 0xFF000000 | (60 * (i + 1)));
      made.add(texture(device, 2048)..upload(pixels.buffer.asByteData()));
    }
    for (var i = 0; i < 3; i++) {
      final seen = await readPixels(made[i].toImage());
      for (final (x, y) in [(0, 0), (2047, 2047)]) {
        expect(colorClose(seen.at(x, y), [60 * (i + 1), 0, 0, 255]), isTrue, reason: 'texture $i at $x, $y is ${seen.at(x, y)}');
      }
    }
  }, skip: skip);

  test('a texture written twice shows what was written last', () async {
    final device = createGpuDevice()!;
    ByteData grey(int v) => Uint8List.fromList([for (var i = 0; i < 16; i++) ...[v, v, v, 255]]).buffer.asByteData();
    final t = texture(device, 4)
      ..upload(grey(20))
      ..upload(grey(200));
    expect(colorClose((await readPixels(t.toImage())).at(1, 1), [200, 200, 200, 255]), isTrue);
    t.upload(grey(90));
    expect(colorClose((await readPixels(t.toImage())).at(1, 1), [90, 90, 90, 255]), isTrue);
  }, skip: skip);
}
