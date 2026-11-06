// Meshes built in code: surfaces of revolution, discs, the faceted look,
// texture fitting, and the vertices the renderer takes.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/assets.dart';

/// Every triangle of [mesh] faces the way its vertices' normals point.
void _expectWoundOutward(Shape3DMesh mesh) {
  final p = mesh.positions, n = mesh.normals, i = mesh.indices;
  for (var t = 0; t < i.length; t += 3) {
    final a = i[t] * 3, b = i[t + 1] * 3, c = i[t + 2] * 3;
    final ux = p[b] - p[a], uy = p[b + 1] - p[a + 1], uz = p[b + 2] - p[a + 2];
    final vx = p[c] - p[a], vy = p[c + 1] - p[a + 1], vz = p[c + 2] - p[a + 2];
    final fx = uy * vz - uz * vy,
        fy = uz * vx - ux * vz,
        fz = ux * vy - uy * vx;
    final nx = n[a] + n[b] + n[c],
        ny = n[a + 1] + n[b + 1] + n[c + 1],
        nz = n[a + 2] + n[b + 2] + n[c + 2];
    expect(fx * nx + fy * ny + fz * nz, greaterThan(0), reason: 'triangle $t');
  }
}

(double, double, double, double) _uvRange(Shape3DMesh mesh) {
  var u0 = double.infinity, v0 = double.infinity;
  var u1 = -double.infinity, v1 = -double.infinity;
  for (var k = 0; k < mesh.uvs.length; k += 2) {
    u0 = math.min(u0, mesh.uvs[k]);
    u1 = math.max(u1, mesh.uvs[k]);
    v0 = math.min(v0, mesh.uvs[k + 1]);
    v1 = math.max(v1, mesh.uvs[k + 1]);
  }
  return (u0, u1, v0, v1);
}

void main() {
  group('lathe', () {
    // A cylinder's wall: radius 1 from y = 0 to y = 2, normals outward.
    const wall = [(1.0, 0.0, 1.0, 0.0, 0.0), (1.0, 2.0, 1.0, 0.0, 2.0)];

    test('sweeps a profile round Y, faces outward, texture once round', () {
      final mesh =
          (MeshBuilder()
                ..lathe(wall, 8, aroundLength: 2 * math.pi, profileLength: 2))
              .build();
      expect(mesh.vertexCount, 2 * 9, reason: 'a seam column repeats');
      expect(mesh.triangleCount, 2 * 8);
      _expectWoundOutward(mesh);
      for (var k = 0; k < mesh.positions.length; k += 3) {
        final r = math.sqrt(
          mesh.positions[k] * mesh.positions[k] +
              mesh.positions[k + 2] * mesh.positions[k + 2],
        );
        expect(r, closeTo(1, 1e-6), reason: 'float32 positions');
      }
      final (u0, u1, v0, v1) = _uvRange(mesh);
      expect((u0, u1, v0, v1), (0.0, 1.0, 0.0, 1.0));
    });

    test('in metres, the texture runs the lengths given', () {
      final mesh = (MeshBuilder(
        const Shape3DUv.metresAt(1, 1, 1),
      )..lathe(wall, 8, aroundLength: 2 * math.pi, profileLength: 2)).build();
      final (u0, u1, v0, v1) = _uvRange(mesh);
      expect(u0, 0);
      expect(u1, closeTo(2 * math.pi, 1e-5));
      expect((v0, v1), (0.0, 2.0));
    });
  });

  test('a disc faces up (-Y) or down, its texture spanning it once', () {
    for (final up in [true, false]) {
      final mesh = (MeshBuilder()..disc(1, 0.5, 12, up: up)).build();
      expect(mesh.vertexCount, 1 + 13);
      expect(mesh.triangleCount, 12);
      _expectWoundOutward(mesh);
      expect(mesh.normals[1], up ? -1 : 1);
      final (u0, u1, v0, v1) = _uvRange(mesh);
      expect((u0, u1, v0, v1), (0.0, 1.0, 0.0, 1.0));
    }
  });

  test('fitTexture stretches a run of vertices over 0..1', () {
    final b = MeshBuilder()
      ..vertex(0, 0, 0, 0, -1, 0, 2, 3)
      ..vertex(1, 0, 0, 0, -1, 0, 6, 3)
      ..vertex(0, 0, 1, 0, -1, 0, 4, 5)
      ..vertex(9, 9, 9, 0, -1, 0, 7, 7);
    b.fitTexture(0, 3);
    final uvs = b.build().uvs;
    expect(uvs.sublist(0, 6), [0, 0, 1, 0, 0.5, 1]);
    expect(uvs.sublist(6), [7, 7], reason: 'outside the run: untouched');
  });

  test('faceted: a vertex per corner, each with its face normal', () {
    final smooth =
        (MeshBuilder()..lathe(
              const [(1.0, 0.0, 1.0, 0.0, 0.0), (0.0, 1.0, 1.0, 0.0, 1.0)],
              6,
              aroundLength: 1,
              profileLength: 1,
            ))
            .build();
    final flat = smooth.faceted();
    expect(flat.vertexCount, smooth.triangleCount * 3);
    expect(flat.triangleCount, smooth.triangleCount);
    _expectWoundOutward(flat);
    for (var t = 0; t < flat.indices.length; t += 3) {
      final a = flat.indices[t] * 3, b = flat.indices[t + 1] * 3;
      expect(flat.normals.sublist(a, a + 3), flat.normals.sublist(b, b + 3));
    }
    expect(flat.bounds.max.y, closeTo(smooth.bounds.max.y, 1e-9));
  });

  test('toPrimitive: interleaved, no tangents, white vertex colour', () {
    final mesh = (MeshBuilder()..box(0, 0, 0, 1, 2, 3)).build();
    final primitive = mesh.toPrimitive(material: 4);
    expect(primitive.vertexCount, mesh.vertexCount);
    expect(primitive.indices, mesh.indices);
    expect(primitive.material, 4);
    expect(primitive.hasTangents, isFalse);
    expect(primitive.skin, isNull);
    final v = primitive.vertices;
    for (var i = 0; i < mesh.vertexCount; i++) {
      final o = i * kVertexFloats;
      expect(v.sublist(o, o + 3), mesh.positions.sublist(i * 3, i * 3 + 3));
      expect(v.sublist(o + 3, o + 6), mesh.normals.sublist(i * 3, i * 3 + 3));
      expect(v.sublist(o + 6, o + 10), Float32List(4));
      expect(v.sublist(o + 10, o + 12), mesh.uvs.sublist(i * 2, i * 2 + 2));
      expect(v.sublist(o + 12, o + 16), [1, 1, 1, 1]);
    }
    expect(
      [primitive.bounds.max.x, primitive.bounds.max.y, primitive.bounds.max.z],
      [1, 2, 3],
    );
  });
}
