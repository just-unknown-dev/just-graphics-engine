import 'dart:math' as math;
import 'dart:typed_data';

/// A way of packing 4 × 4 pixels into a block a GPU samples as it is.
enum BlockFormat {
  /// ETC2 without alpha: 8 bytes a block, half a byte a pixel. For colour
  /// that is solid all over.
  etc2Rgb(8),

  /// ETC2 with alpha, a byte a pixel.
  etc2Rgba(16),

  /// BC7, a byte a pixel: a desktop's.
  bc7(16);

  const BlockFormat(this.blockBytes);

  /// Bytes a block takes.
  final int blockBytes;

  /// Bytes a picture [width] by [height] takes, in whole blocks.
  int bytesFor(int width, int height) =>
      ((width + 3) >> 2) * ((height + 3) >> 2) * blockBytes;
}

/// Packs RGBA pixels into a GPU's blocks, and back for a device that can't
/// sample them.
///
/// Pure Dart, so a tool, an isolate and a browser can do it. It writes the
/// modes that pay most: of ETC2 the two of ETC1 and the planar one (smooth
/// gradients), of BC7 mode 6. [decode] reads those.
abstract final class BlockCompression {
  /// [rgba] ([width] by [height], 4 bytes a pixel) as [format]'s blocks,
  /// row by row. A picture whose sides are not whole blocks has its last
  /// pixels repeated. [perceptual]: green counts most, as an eye sees; off
  /// for maps that hold data.
  static Uint8List encode(
    Uint8List rgba,
    int width,
    int height,
    BlockFormat format, {
    bool perceptual = true,
  }) {
    if (rgba.length < width * height * 4) {
      throw ArgumentError.value(
        rgba.length,
        'rgba',
        'shorter than $width × $height pixels',
      );
    }
    final out = Uint8List(format.bytesFor(width, height));
    final block = Uint8List(64);
    final etc = format == BlockFormat.bc7 ? null : _Etc2Encoder(perceptual);
    final bc7 = format == BlockFormat.bc7 ? _Bc7Encoder() : null;
    var at = 0;
    for (var by = 0; by < height; by += 4) {
      for (var bx = 0; bx < width; bx += 4) {
        for (var y = 0; y < 4; y++) {
          final row = math.min<int>(by + y, height - 1) * width;
          for (var x = 0; x < 4; x++) {
            final from = (row + math.min<int>(bx + x, width - 1)) * 4;
            final to = (y * 4 + x) * 4;
            block[to] = rgba[from];
            block[to + 1] = rgba[from + 1];
            block[to + 2] = rgba[from + 2];
            block[to + 3] = rgba[from + 3];
          }
        }
        if (bc7 != null) {
          bc7.encode(block, out, at);
        } else if (format == BlockFormat.etc2Rgba) {
          _encodeAlpha(block, out, at);
          etc!.encode(block, out, at + 8);
        } else {
          etc!.encode(block, out, at);
        }
        at += format.blockBytes;
      }
    }
    return out;
  }

  /// The pixels ([width] by [height] RGBA) packed in [blocks]. Throws a
  /// [FormatException] for a block of a mode [encode] doesn't write.
  static Uint8List decode(
    Uint8List blocks,
    int width,
    int height,
    BlockFormat format,
  ) {
    if (blocks.length < format.bytesFor(width, height)) {
      throw FormatException(
        'Blocks for $width × $height pixels are cut short.',
      );
    }
    final out = Uint8List(width * height * 4);
    final block = Uint8List(64);
    var at = 0;
    for (var by = 0; by < height; by += 4) {
      for (var bx = 0; bx < width; bx += 4) {
        switch (format) {
          case BlockFormat.bc7:
            _decodeBc7(blocks, at, block);
          case BlockFormat.etc2Rgba:
            _decodeEtc2(blocks, at + 8, block);
            _decodeAlpha(blocks, at, block);
          case BlockFormat.etc2Rgb:
            _decodeEtc2(blocks, at, block);
        }
        at += format.blockBytes;
        final w = math.min(4, width - bx), h = math.min(4, height - by);
        for (var y = 0; y < h; y++) {
          final to = ((by + y) * width + bx) * 4;
          out.setRange(to, to + w * 4, block, y * 16);
        }
      }
    }
    return out;
  }
}

