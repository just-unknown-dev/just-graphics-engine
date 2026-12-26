import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import 'batch_lod.dart';
import 'gpu_model.dart';

/// Floats per instance in a batch's buffer: a model matrix, then a normal
/// matrix (three columns of four) — what every lit and shadow draw reads.
const int kBatchInstanceFloats = 28;

/// Many copies of one primitive in one material, drawn in one call: grass,
/// rocks, tiles, a fence's posts. Unlike [MeshInstance]s, which the
/// renderer culls and packs one by one each frame, a batch is culled as a
/// whole by its [bounds] and keeps its instances on the GPU between frames,
/// uploaded again only when they change ([setInstances]).
///
/// Opaque and alpha-masked materials only: a batch is never sorted back to
/// front. Its instances are all mirrored ([mirrored]) or none are.
final class InstanceBatch {
  /// [primitive] in [material], with no instances yet.
  InstanceBatch(this.primitive, this.material);

  /// What each instance draws.
  GpuPrimitive primitive;

  /// How each instance looks.
  GpuMaterial material;

  /// Drawn at all.
  bool visible = true;

  /// Casts shadows.
  bool castShadows = true;

  /// Whether its instances are written anew every frame (mesh particles):
  /// then they are copied into the frame's own memory each frame they are
  /// drawn, rather than into a GPU buffer of the batch's own each time they
  /// change.
  bool streamed = false;

  /// Not drawn when its bounds are further than this from the camera, in
  /// metres: small things far away (the grass of the next field).
  double maxDistance = double.infinity;

  /// Beyond this many metres fewer of its instances are drawn, the first
  /// ones, down to none at [maxDistance]: grass thins out rather than
  /// ending. Give them in no order. Without a [lod].
  double thinFrom = double.infinity;

  /// How many of its instances are drawn [distance] metres off.
  int countAt(double distance) {
    if (distance <= thinFrom) return _count;
    final way = maxDistance - thinFrom;
    if (!way.isFinite || way <= 0) return _count;
    return (_count * (1 - (distance - thinFrom) / way)).round().clamp(0, _count);
  }

  /// Each instance at its own level of detail (and fading out before
  /// [maxDistance]); null: all at the primitive's own, popping out at
  /// [maxDistance]. Set before [setInstances].
  BatchLod? lod;

  /// How far its instances lean in the wind, as [MeshInstance.sway].
  double get sway => _sway;
  set sway(double value) {
    if (value == _sway) return;
    _sway = value;
    _writeSway();
    _revision++;
  }

  double _sway = 0;

  void _writeSway() {
    for (var i = 0; i < _count; i++) {
      _data[i * kBatchInstanceFloats + 3] = _sway;
    }
  }

  /// What one instance takes up, in its own space; null: [primitive]'s
  /// bounds. An impostor's batch (whose primitive is not what it draws)
  /// gives its model's.
  Aabb3? localBounds;

  /// Every instance's bounds together, in the world.
  final Aabb3 bounds = Aabb3();

  /// Which spatial index it is in (the renderer's), or null.
  @internal
  Object? indexOwner;

  /// Its proxy in that index.
  @internal
  int indexProxy = -1;

  /// The bounds revision it was placed in the index at.
  @internal
  int indexRevision = -1;

  /// The frame its scene's index last found it in the scene.
  @internal
  int indexStamp = -1;

  Float32List _data = Float32List(0);
  int _count = 0;
  int _revision = 0;
  bool _mirrored = false;

  // With a [lod]: each instance's bounding sphere in the world (x, y, z,
  // radius), and the smallest and largest radius.
  Float32List _spheres = Float32List(0);
  double _minRadius = 0, _maxRadius = 0;

  /// Each instance's bounding sphere in the world, four floats each (x, y,
  /// z, radius), with a [lod].
  @internal
  Float32List get spheres => _spheres;

  /// The smallest and the largest instance's sphere, with a [lod].
  @internal
  (double, double) get radiusRange => (_minRadius, _maxRadius);

  /// Instances held.
  int get count => _count;

  /// Bumped by every [setInstances]: the renderer uploads again when it
  /// differs from what it last uploaded.
  int get revision => _revision;

  /// The instances' data, [kBatchInstanceFloats] floats each.
  Float32List get data =>
      Float32List.sublistView(_data, 0, _count * kBatchInstanceFloats);

  /// Whether its instances are mirrored (scaled by a negative amount along
  /// one axis, or three): their triangles wind the other way, so the
  /// renderer turns which faces it culls. A batch must not mix mirrored and
  /// unmirrored instances; mixed, it follows its first.
  bool get mirrored => _mirrored;

  final Aabb3 _one = Aabb3();

