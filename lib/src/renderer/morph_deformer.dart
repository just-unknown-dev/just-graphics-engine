import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';

import '../assets/model_data.dart';
import '../assets/vertex_packing.dart';
import '../gpu/gpu_device.dart';
import 'gpu_model.dart';

/// [primitive]'s vertices with its morph targets at [weights] (target `t`'s
/// weight at `weights[offset + t]`): each position, and normal, moved by
/// its targets' offsets times their weights, the normals made unit again
/// — into [out] (as long as the primitive's vertices). The moved
/// positions' bounds go into [bounds].
///
/// Only the vertices a target moves are touched ([MorphTargetData]'s
/// non-zero offsets), so a face's few dozen moving vertices cost what
/// they are, not the whole head.
void morphVertices(
  PrimitiveData primitive,
  Float32List weights,
  int offset,
  Float32List out,
  Aabb3 bounds,
) {
  out.setAll(0, primitive.vertices);
  final count = primitive.vertexCount;
  final turned = _turned(primitive);
  var normalsMoved = false;
  for (var t = 0; t < primitive.targets.length; t++) {
    final i = offset + t;
    final w = i < weights.length ? weights[i] : 0.0;
    if (w == 0) continue;
    final target = primitive.targets[t];
    final moved = _movedBy(target);
    final p = target.positions, n = target.normals;
    for (final v in moved) {
      final o = v * kVertexFloats;
      if (p != null) {
        out[o] += p[v * 3] * w;
        out[o + 1] += p[v * 3 + 1] * w;
        out[o + 2] += p[v * 3 + 2] * w;
      }
      if (n != null) {
        out[o + 3] += n[v * 3] * w;
        out[o + 4] += n[v * 3 + 1] * w;
        out[o + 5] += n[v * 3 + 2] * w;
        turned[v] = 1;
        normalsMoved = true;
      }
    }
  }
  if (normalsMoved) {
    for (var v = 0; v < count; v++) {
      if (turned[v] == 0) continue;
      turned[v] = 0;
      final o = v * kVertexFloats;
      final l = math.sqrt(
        out[o + 3] * out[o + 3] +
            out[o + 4] * out[o + 4] +
            out[o + 5] * out[o + 5],
      );
      if (l > 1e-12) {
        out[o + 3] /= l;
        out[o + 4] /= l;
        out[o + 5] /= l;
      }
    }
  }
  bounds.setValues(
    double.infinity,
    double.infinity,
    double.infinity,
    -double.infinity,
    -double.infinity,
    -double.infinity,
  );
  for (var v = 0; v < count; v++) {
    final o = v * kVertexFloats;
    bounds.addXYZ(out[o], out[o + 1], out[o + 2]);
  }
}

/// The vertices [target] moves (or turns the normal of), worked out once.
final Expando<Int32List> _moved = Expando('morphMoved');

Int32List _movedBy(MorphTargetData target) => _moved[target] ??= () {
  final p = target.positions, n = target.normals;
  final count = math.max(p?.length ?? 0, n?.length ?? 0) ~/ 3;
  final out = <int>[];
  for (var v = 0; v < count; v++) {
    bool nonZero(Float32List? d) =>
        d != null &&
        v * 3 + 2 < d.length &&
        (d[v * 3] != 0 || d[v * 3 + 1] != 0 || d[v * 3 + 2] != 0);
    if (nonZero(p) || nonZero(n)) out.add(v);
  }
  return Int32List.fromList(out);
}();

/// One flag per vertex of [primitive]: whose normals a pass turned.
final Expando<Uint8List> _turnedFlags = Expando('morphTurned');

Uint8List _turned(PrimitiveData primitive) =>
    _turnedFlags[primitive] ??= Uint8List(primitive.vertexCount);

/// One placed copy of a primitive with morph targets: the vertices its
/// weights give, on the GPU.
///
/// [update] hands back what to draw — the primitive itself when every
/// weight is 0, else a morphed copy — working the vertices out and
/// writing them only when the weights change. Writes go round [ring]
/// buffers, so a frame still being drawn keeps the one it was given.
/// Skinning stays on the GPU: only the shape in the bind pose changes.
final class MorphedPrimitive {
  /// A copy of [base] (the upload of [data]) morphed on [device].
  MorphedPrimitive(this.device, this.data, this.base);

  /// How many vertex buffers it writes round.
  static const int ring = 3;

  /// Where its buffers are made.
  final GpuDevice device;

  /// The primitive's vertices and targets.
  final PrimitiveData data;

  /// The primitive as uploaded.
  final GpuPrimitive base;

  final List<GpuPrimitive?> _drawn = List.filled(ring, null);
  int _next = 0;
  GpuPrimitive? _current;
  Float32List? _vertices, _packed;
  Float32List? _last;

  /// How many times the vertices were worked out and written, for tests.
  int writes = 0;

  /// What to draw for the weights at [offset] in [weights] ([count] of
  /// them).
  GpuPrimitive update(Float32List weights, int offset, int count) {
    final last = _last ??= Float32List(count)..fillRange(0, count, -1);
    var changed = false, any = false;
    for (var i = 0; i < count; i++) {
      final w = offset + i < weights.length ? weights[offset + i] : 0.0;
      if (w != 0) any = true;
      if (w != last[i]) {
        changed = true;
        last[i] = w;
      }
    }
    if (!any) return _current = base;
    if (!changed && _current != null) return _current!;
    final vertices = _vertices ??= Float32List(data.vertices.length);
    final packed = _packed ??= Float32List(vertices.length ~/ 2);
    final slot = _next;
    _next = (_next + 1) % ring;
    final drawn = _drawn[slot] ??= base.withVertices(
      device.createHostBuffer(packed.lengthInBytes),
      Aabb3(),
    );
    morphVertices(data, weights, offset, vertices, drawn.bounds);
    drawn.vertices.write(VertexPacking.vertices(vertices, into: packed));
    writes++;
    return _current = drawn;
  }
}
