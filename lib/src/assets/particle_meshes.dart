import 'dart:math' as math;

import 'mesh_builder.dart';
import 'shape_3d_mesh.dart';

/// The built-in meshes particles can be drawn as (mesh particles): small,
/// low-poly, made in code so nothing ships. Each is centred on its origin
/// and 1 across at its largest, so a particle's size is how large across
/// it is.
enum ParticleMesh {
  /// A box.
  cube,

  /// A rough lump: rubble, rock, concrete chips.
  chunk,

  /// A thin, sharp sliver: glass, splinters, shrapnel.
  shard,

  /// A spent cartridge's case: a capped tube along y.
  casing,

  /// A round ball: pebbles, droplets, pellets.
  ball;

  /// The mesh called [name], or null.
  static ParticleMesh? named(String name) {
    for (final m in values) {
      if (m.name == name) return m;
    }
    return null;
  }

  /// Its triangles, 1 across at its largest.
  Shape3DMesh build() => _fit(switch (this) {
    ParticleMesh.cube => _cube(),
    ParticleMesh.chunk => _lump(0.72, 0.38, 3),
    ParticleMesh.shard => _shard(),
    ParticleMesh.casing => _casing(),
    ParticleMesh.ball => _ball(),
  });

  static Shape3DMesh _cube() =>
      (MeshBuilder()..box(-0.5, -0.5, -0.5, 0.5, 0.5, 0.5)).build();

  /// An icosahedron's corners pushed in and out at random (the same every
  /// time, from [seed]) and squashed to [height]: faceted.
  static Shape3DMesh _lump(double height, double jitter, int seed) {
    final b = MeshBuilder();
    final rnd = math.Random(seed);
    final t = (1 + math.sqrt(5)) / 2;
    final corners = <(double, double, double)>[
      (-1, t, 0), (1, t, 0), (-1, -t, 0), (1, -t, 0), //
      (0, -1, t), (0, 1, t), (0, -1, -t), (0, 1, -t),
      (t, 0, -1), (t, 0, 1), (-t, 0, -1), (-t, 0, 1),
    ];
    for (final (x, y, z) in corners) {
      final l = math.sqrt(x * x + y * y + z * z);
      final r = (1 - jitter * rnd.nextDouble()) / l;
      // Outward normals: triangles wind to face out.
      b.vertex(x * r, y * r * height, z * r, x / l, y / l, z / l, 0, 0);
    }
    for (final (i, j, k) in _icosahedronFaces) {
      b.triangle(i, j, k);
    }
    return b.build().faceted();
  }

  static Shape3DMesh _shard() => _convex(
    const [
      // A long, thin, crooked wedge: a triangle across, two thick.
      (-0.18, -0.5, 0.045), (0.22, -0.42, 0.03), (0.04, 0.5, 0.0), //
      (-0.14, -0.5, -0.045), (0.2, -0.42, -0.04), (0.05, 0.5, -0.01),
    ],
    const [
      (0, 1, 2), (3, 5, 4), //
      (0, 1, 4), (0, 4, 3), (1, 2, 5), (1, 5, 4), (2, 0, 3), (2, 3, 5),
    ],
  );

  /// The convex solid of [points] and its [faces], each face wound to face
  /// away from the middle: faceted.
  static Shape3DMesh _convex(
    List<(double, double, double)> points,
    List<(int, int, int)> faces,
  ) {
    var cx = 0.0, cy = 0.0, cz = 0.0;
    for (final (x, y, z) in points) {
      cx += x / points.length;
      cy += y / points.length;
      cz += z / points.length;
    }
    final b = MeshBuilder();
    for (final (x, y, z) in points) {
      final dx = x - cx, dy = y - cy, dz = z - cz;
      final l = math.max(1e-9, math.sqrt(dx * dx + dy * dy + dz * dz));
      b.vertex(x, y, z, dx / l, dy / l, dz / l, 0, 0);
    }
    for (final (i, j, k) in faces) {
      b.triangle(i, j, k);
    }
    return b.build().faceted();
  }

  static Shape3DMesh _casing() {
    final b = MeshBuilder();
    const r = 0.13, h = 0.5, segments = 8;
    // Down the side, then a rim near the base (engine +Y is down).
    b
      ..lathe(
        [(r * 0.86, -h, 1, 0, 0), (r, -h + 0.12, 1, 0, 0), (r, h, 1, 0, 0)],
        segments,
        aroundLength: 1,
        profileLength: 1,
      )
      ..disc(r * 0.86, -h, segments, up: true)
      ..disc(r, h, segments, up: false);
    return b.build();
  }

  static Shape3DMesh _ball() {
    final b = MeshBuilder();
    const rings = 6, segments = 10;
    final profile = <(double, double, double, double, double)>[
      for (var i = 0; i <= rings; i++)
        (
          0.5 * math.sin(math.pi * i / rings),
          -0.5 * math.cos(math.pi * i / rings),
          math.sin(math.pi * i / rings),
          -math.cos(math.pi * i / rings),
          i / rings,
        ),
    ];
    b.lathe(profile, segments, aroundLength: 1, profileLength: 1);
    return b.build();
  }

  /// [mesh] moved to be centred on its origin and scaled to be 1 across at
  /// its largest.
  static Shape3DMesh _fit(Shape3DMesh mesh) {
    final box = mesh.bounds;
    final cx = (box.min.x + box.max.x) / 2,
        cy = (box.min.y + box.max.y) / 2,
        cz = (box.min.z + box.max.z) / 2;
    final largest = math.max(
      box.max.x - box.min.x,
      math.max(box.max.y - box.min.y, box.max.z - box.min.z),
    );
    final s = largest > 0 ? 1 / largest : 1.0;
    final p = mesh.positions;
    for (var i = 0; i < p.length; i += 3) {
      p[i] = (p[i] - cx) * s;
      p[i + 1] = (p[i + 1] - cy) * s;
      p[i + 2] = (p[i + 2] - cz) * s;
    }
    return mesh;
  }

  static const List<(int, int, int)> _icosahedronFaces = [
    (0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), //
    (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
    (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9),
    (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1),
  ];
}
