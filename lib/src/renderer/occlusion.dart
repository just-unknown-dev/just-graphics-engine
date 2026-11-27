import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';

import '../assets/model_data.dart';
import 'gpu_model.dart';

/// Hides what lies behind big blockers: each frame the renderer draws its
/// occluders into the culler's small depth image, then asks which of what
/// the frustum holds may still be seen. `Renderer3D.occlusion`; null: none.
///
/// Flutter GPU has no occlusion queries, so this is done on the CPU:
/// just_occlusion's `NativeOcclusionCuller` (a conservative rasterizer in
/// C) is the one an app installs.
abstract interface class OcclusionCuller {
  /// Pixels across its depth image.
  int get width;

  /// Pixels down its depth image.
  int get height;

  /// Starts a frame seen through [viewProjection] (the engine's clip space:
  /// x, y from -1 to 1, y down; depth 0 near to 1 far).
  void begin(Matrix4 viewProjection);

  /// Draws [mesh] placed by [world] into the image; [cullBack]: its back
  /// faces skipped (a closed shape). The triangles drawn.
  int draw(OccluderMesh mesh, Matrix4 world, {bool cullBack = true});

  /// Done drawing: the image made ready for tests.
  void finish();

  /// Tests [count] boxes ([boxes]: 6 floats each, min x, y, z then max, in
  /// the world): [out] 1 where it may be seen, 0 where it is hidden. How
  /// many are hidden.
  int testBoxes(Float32List boxes, int count, Uint8List out);

  /// Tests [count] spheres ([spheres]: x, y, z, radius each), as [testBoxes].
  int testSpheres(Float32List spheres, int count, Uint8List out);

  /// The image for a debug view: [width] × [height] bytes, 0 where nothing
  /// blocks, brighter for nearer blockers.
  void readDepth(Uint8List out, {bool conservative = true});

  /// Lets go of what it holds.
  void dispose();
}

/// An occluder's shape in its own space: positions and triangles. Made
/// once and drawn every frame it blocks; a culler keeps its own copy.
final class OccluderMesh {
  /// [positions] (x, y, z each) and [indices] (three a triangle) within
  /// [bounds].
  OccluderMesh(this.positions, this.indices, this.bounds);

  /// A box from [min] to [max]: twelve triangles, wound to face out.
  factory OccluderMesh.box(Vector3 min, Vector3 max) {
    final p = Float32List(24);
    for (var k = 0; k < 8; k++) {
      p
        ..[k * 3] = k & 1 == 0 ? min.x : max.x
        ..[k * 3 + 1] = k & 2 == 0 ? min.y : max.y
        ..[k * 3 + 2] = k & 4 == 0 ? min.z : max.z;
    }
    // each face's corners in a ring, and its outward axis
    const faces = [
      ([0, 2, 6, 4], 0, -1.0),
      ([1, 5, 7, 3], 0, 1.0),
      ([0, 4, 5, 1], 1, -1.0),
      ([2, 3, 7, 6], 1, 1.0),
      ([0, 1, 3, 2], 2, -1.0),
      ([4, 6, 7, 5], 2, 1.0),
    ];
    Vector3 corner(int k) => Vector3(p[k * 3], p[k * 3 + 1], p[k * 3 + 2]);
    final i = Uint32List(36);
    var o = 0;
    for (final (ring, axis, sign) in faces) {
      // wound so (b - a) × (c - a) faces out, as the engine's front faces
      final n = (corner(ring[1]) - corner(ring[0])).cross(corner(ring[2]) - corner(ring[0]));
      final out = (axis == 0 ? n.x : (axis == 1 ? n.y : n.z)) * sign;
      final f = out >= 0 ? ring : ring.reversed.toList();
      i
        ..[o++] = f[0]
        ..[o++] = f[1]
        ..[o++] = f[2]
        ..[o++] = f[0]
        ..[o++] = f[2]
        ..[o++] = f[3];
    }
    return OccluderMesh(p, i, Aabb3.minMax(Vector3.copy(min), Vector3.copy(max)));
  }

  /// Positions, x, y, z each.
  final Float32List positions;

  /// Three a triangle.
  final Uint32List indices;

  /// What it takes up.
  final Aabb3 bounds;

  /// Triangles.
  int get triangleCount => indices.length ~/ 3;

  static final Expando<List<OccluderMesh?>> _ofPrimitive = Expando('occluders');

  /// [primitive]'s own triangles at level of detail [level] (its CPU copy,
  /// `GpuPrimitive.data`), made once; null without one, or where the level
  /// drops it.
  static OccluderMesh? ofPrimitive(GpuPrimitive primitive, {int level = 0}) {
    final data = primitive.data;
    if (data == null) return null;
    final made = _ofPrimitive[primitive] ??= List<OccluderMesh?>.filled(data.lods.length + 1, null);
    final at = level.clamp(0, data.lods.length);
    final known = made[at];
    if (known != null) return known;
    final indices = at == 0 ? data.indices : data.lods[at - 1].indices;
    if (indices.isEmpty) return null;
    return made[at] = OccluderMesh(_positionsOf(data), indices, data.bounds);
  }

  static final Expando<Float32List> _positions = Expando('occluder positions');

  /// [data]'s vertex positions alone, made once.
  static Float32List _positionsOf(PrimitiveData data) => _positions[data] ??= () {
    final n = data.vertexCount;
    final out = Float32List(n * 3);
    for (var v = 0; v < n; v++) {
      out
        ..[v * 3] = data.vertices[v * kVertexFloats]
        ..[v * 3 + 1] = data.vertices[v * kVertexFloats + 1]
        ..[v * 3 + 2] = data.vertices[v * kVertexFloats + 2];
    }
    return out;
  }();
}

/// How occlusion culling picks its occluders and what it hides:
/// `Renderer3D.occlusionSettings`.
final class OcclusionSettings3D {
  /// Whether it runs (with a culler installed: `Renderer3D.occlusion`).
  bool enabled = true;

  /// An occluder blocks only once it is at least this big on screen (its
  /// bounding sphere's diameter as a share of the view's height).
  double minOccluderSize = 0.08;

  /// The most occluders drawn a frame, biggest on screen first.
  int maxOccluders = 64;

  /// The most occluder triangles drawn a frame.
  int maxOccluderTriangles = 6000;

  /// What is hidden is drawn tinted instead (see `Renderer3D.lodDebugMaterials`'
  /// last), to see what the culling takes out.
  bool showHidden = false;
}