  /// Makes room for [instances] instances, keeping those written, and gives
  /// the buffer they are written into ([kBatchInstanceFloats] floats each,
  /// with [writeInstance]): for instances written in place every frame,
  /// with nothing allocated once it is large enough. [setWritten] says how
  /// many were.
  Float32List reserve(int instances) {
    final need = instances * kBatchInstanceFloats;
    if (_data.length < need) {
      var length = _data.isEmpty ? 64 * kBatchInstanceFloats : _data.length;
      while (length < need) {
        length *= 2;
      }
      _data = Float32List(length)..setAll(0, _data);
    }
    return _data;
  }

  /// Says [count] instances were written into [reserve]'s buffer; [bounds]
  /// must already hold them all; [mirrored] says whether they are mirrored
  /// (see the [mirrored] getter).
  void setWritten(int count, {bool mirrored = false}) {
    _count = count;
    _mirrored = mirrored;
    _revision++;
  }

  /// Replaces the instances with one at each of [worlds] (world from
  /// local), and their [bounds] with what [primitive]'s bounds become there.
  void setInstances(List<Matrix4> worlds) {
    final need = worlds.length * kBatchInstanceFloats;
    if (_data.length < need) _data = Float32List(need);
    bounds.setEmpty();
    for (var i = 0; i < worlds.length; i++) {
      writeInstance(_data, i * kBatchInstanceFloats, worlds[i]);
      (localBounds ?? primitive.bounds).transformInto(worlds[i], _one);
      bounds.addBox(_one);
    }
    _count = worlds.length;
    _mirrored = worlds.isNotEmpty && isMirrored(worlds.first);
    if (_sway != 0) _writeSway();
    _revision++;
    final lod = this.lod;
    if (lod != null) _placeSpheres(worlds, lod);
  }

  void _placeSpheres(List<Matrix4> worlds, BatchLod lod) {
    if (_spheres.length < worlds.length * 4) {
      _spheres = Float32List(worlds.length * 4);
    }
    _minRadius = double.infinity;
    _maxRadius = 0;
    final c = lod.centre;
    for (var i = 0; i < worlds.length; i++) {
      final s = worlds[i].storage;
      final x = s[0] * c.x + s[4] * c.y + s[8] * c.z + s[12];
      final y = s[1] * c.x + s[5] * c.y + s[9] * c.z + s[13];
      final z = s[2] * c.x + s[6] * c.y + s[10] * c.z + s[14];
      // the sphere grows with the largest of the instance's scales
      final sx = s[0] * s[0] + s[1] * s[1] + s[2] * s[2];
      final sy = s[4] * s[4] + s[5] * s[5] + s[6] * s[6];
      final sz = s[8] * s[8] + s[9] * s[9] + s[10] * s[10];
      final r = lod.radius * math.sqrt(math.max(sx, math.max(sy, sz)));
      _spheres
        ..[i * 4] = x
        ..[i * 4 + 1] = y
        ..[i * 4 + 2] = z
        ..[i * 4 + 3] = r;
      if (r < _minRadius) _minRadius = r;
      if (r > _maxRadius) _maxRadius = r;
    }
    if (worlds.isEmpty) _minRadius = 0;
  }

  /// Whether [m] mirrors what it places: the determinant of its upper 3×3
  /// is negative.
  static bool isMirrored(Matrix4 m) {
    final s = m.storage;
    final det =
        s[0] * (s[5] * s[10] - s[6] * s[9]) -
        s[4] * (s[1] * s[10] - s[2] * s[9]) +
        s[8] * (s[1] * s[6] - s[2] * s[5]);
    return det < 0;
  }

  /// Writes [m] and its normal matrix (the inverse transpose of its upper
  /// 3×3) into [out] at [o]: one instance's [kBatchInstanceFloats] floats.
  static void writeInstance(Float32List out, int o, Matrix4 m) {
    final s = m.storage;
    for (var k = 0; k < 16; k++) {
      out[o + k] = s[k];
    }
    final a = s[0], b = s[1], c = s[2];
    final d = s[4], e = s[5], f = s[6];
    final g = s[8], h = s[9], k = s[10];
    final c00 = e * k - f * h, c01 = -(d * k - f * g), c02 = d * h - e * g;
    final c10 = -(b * k - c * h), c11 = a * k - c * g, c12 = -(a * h - b * g);
    final c20 = b * f - c * e, c21 = -(a * f - c * d), c22 = a * e - b * d;
    final det = a * c00 + b * c01 + c * c02;
    final inv = det.abs() < 1e-20 ? 0.0 : 1.0 / det;
    out[o + 16] = c00 * inv;
    out[o + 17] = c01 * inv;
    out[o + 18] = c02 * inv;
    out[o + 19] = 0;
    out[o + 20] = c10 * inv;
    out[o + 21] = c11 * inv;
    out[o + 22] = c12 * inv;
    out[o + 23] = 0;
    out[o + 24] = c20 * inv;
    out[o + 25] = c21 * inv;
    out[o + 26] = c22 * inv;
    out[o + 27] = 0;
  }
}
