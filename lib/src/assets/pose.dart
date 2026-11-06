import 'dart:math' as math;
import 'dart:typed_data';

import 'model_data.dart';

/// Every node's translation, rotation and scale: what an animation moves.
///
/// Flat arrays indexed by node: three floats per translation and scale, four
/// per rotation (x, y, z, w). In the model's own axes (glTF: +Y up).
final class Pose {
  /// A pose of [nodeCount] nodes, all at the origin, unrotated, unscaled.
  Pose(this.nodeCount)
    : translations = Float32List(nodeCount * 3),
      rotations = Float32List(nodeCount * 4),
      scales = Float32List(nodeCount * 3) {
    for (var n = 0; n < nodeCount; n++) {
      rotations[n * 4 + 3] = 1;
      scales[n * 3] = 1;
      scales[n * 3 + 1] = 1;
      scales[n * 3 + 2] = 1;
    }
  }

  /// [model]'s rest pose: each node as the file placed it.
  factory Pose.rest(ModelData model) =>
      Pose(model.nodes.length)..setRest(model);

  /// How many nodes.
  final int nodeCount;

  /// x, y, z per node.
  final Float32List translations;

  /// x, y, z, w per node.
  final Float32List rotations;

  /// x, y, z per node.
  final Float32List scales;

  /// Every node back to [model]'s rest pose. A node the file gave as a
  /// matrix keeps identity values here (it is never animated).
  void setRest(ModelData model) {
    for (var n = 0; n < nodeCount && n < model.nodes.length; n++) {
      final node = model.nodes[n];
      final t = node.translation, r = node.rotation, s = node.scale;
      translations[n * 3] = t?.x ?? 0;
      translations[n * 3 + 1] = t?.y ?? 0;
      translations[n * 3 + 2] = t?.z ?? 0;
      rotations[n * 4] = r?.x ?? 0;
      rotations[n * 4 + 1] = r?.y ?? 0;
      rotations[n * 4 + 2] = r?.z ?? 0;
      rotations[n * 4 + 3] = r?.w ?? 1;
      scales[n * 3] = s?.x ?? 1;
      scales[n * 3 + 1] = s?.y ?? 1;
      scales[n * 3 + 2] = s?.z ?? 1;
    }
  }

  /// Copies [other].
  void setFrom(Pose other) {
    translations.setAll(0, other.translations);
    rotations.setAll(0, other.rotations);
    scales.setAll(0, other.scales);
  }

  /// This pose blended from [a] towards [b] by [t] (0 = [a], 1 = [b]):
  /// translations and scales linearly, rotations along the shorter way.
  void blend(Pose a, Pose b, double t) {
    final u = 1 - t;
    for (var i = 0; i < translations.length; i++) {
      translations[i] = a.translations[i] * u + b.translations[i] * t;
      scales[i] = a.scales[i] * u + b.scales[i] * t;
    }
    for (var n = 0; n < nodeCount; n++) {
      final o = n * 4;
      final ra = a.rotations, rb = b.rotations;
      final dot =
          ra[o] * rb[o] +
          ra[o + 1] * rb[o + 1] +
          ra[o + 2] * rb[o + 2] +
          ra[o + 3] * rb[o + 3];
      final sign = dot < 0 ? -1.0 : 1.0;
      var x = ra[o] * u + rb[o] * t * sign;
      var y = ra[o + 1] * u + rb[o + 1] * t * sign;
      var z = ra[o + 2] * u + rb[o + 2] * t * sign;
      var w = ra[o + 3] * u + rb[o + 3] * t * sign;
      final length = math.sqrt(x * x + y * y + z * z + w * w);
      if (length > 1e-12) {
        x /= length;
        y /= length;
        z /= length;
        w /= length;
      }
      rotations[o] = x;
      rotations[o + 1] = y;
      rotations[o + 2] = z;
      rotations[o + 3] = w;
    }
  }
}