int _clamp255(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);

/// How far the four indices of each of ETC1's tables move a colour: a small
/// step, a large one, and both the other way.
const List<List<int>> _etcSteps = [
  [2, 8, -2, -8],
  [5, 17, -5, -17],
  [9, 29, -9, -29],
  [13, 42, -13, -42],
  [18, 60, -18, -60],
  [24, 80, -24, -80],
  [33, 106, -33, -106],
  [47, 183, -47, -183],
];

/// Eight steps an alpha block's table moves its base by.
const List<List<int>> _alphaSteps = [
  [-3, -6, -9, -15, 2, 5, 8, 14],
  [-3, -7, -10, -13, 2, 6, 9, 12],
  [-2, -5, -8, -13, 1, 4, 7, 12],
  [-2, -4, -6, -13, 1, 3, 5, 12],
  [-3, -6, -8, -12, 2, 5, 7, 11],
  [-3, -7, -9, -11, 2, 6, 8, 10],
  [-4, -7, -8, -11, 3, 6, 7, 10],
  [-3, -5, -8, -11, 2, 4, 7, 10],
  [-2, -6, -8, -10, 1, 5, 7, 9],
  [-2, -5, -8, -10, 1, 4, 7, 9],
  [-2, -4, -8, -10, 1, 3, 7, 9],
  [-2, -5, -7, -10, 1, 4, 6, 9],
  [-3, -4, -7, -10, 2, 3, 6, 9],
  [-1, -2, -3, -10, 0, 1, 2, 9],
  [-4, -6, -8, -9, 3, 5, 7, 8],
  [-3, -5, -7, -9, 2, 4, 6, 8],
];

/// The pixels (row by row) of a block's halves: side by side, then one over
/// the other.
const List<List<int>> _halves = [
  [0, 1, 4, 5, 8, 9, 12, 13],
  [2, 3, 6, 7, 10, 11, 14, 15],
  [0, 1, 2, 3, 4, 5, 6, 7],
  [8, 9, 10, 11, 12, 13, 14, 15],
];

/// The best way found to draw half a block: a base colour and a table.
final class _Half {
  int r = 0, g = 0, b = 0;
  int table = 0;
  double error = double.infinity;
}

final class _Etc2Encoder {
  _Etc2Encoder(bool perceptual)
    : _wr = perceptual ? 0.299 : 1 / 3,
      _wg = perceptual ? 0.587 : 1 / 3,
      _wb = perceptual ? 0.114 : 1 / 3;

  final double _wr, _wg, _wb;

  final Float64List _average = Float64List(12);
  final List<_Half> _coarse = [for (var i = 0; i < 4; i++) _Half()];
  final List<_Half> _fine = [for (var i = 0; i < 4; i++) _Half()];
  final Int32List _planar = Int32List(9);

