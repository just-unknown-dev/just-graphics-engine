import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';

import 'model_data.dart';

/// A 3-D shape's triangles on the CPU, in its own space: the renderer's
/// axes (+Y down), metres. Front faces wind counter-clockwise seen from
/// outside, as glTF's do once turned into engine axes.
final class Shape3DMesh {
  /// A mesh of [indices] triangles over its vertices.
  Shape3DMesh({
    required this.positions,
    required this.normals,
    required this.uvs,
    required this.indices,
  });

  /// x, y, z per vertex.
  final Float32List positions;

  /// x, y, z per vertex, unit length.
  final Float32List normals;

  /// u, v per vertex.
  final Float32List uvs;

  /// Three per triangle.
  final Uint32List indices;

  /// How many vertices there are.
  int get vertexCount => positions.length ~/ 3;

  /// How many triangles there are.
  int get triangleCount => indices.length ~/ 3;

  /// The box around every vertex; empty for no vertices.
  Aabb3 get bounds {
    final out = Aabb3();
    for (var i = 0; i < positions.length; i += 3) {
      out.addXYZ(positions[i], positions[i + 1], positions[i + 2]);
    }
    return out;
  }

  /// The same triangles, each with vertices of its own and its face's
  /// normal: hard edges everywhere, the low-poly look.
  Shape3DMesh faceted() {
    final n = indices.length;
    final p = Float32List(n * 3),
        nn = Float32List(n * 3),
        t = Float32List(n * 2);
    final idx = Uint32List(n);
    for (var tri = 0; tri < n; tri += 3) {
      final a = indices[tri] * 3,
          b = indices[tri + 1] * 3,
          c = indices[tri + 2] * 3;
      final ux = positions[b] - positions[a],
          uy = positions[b + 1] - positions[a + 1],
          uz = positions[b + 2] - positions[a + 2];
      final vx = positions[c] - positions[a],
          vy = positions[c + 1] - positions[a + 1],
          vz = positions[c + 2] - positions[a + 2];
      var fx = uy * vz - uz * vy,
          fy = uz * vx - ux * vz,
          fz = ux * vy - uy * vx;
      final len = math.sqrt(fx * fx + fy * fy + fz * fz);
      if (len > 0) {
        fx /= len;
        fy /= len;
        fz /= len;
      }
      for (var k = 0; k < 3; k++) {
        final src = indices[tri + k];
        final dst = tri + k;
        p[dst * 3] = positions[src * 3];
        p[dst * 3 + 1] = positions[src * 3 + 1];
        p[dst * 3 + 2] = positions[src * 3 + 2];
        nn[dst * 3] = fx;
        nn[dst * 3 + 1] = fy;
        nn[dst * 3 + 2] = fz;
        t[dst * 2] = uvs[src * 2];
        t[dst * 2 + 1] = uvs[src * 2 + 1];
        idx[dst] = dst;
      }
    }
    return Shape3DMesh(positions: p, normals: nn, uvs: t, indices: idx);
  }

  /// As the renderer takes it: interleaved vertices ([kVertexFloats] each:
  /// no tangents — the shader derives them — and white vertex colour).
  PrimitiveData toPrimitive({int? material = 0}) {
    final count = vertexCount;
    final v = Float32List(count * kVertexFloats);
    for (var i = 0; i < count; i++) {
      final o = i * kVertexFloats;
      v[o] = positions[i * 3];
      v[o + 1] = positions[i * 3 + 1];
      v[o + 2] = positions[i * 3 + 2];
      v[o + 3] = normals[i * 3];
      v[o + 4] = normals[i * 3 + 1];
      v[o + 5] = normals[i * 3 + 2];
      v[o + 10] = uvs[i * 2];
      v[o + 11] = uvs[i * 2 + 1];
      v[o + 12] = 1;
      v[o + 13] = 1;
      v[o + 14] = 1;
      v[o + 15] = 1;
    }
    return PrimitiveData(
      vertices: v,
      indices: indices,
      material: material,
      bounds: bounds,
      hasTangents: false,
    );
  }
}

/// How a shape lays its texture out.
///
/// [natural]: each face of a box or a plane once, round surfaces wrapped
/// once around and once along; the blocking shapes (ramp, stairs, arch,
/// polygon) once per metre of their own size.
///
/// [metres]: once per metre of the world on every surface — the shape's
/// size times the scale it is drawn at — so a grid texture keeps its scale on
/// shapes of any size.
final class Shape3DUv {
  const Shape3DUv._natural() : metres = false, sx = 1, sy = 1, sz = 1;

  /// Coordinates in metres of the world, for a shape drawn scaled by
  /// ([sx], [sy], [sz]).
  const Shape3DUv.metresAt(this.sx, this.sy, this.sz) : metres = true;

  /// Natural texture coordinates.
  static const Shape3DUv natural = Shape3DUv._natural();

  /// Whether coordinates are in metres of the world.
  final bool metres;

  /// The scale the shape is drawn at (absolute), for [metres].
  final double sx, sy, sz;

  /// Equal for equal layouts (a cache key).
  Object get key => metres ? (sx, sy, sz) : false;

  /// Length along a ring of [radius] about Y, in the world.
  double around(double radius) =>
      2 * math.pi * radius * (metres ? (sx.abs() + sz.abs()) / 2 : 1);

  /// Length [length] along Y, in the world.
  double alongY(double length) => length * (metres ? sy.abs() : 1);

  /// A length that bends every way (round a torus's tube), in the world.
  double anyway(double length) =>
      length * (metres ? (sx.abs() + sy.abs() + sz.abs()) / 3 : 1);
}
