import 'dart:math' as math;
import 'dart:typed_data';

import 'model_data.dart';
import 'pose.dart';

/// A glTF animation, ready to sample: [sample] writes the nodes it moves at
/// any time into a [Pose].
final class AnimationClip {
  /// A clip playing [data].
  AnimationClip(this.data)
    : _lastKey = List.filled(data.samplers.length, 0),
      _value = Float64List(
        data.samplers.fold(4, (w, s) => s.width > w ? s.width : w),
      );

  /// What it plays.
  final AnimationData data;

  // The key each sampler found last time: playback moves forward a little
  // each frame, so the search usually starts in the right place.
  final List<int> _lastKey;

  /// Its name.
  String get name => data.name;

  /// Its length in seconds.
  double get duration => data.duration;

  /// Writes every channel's value at [time] (seconds, clamped to the keys)
  /// into [pose]. Nodes the clip doesn't move are left as they are, and so
  /// is a channel whose sampler has no keys. Morph target weights go to
  /// [Pose.weights] where the pose has the node's (see [Pose.setRest]).
  void sample(double time, Pose pose) {
    final value = _value;
    for (final channel in data.channels) {
      if (channel.node >= pose.nodeCount) continue;
      final sampler = data.samplers[channel.sampler];
      final rotation = channel.path == AnimationPath.rotation;
      if (!_sampleInto(channel.sampler, sampler, time, value, rotation)) {
        continue;
      }
      final n = channel.node;
      switch (channel.path) {
        case AnimationPath.translation:
          pose.translations[n * 3] = value[0];
          pose.translations[n * 3 + 1] = value[1];
          pose.translations[n * 3 + 2] = value[2];
        case AnimationPath.rotation:
          pose.rotations[n * 4] = value[0];
          pose.rotations[n * 4 + 1] = value[1];
          pose.rotations[n * 4 + 2] = value[2];
          pose.rotations[n * 4 + 3] = value[3];
        case AnimationPath.scale:
          pose.scales[n * 3] = value[0];
          pose.scales[n * 3 + 1] = value[1];
          pose.scales[n * 3 + 2] = value[2];
        case AnimationPath.weights:
          final offsets = pose.morphOffsets;
          if (n >= offsets.length || offsets[n] < 0) continue;
          final at = offsets[n];
          final count = math.min(pose.morphCounts[n], sampler.width);
          for (var c = 0; c < count; c++) {
            pose.weights[at + c] = value[c];
          }
      }
    }
  }

  // One channel's value, reused for every channel: as wide as the widest
  // sampler (a face's many weights).
  final Float64List _value;

  /// The value of [sampler] (index [index]) at [time] into [out]; false,
  /// writing nothing, when it has no keys.
  bool _sampleInto(
    int index,
    AnimationSamplerData sampler,
    double time,
    Float64List out,
    bool rotation,
  ) {
    final input = sampler.input;
    final w = sampler.width;
    final cubic = sampler.interpolation == AnimationInterpolation.cubicSpline;
    // Where key k's value starts: cubic keys hold in-tangent, value, out-tangent.
    int valueAt(int k) => cubic ? (k * 3 + 1) * w : k * w;
    final keys = input.length;
    if (keys == 0) return false;
    if (keys == 1 || time <= input[0]) {
      _copy(sampler.output, valueAt(0), w, out);
      if (rotation) _normalizeRotation(w, out);
      return true;
    }
    if (time >= input[keys - 1]) {
      _copy(sampler.output, valueAt(keys - 1), w, out);
      if (rotation) _normalizeRotation(w, out);
      return true;
    }
    final k = _findKey(index, input, time);
    final t0 = input[k], t1 = input[k + 1];
    final span = t1 - t0;
    final u = span > 0 ? (time - t0) / span : 0.0;
    final output = sampler.output;
    switch (sampler.interpolation) {
      case AnimationInterpolation.step:
        _copy(output, valueAt(k), w, out);
      case AnimationInterpolation.linear:
        final a = valueAt(k), b = valueAt(k + 1);
        if (rotation && w == 4) {
          _slerp(output, a, b, u, out);
        } else {
          for (var c = 0; c < w; c++) {
            out[c] = output[a + c] + (output[b + c] - output[a + c]) * u;
          }
        }
      case AnimationInterpolation.cubicSpline:
        // glTF: p(u) = (2u³−3u²+1)v₀ + (u³−2u²+u)·Δt·b₀ + (−2u³+3u²)v₁ + (u³−u²)·Δt·a₁.
        final u2 = u * u, u3 = u2 * u;
        final h00 = 2 * u3 - 3 * u2 + 1;
        final h10 = u3 - 2 * u2 + u;
        final h01 = -2 * u3 + 3 * u2;
        final h11 = u3 - u2;
        final v0 = valueAt(k), v1 = valueAt(k + 1);
        final outTangent0 = v0 + w; // b₀ follows v₀
        final inTangent1 = (k + 1) * 3 * w; // a₁ starts key k+1
        for (var c = 0; c < w; c++) {
          out[c] =
              h00 * output[v0 + c] +
              h10 * span * output[outTangent0 + c] +
              h01 * output[v1 + c] +
              h11 * span * output[inTangent1 + c];
        }
    }
    if (rotation) _normalizeRotation(w, out);
    return true;
  }

  /// The key k with `input[k] <= time < input[k + 1]`.
  int _findKey(int index, Float32List input, double time) {
    var k = _lastKey[index];
    if (k < input.length - 1 && input[k] <= time && time < input[k + 1]) {
      return k;
    }
    if (k + 2 < input.length && input[k + 1] <= time && time < input[k + 2]) {
      return _lastKey[index] = k + 1;
    }
    var lo = 0, hi = input.length - 2;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (input[mid] <= time) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return _lastKey[index] = lo;
  }

  static void _copy(Float32List from, int at, int w, Float64List out) {
    for (var c = 0; c < w; c++) {
      out[c] = from[at + c];
    }
  }

  static void _normalizeRotation(int w, Float64List q) {
    if (w != 4) return;
    final length = math.sqrt(
      q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3],
    );
    if (length < 1e-12) {
      q[0] = q[1] = q[2] = 0;
      q[3] = 1;
      return;
    }
    for (var c = 0; c < 4; c++) {
      q[c] /= length;
    }
  }

  /// Spherical interpolation from the quaternion at [a] to the one at [b].
  static void _slerp(Float32List v, int a, int b, double t, Float64List out) {
    final ax = v[a], ay = v[a + 1], az = v[a + 2], aw = v[a + 3];
    var bx = v[b], by = v[b + 1], bz = v[b + 2], bw = v[b + 3];
    var cos = ax * bx + ay * by + az * bz + aw * bw;
    if (cos < 0) {
      cos = -cos;
      bx = -bx;
      by = -by;
      bz = -bz;
      bw = -bw;
    }
    double s0, s1;
    if (cos > 0.9995) {
      // Nearly the same: a straight line is exact enough (normalised after).
      s0 = 1 - t;
      s1 = t;
    } else {
      final angle = math.acos(cos);
      final sin = math.sin(angle);
      s0 = math.sin((1 - t) * angle) / sin;
      s1 = math.sin(t * angle) / sin;
    }
    out[0] = ax * s0 + bx * s1;
    out[1] = ay * s0 + by * s1;
    out[2] = az * s0 + bz * s1;
    out[3] = aw * s0 + bw * s1;
  }
}