  void encode(Uint8List px, Uint8List out, int at) {
    for (var half = 0; half < 4; half++) {
      var r = 0, g = 0, b = 0;
      for (final i in _halves[half]) {
        r += px[i * 4];
        g += px[i * 4 + 1];
        b += px[i * 4 + 2];
      }
      _average[half * 3] = r / 8;
      _average[half * 3 + 1] = g / 8;
      _average[half * 3 + 2] = b / 8;
    }
    var best = double.infinity;
    var flip = 0;
    var differential = false;
    for (var f = 0; f < 2; f++) {
      final a = f * 2, b = a + 1;
      // Two colours of 5 bits each, no more than 3 steps apart...
      _fit(px, a, 31, null, _fine[a]);
      _fit(px, b, 31, _fine[a], _fine[b]);
      final fine = _fine[a].error + _fine[b].error;
      if (fine < best) {
        best = fine;
        flip = f;
        differential = true;
      }
      // ... or of 4 bits, as far apart as they like.
      if (fine < 1) continue;
      _fit(px, a, 15, null, _coarse[a]);
      _fit(px, b, 15, null, _coarse[b]);
      final coarse = _coarse[a].error + _coarse[b].error;
      if (coarse < best) {
        best = coarse;
        flip = f;
        differential = false;
      }
    }
    if (best > 16 && _fitPlanar(px) < best) {
      _writePlanar(out, at);
      return;
    }
    final from = differential ? _fine : _coarse;
    _writeHalves(px, from[flip * 2], from[flip * 2 + 1], flip, differential, out, at);
  }

  static int _grow(int v, int most) =>
      most == 15 ? v * 17 : (v << 3) | (v >> 2);

  /// The best base and table for half [half], each part of the base 0 to
  /// [most] and, given [near], within reach of it.
  void _fit(Uint8List px, int half, int most, _Half? near, _Half out) {
    out.error = double.infinity;
    final r = _average[half * 3] * most / 255;
    final g = _average[half * 3 + 1] * most / 255;
    final b = _average[half * 3 + 2] * most / 255;
    var lastR = -1, lastG = -1, lastB = -1;
    for (var step = -1; step <= 1; step++) {
      var qr = (r + step).round().clamp(0, most);
      var qg = (g + step).round().clamp(0, most);
      var qb = (b + step).round().clamp(0, most);
      if (near != null) {
        qr = qr.clamp(math.max(0, near.r - 4), math.min(most, near.r + 3));
        qg = qg.clamp(math.max(0, near.g - 4), math.min(most, near.g + 3));
        qb = qb.clamp(math.max(0, near.b - 4), math.min(most, near.b + 3));
      }
      if (qr == lastR && qg == lastG && qb == lastB) continue;
      lastR = qr;
      lastG = qg;
      lastB = qb;
      _tables(px, half, qr, qg, qb, most, out);
    }
  }

  final Float64List _along = Float64List(8);

  void _tables(
    Uint8List px,
    int half,
    int qr,
    int qg,
    int qb,
    int most,
    _Half out,
  ) {
    final br = _grow(qr, most), bg = _grow(qg, most), bb = _grow(qb, most);
    // A step moves red, green and blue alike: what is left of a pixel's
    // distance after it is the same for every step, so only how far it is
    // along grey counts.
    var rest = 0.0;
    var k = 0;
    for (final i in _halves[half]) {
      final dr = px[i * 4] - br, dg = px[i * 4 + 1] - bg, db = px[i * 4 + 2] - bb;
      final s = _wr * dr + _wg * dg + _wb * db;
      _along[k++] = s;
      rest += _wr * dr * dr + _wg * dg * dg + _wb * db * db - s * s;
    }
    if (rest >= out.error) return;
    // Near black or white a step is cut off, which this leaves out: such a
    // table looks a little better than it is.
    for (var t = 0; t < 8; t++) {
      final small = _etcSteps[t][0], large = _etcSteps[t][1];
      var error = rest;
      for (var i = 0; i < 8 && error < out.error; i++) {
        final s = _along[i].abs();
        final a = s - small, b = s - large;
        error += math.min(a * a, b * b);
      }
      if (error < out.error) {
        out
          ..error = error
          ..table = t
          ..r = qr
          ..g = qg
          ..b = qb;
      }
    }
  }

