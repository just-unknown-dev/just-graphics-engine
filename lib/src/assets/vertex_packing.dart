import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'model_data.dart';

/// Byte offsets of each attribute inside one vertex as the GPU holds it.
///
/// Half of [VertexOffsets]' size: positions and texture coordinates as they
/// are, the normal, tangent and colour in three words, which
/// `shaders/core/vertex.glsl` unpacks.
@internal
abstract final class PackedVertexOffsets {
  /// Position, 3 floats.
  static const int position = 0;

  /// Texture coordinate, 2 floats.
  static const int uv = 12;

  /// Normal, tangent and colour, 3 words ([VertexPacking.carried]).
  static const int bits = 20;

  /// Bytes per vertex.
  static const int stride = 32;
}

/// Bytes of a vertex's joints and weights as the GPU holds them: eight
/// 15-bit numbers in four words.
@internal
const int kPackedSkinStride = 16;

/// Turns vertices as a model holds them into what the GPU draws: 32 bytes
/// each in place of 64, and 16 for its joints in place of 32.
@internal
abstract final class VertexPacking {
  /// The first number of a tangent that is none: the shader derives one.
  static const int noTangent = 0x800;

  /// The bits of the float that carries [word], 31 bits, to the shader:
  /// OpenGL ES through Impeller takes no whole numbers for vertices. Its
  /// bit 30 is what its bit 29 is not, so the float is never a NaN, an
  /// infinity or a denormal, which a GPU may change on the way.
  static int carried(int word) => (word & 0x3FFFFFFF) | (~word & 0x20000000) << 1 | (word & 0x40000000) << 1;

  /// Makes [data]'s vertices ready for the GPU ([PrimitiveData.packed]):
  /// where it is read, in another isolate, rather than as it is uploaded.
  static ModelData prepared(ModelData data) {
    for (final mesh in data.meshes) {
      for (final p in mesh.primitives) {
        p.packed ??= of(p);
      }
    }
    return data;
  }

  /// [primitive]'s vertices, and its joints and weights.
  static ({ByteData vertices, ByteData? skin}) of(PrimitiveData primitive) => (
    vertices: vertices(primitive.vertices),
    skin: primitive.skin == null ? null : skin(primitive.skin!),
  );

  /// [vertices] ([kVertexFloats] floats each), each
  /// [PackedVertexOffsets.stride] bytes; written into [into] when given (as
  /// long as they are).
  static ByteData vertices(Float32List vertices, {Float32List? into}) {
    final n = vertices.length ~/ kVertexFloats;
    final floats = into ?? Float32List(n * 8);
    final bits = Uint32List.view(floats.buffer);
    for (var i = 0, v = 0, o = 0; i < n; i++, v += kVertexFloats, o += 8) {
      floats[o] = vertices[v];
      floats[o + 1] = vertices[v + 1];
      floats[o + 2] = vertices[v + 2];
      floats[o + 3] = vertices[v + 10];
      floats[o + 4] = vertices[v + 11];
      final color = VertexPacking.color(vertices[v + 12], vertices[v + 13], vertices[v + 14], vertices[v + 15]);
      bits[o + 5] = carried(
        direction(vertices[v + 3], vertices[v + 4], vertices[v + 5]) | (vertices[v + 9] < 0 ? 0x40000000 : 0),
      );
      bits[o + 6] = carried(
        tangent(vertices[v + 6], vertices[v + 7], vertices[v + 8]) | (color & 0xFF) << 23,
      );
      bits[o + 7] = carried(color >>> 8);
    }
    return floats.buffer.asByteData();
  }

  /// [skin] ([kSkinFloats] floats a vertex), each [kPackedSkinStride]
  /// bytes: joints below 32768, weights in 32767ths that still sum to 1.
  static ByteData skin(Float32List skin) {
    final out = Uint32List(skin.length ~/ 2);
    final weights = List<int>.filled(4, 0);
    for (var i = 0, o = 0; i + 7 < skin.length; i += 8, o += 4) {
      var sum = 0, most = 0;
      for (var k = 0; k < 4; k++) {
        final w = weights[k] = (skin[i + 4 + k] * 32767).round().clamp(0, 32767);
        sum += w;
        if (w > weights[most]) most = k;
      }
      // What rounding left over goes to the heaviest. Weights that never
      // summed to 1 stay as they were.
      final off = 32767 - sum;
      if (off != 0 && off.abs() <= 4) {
        weights[most] = (weights[most] + off).clamp(0, 32767);
      }
      int pair(int a, int b) => carried((a & 0x7FFF) | (b & 0x7FFF) << 15);
      out[o] = pair(skin[i].toInt(), skin[i + 1].toInt());
      out[o + 1] = pair(skin[i + 2].toInt(), skin[i + 3].toInt());
      out[o + 2] = pair(weights[0], weights[1]);
      out[o + 3] = pair(weights[2], weights[3]);
    }
    return out.buffer.asByteData();
  }

  /// A direction as two signed 15-bit numbers: folded onto an octahedron,
  /// laid flat. Within a hundredth of a degree or so.
  static int direction(double x, double y, double z) {
    final (u, v) = _octahedron(x, y, z);
    return ((u * 16383).round() & 0x7FFF) | ((v * 16383).round() & 0x7FFF) << 15;
  }

  /// A tangent the same way in 12 and 11 bits, within a tenth of a degree;
  /// [noTangent] where it has no length.
  static int tangent(double x, double y, double z) {
    if (x * x + y * y + z * z < 1e-12) return noTangent;
    final (u, v) = _octahedron(x, y, z);
    return ((u * 2047).round() & 0xFFF) | ((v * 1023).round() & 0x7FF) << 12;
  }

  /// A linear colour, 0 to 1, as four 8-bit numbers: the root of red,
  /// green and blue, which keeps the dark ones apart, and alpha as it is.
  static int color(double r, double g, double b, double a) =>
      _root(r) | _root(g) << 8 | _root(b) << 16 | _byte(a) << 24;

  static int _byte(double v) =>
      v <= 0 ? 0 : (v >= 1 ? 255 : (v * 255).round());

  static int _root(double v) => v <= 0 ? 0 : _byte(math.sqrt(v));

  static (double, double) _octahedron(double x, double y, double z) {
    final sum = x.abs() + y.abs() + z.abs();
    // No direction at all: one that points somewhere.
    if (sum < 1e-12) return (0, 0);
    final u = x / sum, v = y / sum;
    if (z >= 0) return (u, v);
    return (
      (1 - v.abs()) * (u < 0 ? -1 : 1),
      (1 - u.abs()) * (v < 0 ? -1 : 1),
    );
  }
}
