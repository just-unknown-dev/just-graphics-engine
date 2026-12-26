import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:meta/meta.dart';

import 'texture_image.dart' show RgbaImage;

/// Decodes a PNG or JPEG (anything Flutter decodes) into RGBA8 with
/// straight (not premultiplied) alpha, as glTF textures are authored and
/// the renderer blends them. Must run on the root isolate; Flutter decodes
/// off the UI thread itself.
///
/// A texel with alpha 0 comes back with its colour lost (black): Flutter
/// decodes premultiplied and divides back out.
Future<RgbaImage> decodeImage(Uint8List encoded) async {
  final codec = await ui.instantiateImageCodec(encoded);
  try {
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) throw StateError('Could not read the decoded image.');
      return RgbaImage(image.width, image.height, Uint8List.sublistView(data));
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// Builds the mip chain of [image] in a background isolate, at most
/// [maxLevels] levels (all the way to 1×1 by default): level 0 is the image
/// itself, first halved until neither side is over [maxSize] (0: no
/// limit). [srgb] averages in linear light, so colour textures do not
/// darken as they shrink.
///
/// [toBlocks] first makes its sides multiples of 4, as a texture to be
/// packed needs them: the 1 to 3 pixels a side lacks are added by drawing
/// the picture a little larger. One smaller than [smallestPacked] on a side
/// stays as it is (a palette's few pixels must not run into each other).
Future<List<RgbaImage>> buildMips(
  RgbaImage image, {
  required bool srgb,
  int? maxLevels,
  int maxSize = 0,
  bool toBlocks = false,
}) => compute(_mips, (image, srgb, maxLevels ?? 64, maxSize, toBlocks));

/// A picture with a side under this is not drawn larger to be packed: plain,
/// it takes 16 KB at most a square of it.
@internal
const int smallestPacked = 64;

List<RgbaImage> _mips((RgbaImage, bool, int, int, bool) job) {
  final (image, srgb, maxLevels, maxSize, toBlocks) = job;
  var current = image;
  while (maxSize > 0 && (current.width > maxSize || current.height > maxSize)) {
    current = halveImage(current, srgb: srgb);
  }
  if (toBlocks && math.min(current.width, current.height) >= smallestPacked) {
    current = _resized(
      current,
      (current.width + 3) & ~3,
      (current.height + 3) & ~3,
      srgb: srgb,
    );
  }
  final levels = [current];
  while ((current.width > 1 || current.height > 1) &&
      levels.length < maxLevels) {
    current = halveImage(current, srgb: srgb);
    levels.add(current);
  }
  return levels;
}

/// [image] at [w] × [h], a little larger than it is, each pixel mixed from
/// the four about where it falls.
RgbaImage _resized(RgbaImage image, int w, int h, {required bool srgb}) {
  if (w == image.width && h == image.height) return image;
  final src = image.pixels;
  final out = Uint8List(w * h * 4);
  final linear = Float64List(256);
  for (var i = 0; i < 256; i++) {
    linear[i] = srgb ? _toLinear[i] : i / 255;
  }
  for (var y = 0; y < h; y++) {
    final v = math.max(0.0, (y + 0.5) * image.height / h - 0.5);
    final y0 = math.min(v.floor(), image.height - 1);
    final y1 = math.min(y0 + 1, image.height - 1);
    final fy = v - y0;
    for (var x = 0; x < w; x++) {
      final u = math.max(0.0, (x + 0.5) * image.width / w - 0.5);
      final x0 = math.min(u.floor(), image.width - 1);
      final x1 = math.min(x0 + 1, image.width - 1);
      final fx = u - x0;
      final a = (y0 * image.width + x0) * 4, b = (y0 * image.width + x1) * 4;
      final c = (y1 * image.width + x0) * 4, d = (y1 * image.width + x1) * 4;
      final o = (y * w + x) * 4;
      for (var ch = 0; ch < 4; ch++) {
        double at(int i) => ch == 3 ? src[i + 3] / 255 : linear[src[i + ch]];
        final top = at(a) + (at(b) - at(a)) * fx;
        final under = at(c) + (at(d) - at(c)) * fx;
        final mixed = top + (under - top) * fy;
        out[o + ch] = srgb && ch < 3
            ? _toSrgb[(mixed * _toSrgbSteps).round()]
            : (mixed * 255).round();
      }
    }
  }
  return RgbaImage(w, h, out);
}

final Float64List _toLinear = Float64List.fromList([
  for (var i = 0; i < 256; i++) _srgbToLinear(i / 255),
]);

double _srgbToLinear(double c) =>
    c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

/// Linear 0..1 → an sRGB byte, in steps of 1/[_toSrgbSteps]: fine enough
/// near black, where the curve is steepest, to round within a quarter step
/// of the exact value.
const int _toSrgbSteps = 16383;

final Uint8List _toSrgb = Uint8List.fromList([
  for (var i = 0; i <= _toSrgbSteps; i++) _linearToSrgb(i / _toSrgbSteps),
]);

int _linearToSrgb(double c) {
  final v = c <= 0.0031308 ? c * 12.92 : 1.055 * math.pow(c, 1 / 2.4) - 0.055;
  return (v * 255 + 0.5).floor().clamp(0, 255);
}

/// [image] at half size (each side halved, at least 1), every pixel the
/// average of up to four source pixels. Alpha is always averaged linearly.
@internal
RgbaImage halveImage(RgbaImage image, {required bool srgb}) {
  final w = math.max(1, image.width >> 1);
  final h = math.max(1, image.height >> 1);
  final src = image.pixels;
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    final y0 = math.min(y * 2, image.height - 1);
    final y1 = math.min(y * 2 + 1, image.height - 1);
    for (var x = 0; x < w; x++) {
      final x0 = math.min(x * 2, image.width - 1);
      final x1 = math.min(x * 2 + 1, image.width - 1);
      final a = (y0 * image.width + x0) * 4;
      final b = (y0 * image.width + x1) * 4;
      final c = (y1 * image.width + x0) * 4;
      final d = (y1 * image.width + x1) * 4;
      final o = (y * w + x) * 4;
      for (var ch = 0; ch < 3; ch++) {
        if (srgb) {
          final sum =
              _toLinear[src[a + ch]] +
              _toLinear[src[b + ch]] +
              _toLinear[src[c + ch]] +
              _toLinear[src[d + ch]];
          out[o + ch] = _toSrgb[(sum / 4 * _toSrgbSteps).round()];
        } else {
          out[o + ch] =
              (src[a + ch] + src[b + ch] + src[c + ch] + src[d + ch] + 2) >> 2;
        }
      }
      out[o + 3] = (src[a + 3] + src[b + 3] + src[c + 3] + src[d + 3] + 2) >> 2;
    }
  }
  return RgbaImage(w, h, out);
}