  void _writeHalves(
    Uint8List px,
    _Half a,
    _Half b,
    int flip,
    bool differential,
    Uint8List out,
    int at,
  ) {
    if (differential) {
      out[at] = (a.r << 3) | ((b.r - a.r) & 7);
      out[at + 1] = (a.g << 3) | ((b.g - a.g) & 7);
      out[at + 2] = (a.b << 3) | ((b.b - a.b) & 7);
    } else {
      out[at] = (a.r << 4) | b.r;
      out[at + 1] = (a.g << 4) | b.g;
      out[at + 2] = (a.b << 4) | b.b;
    }
    out[at + 3] =
        (a.table << 5) | (b.table << 2) | (differential ? 2 : 0) | flip;
    final most = differential ? 31 : 15;
    var high = 0, low = 0;
    for (var h = 0; h < 2; h++) {
      final half = h == 0 ? a : b;
      final br = _grow(half.r, most), bg = _grow(half.g, most);
      final bb = _grow(half.b, most);
      final steps = _etcSteps[half.table];
      for (final i in _halves[flip * 2 + h]) {
        final r = px[i * 4], g = px[i * 4 + 1], b = px[i * 4 + 2];
        var best = double.infinity, index = 0;
        for (var s = 0; s < 4; s++) {
          final dr = r - _clamp255(br + steps[s]);
          final dg = g - _clamp255(bg + steps[s]);
          final db = b - _clamp255(bb + steps[s]);
          final error = _wr * dr * dr + _wg * dg * dg + _wb * db * db;
          if (error < best) {
            best = error;
            index = s;
          }
        }
        // Down the columns.
        final bit = (i & 3) * 4 + (i >> 2);
        high |= (index >> 1) << bit;
        low |= (index & 1) << bit;
      }
    }
    out[at + 4] = high >> 8;
    out[at + 5] = high & 255;
    out[at + 6] = low >> 8;
    out[at + 7] = low & 255;
  }

  /// Fits a plane of colour: at the block's corner, 4 pixels right of it
  /// and 4 below. Its error.
  double _fitPlanar(Uint8List px) {
    for (var c = 0; c < 3; c++) {
      var sum = 0.0, sx = 0.0, sy = 0.0;
      for (var y = 0; y < 4; y++) {
        for (var x = 0; x < 4; x++) {
          final v = px[(y * 4 + x) * 4 + c].toDouble();
          sum += v;
          sx += v * (x - 1.5);
          sy += v * (y - 1.5);
        }
      }
      // Least squares: the sums of (x - 1.5)² over the block are 20.
      final right = sx / 20, down = sy / 20;
      final corner = sum / 16 - 1.5 * (right + down);
      final most = c == 1 ? 127 : 63;
      int q(double v) => (v * most / 255).round().clamp(0, most);
      _planar[c] = q(corner);
      _planar[3 + c] = q(corner + 4 * right);
      _planar[6 + c] = q(corner + 4 * down);
    }
    var error = 0.0;
    for (var c = 0; c < 3; c++) {
      final o = _growPlanar(_planar[c], c);
      final h = _growPlanar(_planar[3 + c], c);
      final v = _growPlanar(_planar[6 + c], c);
      final w = c == 0 ? _wr : (c == 1 ? _wg : _wb);
      for (var y = 0; y < 4; y++) {
        for (var x = 0; x < 4; x++) {
          final d =
              px[(y * 4 + x) * 4 + c] -
              _clamp255((x * (h - o) + y * (v - o) + 4 * o + 2) >> 2);
          error += w * d * d;
        }
      }
    }
    return error;
  }

