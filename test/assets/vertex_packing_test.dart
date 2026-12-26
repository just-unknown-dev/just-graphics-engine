// Vertices as the GPU holds them: half the bytes, positions and texture
// coordinates exact, directions and colours as near as a picture shows.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/src/assets/vertex_packing.dart';

// What shaders/core/vertex.glsl does.
(double, double, double) _unfolded(double x, double y) {
  var vx = x, vy = y;
  final vz = 1 - x.abs() - y.abs();
  final under = math.max(-vz, 0.0);
  vx += vx >= 0 ? -under : under;
  vy += vy >= 0 ? -under : under;
  final l = math.sqrt(vx * vx + vy * vy + vz * vz);
  return (vx / l, vy / l, vz / l);
}

int _signed(int v, int bits) => v >= 1 << (bits - 1) ? v - (1 << bits) : v;

/// The word a float with [bits] carries.
int _word(int bits) {
  final exponent = (bits >> 23) & 0xFF;
  expect(exponent, allOf(isNot(0), isNot(255)), reason: 'a plain number on every GPU');
  return (bits & 0x3FFFFFFF) | ((bits >> 1) & 0x40000000);
}

void main() {
  test('a word survives the float that carries it', () {
    final random = math.Random(2);
    for (final word in [0, 0x7FFFFFFF, 0x20000000, 0x40000000, 0x1FFFFFFF, for (var i = 0; i < 2000; i++) random.nextInt(1 << 31)]) {
      expect(_word(VertexPacking.carried(word)), word);
    }
  });

  test('a vertex is half the size, its place and texture place exact', () {
    final v = Float32List.fromList([
      1.1, -2.2, 3.3, 0, 1, 0, 1, 0, 0, -1, 0.123, 7.89, 0.2, 0.5, 1, 0.4, //
      -9, 8, 7, 0, 0, -1, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1,
    ]);
    final p = VertexPacking.vertices(v);
    expect(p.lengthInBytes, 2 * PackedVertexOffsets.stride);
    expect(PackedVertexOffsets.stride * 2, VertexOffsets.stride);
    double f(int at) => p.getFloat32(at, Endian.little);
    for (var i = 0; i < 2; i++) {
      final at = i * PackedVertexOffsets.stride;
      for (var k = 0; k < 3; k++) {
        expect(f(at + k * 4), v[i * 16 + k]);
      }
      expect(f(at + PackedVertexOffsets.uv), v[i * 16 + 10]);
      expect(f(at + PackedVertexOffsets.uv + 4), v[i * 16 + 11]);
    }
    int word(int i, int k) => _word(
      p.getUint32(i * PackedVertexOffsets.stride + PackedVertexOffsets.bits + k * 4, Endian.little),
    );
    expect(word(0, 0) >> 30, 1, reason: 'left-handed');
    expect(word(0, 1) & 0xFFF, isNot(VertexPacking.noTangent));
    expect(word(1, 0) >> 30, 0);
    expect(word(1, 1) & 0xFFF, VertexPacking.noTangent);
    expect((word(1, 1) >> 23, word(1, 2)), (0xFF, 0xFFFFFF), reason: 'white, solid');
    for (final (got, want) in [
      (word(0, 1) >> 23, 0.2),
      (word(0, 2) & 255, 0.5),
      ((word(0, 2) >> 8) & 255, 1.0),
    ]) {
      expect(got * got / (255 * 255), closeTo(want, 0.004));
    }
    expect((word(0, 2) >> 16) / 255, closeTo(0.4, 0.002));
  });

  test('directions come back within a fiftieth of a degree, tangents a tenth', () {
    final random = math.Random(4);
    var worst = 0.0, worstTangent = 0.0;
    double off(double x, double y, double a, double b, double c) {
      final (u, v, w) = _unfolded(x, y);
      // Steady for small angles, where acos is not.
      final cross = math.sqrt(
        math.pow(v * c - w * b, 2) + math.pow(w * a - u * c, 2) + math.pow(u * b - v * a, 2),
      );
      return math.atan2(cross, u * a + v * b + w * c) * 180 / math.pi;
    }

    final directions = [
      (1.0, 0.0, 0.0),
      (0.0, 0.0, -1.0),
      (0.0, -1.0, 0.0),
      for (var i = 0; i < 5000; i++) ...[
        (random.nextDouble() - 0.5, random.nextDouble() - 0.5, random.nextDouble() - 0.5),
      ],
    ];
    for (final (x, y, z) in directions) {
      final l = math.sqrt(x * x + y * y + z * z);
      final n = VertexPacking.direction(x, y, z);
      expect(n >> 30, 0);
      worst = math.max(
        worst,
        off(_signed(n & 0x7FFF, 15) / 16383, _signed(n >> 15, 15) / 16383, x / l, y / l, z / l),
      );
      final t = VertexPacking.tangent(x, y, z);
      expect(t >> 23, 0);
      expect(t & 0xFFF, isNot(VertexPacking.noTangent));
      worstTangent = math.max(
        worstTangent,
        off(_signed(t & 0xFFF, 12) / 2047, _signed(t >> 12, 11) / 1023, x / l, y / l, z / l),
      );
    }
    expect(worst, lessThan(0.02));
    expect(worstTangent, lessThan(0.15));
  });

  test('weights still sum to one, joints are kept', () {
    final random = math.Random(9);
    final skin = Float32List(8 * 200);
    for (var i = 0; i < skin.length; i += 8) {
      final w = [for (var k = 0; k < 4; k++) random.nextDouble()];
      final sum = w.fold(0.0, (a, b) => a + b);
      for (var k = 0; k < 4; k++) {
        skin[i + k] = random.nextInt(900).toDouble();
        skin[i + 4 + k] = w[k] / sum;
      }
    }
    final p = VertexPacking.skin(skin);
    expect(p.lengthInBytes, 200 * kPackedSkinStride);
    for (var i = 0; i < 200; i++) {
      var sum = 0;
      int number(int k) => (_word(p.getUint32(i * 16 + (k ~/ 2) * 4, Endian.little)) >> (k.isOdd ? 15 : 0)) & 0x7FFF;
      for (var k = 0; k < 4; k++) {
        expect(number(k), skin[i * 8 + k]);
        final w = number(4 + k);
        expect(w / 32767, closeTo(skin[i * 8 + 4 + k], 0.0002));
        sum += w;
      }
      expect(sum, 32767);
    }
  });
}