  void _writePlanar(Uint8List out, int at) {
    final ro = _planar[0], go = _planar[1], bo = _planar[2];
    final rh = _planar[3], gh = _planar[4], bh = _planar[5];
    final rv = _planar[6], gv = _planar[7], bv = _planar[8];
    // Red and green must read as a differential block's in range, and blue
    // as out of it: that is what says the block is a plane.
    var b0 = (ro << 1) | (go >> 6);
    if (((b0 >> 3) & 15) + _signed3(b0 & 7) < 0) b0 |= 128;
    var b1 = ((go & 63) << 1) | (bo >> 5);
    if (((b1 >> 3) & 15) + _signed3(b1 & 7) < 0) b1 |= 128;
    final middle = (bo >> 3) & 3, low = bo & 7;
    final b2 =
        (middle << 3) |
        (low >> 1) |
        (middle + (low >> 1) >= 4 ? 0xE0 : 0x04);
    out[at] = b0;
    out[at + 1] = b1;
    out[at + 2] = b2;
    out[at + 3] = ((low & 1) << 7) | ((rh >> 1) << 2) | 2 | (rh & 1);
    out[at + 4] = (gh << 1) | (bh >> 5);
    out[at + 5] = ((bh & 31) << 3) | (rv >> 3);
    out[at + 6] = ((rv & 7) << 5) | (gv >> 2);
    out[at + 7] = ((gv & 3) << 6) | bv;
  }
}

int _signed3(int v) => v > 3 ? v - 8 : v;

int _growPlanar(int v, int channel) =>
    channel == 1 ? (v << 1) | (v >> 6) : (v << 2) | (v >> 4);

void _decodeEtc2(Uint8List from, int at, Uint8List px) {
  final b0 = from[at], b1 = from[at + 1], b2 = from[at + 2], b3 = from[at + 3];
  final bases = Int32List(6);
  if (b3 & 2 == 0) {
    bases
      ..[0] = (b0 >> 4) * 17
      ..[1] = (b1 >> 4) * 17
      ..[2] = (b2 >> 4) * 17
      ..[3] = (b0 & 15) * 17
      ..[4] = (b1 & 15) * 17
      ..[5] = (b2 & 15) * 17;
  } else {
    final r = b0 >> 3, g = b1 >> 3, b = b2 >> 3;
    final r2 = r + _signed3(b0 & 7), g2 = g + _signed3(b1 & 7);
    final bl2 = b + _signed3(b2 & 7);
    if (r2 < 0 || r2 > 31 || g2 < 0 || g2 > 31) {
      throw const FormatException('An ETC2 block of a mode not read here.');
    }
    if (bl2 < 0 || bl2 > 31) {
      _decodePlanar(from, at, px);
      return;
    }
    int grow(int v) => (v << 3) | (v >> 2);
    bases
      ..[0] = grow(r)
      ..[1] = grow(g)
      ..[2] = grow(b)
      ..[3] = grow(r2)
      ..[4] = grow(g2)
      ..[5] = grow(bl2);
  }
  final flip = b3 & 1;
  final high = (from[at + 4] << 8) | from[at + 5];
  final low = (from[at + 6] << 8) | from[at + 7];
  for (var h = 0; h < 2; h++) {
    final steps = _etcSteps[h == 0 ? b3 >> 5 : (b3 >> 2) & 7];
    for (final i in _halves[flip * 2 + h]) {
      final bit = (i & 3) * 4 + (i >> 2);
      final step = steps[(((high >> bit) & 1) << 1) | ((low >> bit) & 1)];
      px[i * 4] = _clamp255(bases[h * 3] + step);
      px[i * 4 + 1] = _clamp255(bases[h * 3 + 1] + step);
      px[i * 4 + 2] = _clamp255(bases[h * 3 + 2] + step);
      px[i * 4 + 3] = 255;
    }
  }
}

void _decodePlanar(Uint8List from, int at, Uint8List px) {
  final b0 = from[at], b1 = from[at + 1], b2 = from[at + 2], b3 = from[at + 3];
  final b4 = from[at + 4], b5 = from[at + 5], b6 = from[at + 6];
  final b7 = from[at + 7];
  final corner = [
    (b0 >> 1) & 63,
    ((b0 & 1) << 6) | ((b1 >> 1) & 63),
    ((b1 & 1) << 5) | (((b2 >> 3) & 3) << 3) | ((b2 & 3) << 1) | (b3 >> 7),
  ];
  final right = [
    (((b3 >> 2) & 31) << 1) | (b3 & 1),
    b4 >> 1,
    ((b4 & 1) << 5) | (b5 >> 3),
  ];
  final down = [
    ((b5 & 7) << 3) | (b6 >> 5),
    ((b6 & 31) << 2) | (b7 >> 6),
    b7 & 63,
  ];
  for (var c = 0; c < 3; c++) {
    final o = _growPlanar(corner[c], c);
    final h = _growPlanar(right[c], c), v = _growPlanar(down[c], c);
    for (var y = 0; y < 4; y++) {
      for (var x = 0; x < 4; x++) {
        px[(y * 4 + x) * 4 + c] = _clamp255(
          (x * (h - o) + y * (v - o) + 4 * o + 2) >> 2,
        );
      }
    }
  }
  for (var i = 0; i < 16; i++) {
    px[i * 4 + 3] = 255;
  }
}

void _encodeAlpha(Uint8List px, Uint8List out, int at) {
  var low = 255, high = 0;
  for (var i = 0; i < 16; i++) {
    final a = px[i * 4 + 3];
    if (a < low) low = a;
    if (a > high) high = a;
  }
  var base = low, multiplier = 1, table = 13;
  if (high > low) {
    var best = 1 << 30;
    for (var t = 0; t < 16 && best > 0; t++) {
      final steps = _alphaSteps[t];
      final first = ((high - low) / (steps[7] - steps[3])).round();
      for (var m = first - 1; m <= first + 1; m++) {
        if (m < 1 || m > 15) continue;
        final middle = _clamp255(
          ((high - steps[7] * m + low - steps[3] * m) / 2).round(),
        );
        var error = 0;
        for (var i = 0; i < 16 && error < best; i++) {
          final a = px[i * 4 + 3];
          var least = 1 << 20;
          for (var s = 0; s < 8; s++) {
            final d = a - _clamp255(middle + steps[s] * m);
            if (d * d < least) least = d * d;
          }
          error += least;
        }
        if (error < best) {
          best = error;
          base = middle;
          multiplier = m;
          table = t;
        }
      }
    }
  }
  out[at] = base;
  out[at + 1] = (multiplier << 4) | table;
  final steps = _alphaSteps[table];
  // Three bits a pixel, down the columns, the first highest.
  var bits = 0, held = 0, to = at + 2;
  for (var x = 0; x < 4; x++) {
    for (var y = 0; y < 4; y++) {
      final a = px[(y * 4 + x) * 4 + 3];
      var least = 1 << 20, index = 0;
      for (var s = 0; s < 8; s++) {
        final d = a - _clamp255(base + steps[s] * multiplier);
        if (d * d < least) {
          least = d * d;
          index = s;
        }
      }
      bits = (bits << 3) | index;
      held += 3;
      if (held >= 8) {
        held -= 8;
        out[to++] = (bits >> held) & 255;
        bits &= (1 << held) - 1;
      }
    }
  }
}

void _decodeAlpha(Uint8List from, int at, Uint8List px) {
  final base = from[at], multiplier = from[at + 1] >> 4;
  final steps = _alphaSteps[from[at + 1] & 15];
  var bits = 0, held = 0, next = at + 2;
  for (var x = 0; x < 4; x++) {
    for (var y = 0; y < 4; y++) {
      if (held < 3) {
        bits = (bits << 8) | from[next++];
        held += 8;
      }
      held -= 3;
      final index = (bits >> held) & 7;
      bits &= (1 << held) - 1;
      px[(y * 4 + x) * 4 + 3] = _clamp255(base + steps[index] * multiplier);
    }
  }
}

/// Where each of BC7's sixteen indices lies between two colours, in 64ths.
const List<int> _bc7Weights = [
  0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64, //
];

/// BC7's mode 6: two colours with alpha, seven bits and a shared one each,
/// and sixteen steps between them.
final class _Bc7Encoder {
  final Float64List _mean = Float64List(4), _axis = Float64List(4);
  final Float64List _next = Float64List(4);
  final Float64List _from = Float64List(4), _to = Float64List(4);
  final Int32List _ends = Int32List(8), _best = Int32List(8);
  final Uint8List _index = Uint8List(16), _bestIndex = Uint8List(16);

  void encode(Uint8List px, Uint8List out, int at) {
    _line(px);
    var best = 1 << 30;
    for (var pass = 0; pass < 3; pass++) {
      final error = _quantize(px);
      if (error < best) {
        best = error;
        _best.setAll(0, _ends);
        _bestIndex.setAll(0, _index);
      } else {
        break;
      }
      if (error == 0 || !_refit(px)) break;
    }
    _write(out, at);
  }

  /// The line through the block's colours: its ends in [_from] and [_to].
  void _line(Uint8List px) {
    _mean.fillRange(0, 4, 0);
    for (var i = 0; i < 64; i++) {
      _mean[i & 3] += px[i] / 16;
    }
    // The way they spread most: a few turns of the power method.
    var widest = 0, width = -1;
    for (var c = 0; c < 4; c++) {
      var low = 255, high = 0;
      for (var i = c; i < 64; i += 4) {
        low = math.min(low, px[i]);
        high = math.max(high, px[i]);
      }
      if (high - low > width) {
        width = high - low;
        widest = c;
      }
    }
    _axis.fillRange(0, 4, 0);
    _axis[widest] = 1;
    for (var turn = 0; turn < 5; turn++) {
      _next.fillRange(0, 4, 0);
      for (var i = 0; i < 64; i += 4) {
        var along = 0.0;
        for (var c = 0; c < 4; c++) {
          along += (px[i + c] - _mean[c]) * _axis[c];
        }
        for (var c = 0; c < 4; c++) {
          _next[c] += (px[i + c] - _mean[c]) * along;
        }
      }
      var length = 0.0;
      for (var c = 0; c < 4; c++) {
        length += _next[c] * _next[c];
      }
      if (length < 1e-9) break;
      length = math.sqrt(length);
      for (var c = 0; c < 4; c++) {
        _axis[c] = _next[c] / length;
      }
    }
    var low = 0.0, high = 0.0;
    for (var i = 0; i < 64; i += 4) {
      var along = 0.0;
      for (var c = 0; c < 4; c++) {
        along += (px[i + c] - _mean[c]) * _axis[c];
      }
      low = math.min(low, along);
      high = math.max(high, along);
    }
    for (var c = 0; c < 4; c++) {
      _from[c] = (_mean[c] + _axis[c] * low).clamp(0.0, 255.0);
      _to[c] = (_mean[c] + _axis[c] * high).clamp(0.0, 255.0);
    }
  }

  /// [_from] and [_to] as the block can hold them, in [_ends], and each
  /// pixel's index; how far off that is.
  int _quantize(Uint8List px) {
    for (var end = 0; end < 2; end++) {
      final v = end == 0 ? _from : _to;
      var least = double.infinity, shared = 0;
      for (var p = 0; p < 2; p++) {
        var error = 0.0;
        for (var c = 0; c < 4; c++) {
          final q = ((v[c] - p) / 2).round().clamp(0, 127) * 2 + p;
          error += (q - v[c]) * (q - v[c]);
        }
        // Solid stays solid.
        if (v[3] >= 254.5 && p == 0) error += 1e6;
        if (error < least) {
          least = error;
          shared = p;
        }
      }
      for (var c = 0; c < 4; c++) {
        _ends[end * 4 + c] =
            ((v[c] - shared) / 2).round().clamp(0, 127) * 2 + shared;
      }
    }
    var span = 0;
    for (var c = 0; c < 4; c++) {
      final d = _ends[4 + c] - _ends[c];
      span += d * d;
    }
    var error = 0;
    for (var i = 0; i < 16; i++) {
      var guess = 0;
      if (span > 0) {
        var along = 0;
        for (var c = 0; c < 4; c++) {
          along += (px[i * 4 + c] - _ends[c]) * (_ends[4 + c] - _ends[c]);
        }
        guess = (along * 15 / span).round().clamp(0, 15);
      }
      var least = 1 << 30, index = guess;
      for (
        var k = math.max(0, guess - 1);
        k <= math.min(15, guess + 1);
        k++
      ) {
        final w = _bc7Weights[k];
        var e = 0;
        for (var c = 0; c < 4; c++) {
          final d =
              px[i * 4 + c] -
              ((_ends[c] * (64 - w) + _ends[4 + c] * w + 32) >> 6);
          e += d * d;
        }
        if (e < least) {
          least = e;
          index = k;
        }
      }
      _index[i] = index;
      error += least;
    }
    return error;
  }

  /// Moves [_from] and [_to] to where the pixels, at their indices, would
  /// have them.
  bool _refit(Uint8List px) {
    var aa = 0.0, ab = 0.0, bb = 0.0;
    for (var i = 0; i < 16; i++) {
      final w = _bc7Weights[_index[i]] / 64;
      aa += (1 - w) * (1 - w);
      ab += (1 - w) * w;
      bb += w * w;
    }
    final det = aa * bb - ab * ab;
    if (det < 1e-6) return false;
    for (var c = 0; c < 4; c++) {
      var a = 0.0, b = 0.0;
      for (var i = 0; i < 16; i++) {
        final w = _bc7Weights[_index[i]] / 64;
        a += (1 - w) * px[i * 4 + c];
        b += w * px[i * 4 + c];
      }
      _from[c] = ((a * bb - b * ab) / det).clamp(0.0, 255.0);
      _to[c] = ((b * aa - a * ab) / det).clamp(0.0, 255.0);
    }
    return true;
  }

  int _bit = 0;

  void _put(Uint8List out, int at, int value, int bits) {
    for (var i = 0; i < bits; i++, _bit++) {
      if ((value >> i) & 1 != 0) out[at + (_bit >> 3)] |= 1 << (_bit & 7);
    }
  }

  void _write(Uint8List out, int at) {
    // The first index has no room for its highest bit: turned round, its is
    // zero.
    final turned = _bestIndex[0] > 7;
    final a = turned ? 4 : 0, b = 4 - a;
    out.fillRange(at, at + 16, 0);
    _bit = 0;
    _put(out, at, 64, 7);
    for (var c = 0; c < 4; c++) {
      _put(out, at, _best[a + c] >> 1, 7);
      _put(out, at, _best[b + c] >> 1, 7);
    }
    _put(out, at, _best[a] & 1, 1);
    _put(out, at, _best[b] & 1, 1);
    for (var i = 0; i < 16; i++) {
      final k = turned ? 15 - _bestIndex[i] : _bestIndex[i];
      _put(out, at, k, i == 0 ? 3 : 4);
    }
  }
}

void _decodeBc7(Uint8List from, int at, Uint8List px) {
  if (from[at] & 127 != 64) {
    throw const FormatException('A BC7 block of a mode not read here.');
  }
  var bit = 7;
  int take(int bits) {
    var v = 0;
    for (var i = 0; i < bits; i++, bit++) {
      v |= ((from[at + (bit >> 3)] >> (bit & 7)) & 1) << i;
    }
    return v;
  }

  final ends = Int32List(8);
  for (var c = 0; c < 4; c++) {
    ends[c] = take(7) << 1;
    ends[4 + c] = take(7) << 1;
  }
  final p0 = take(1), p1 = take(1);
  for (var c = 0; c < 4; c++) {
    ends[c] |= p0;
    ends[4 + c] |= p1;
  }
  for (var i = 0; i < 16; i++) {
    final w = _bc7Weights[take(i == 0 ? 3 : 4)];
    for (var c = 0; c < 4; c++) {
      px[i * 4 + c] = (ends[c] * (64 - w) + ends[4 + c] * w + 32) >> 6;
    }
  }
}
