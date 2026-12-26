import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import '../assets/model_data.dart';
import '../assets/pose.dart';
import '../assets/skeleton_topology.dart';

/// Floats per joint in a palette: the top three rows of its 4x4 matrix.
const int kPaletteFloats = 12;

/// The most joints the uniform-array fallback holds per draw.
const int kMaxUniformJoints = 64;

/// How joint matrices reach the vertex shader.
enum SkinningMode {
  /// Every palette of the frame in one `rgba32f` texture, read with
  /// `texelFetch`: skinned meshes stay instanced. Needs
  /// `GpuCaps.floatTextures`.
  texture,

  /// One palette per draw in a uniform block (at most [kMaxUniformJoints]
  /// joints): the fallback, one draw per skinned instance.
  uniforms,
}

/// A model's node tree flattened parents first ([topology]), for turning a
/// [Pose] into node matrices and those into the joint palettes of its
/// skins.
final class Skeleton {
  /// The skeleton of [model].
  Skeleton(this.model)
    : nodeCount = model.nodes.length,
      topology = SkeletonTopology.of(model) {
    for (var s = 0; s < model.skins.length; s++) {
      _reach.add(_reachOf(model.skins[s]));
    }
  }

  /// The model.
  final ModelData model;

  /// How many nodes.
  final int nodeCount;

  /// Its node tree as arrays: parents, a parents-first order, names.
  final SkeletonTopology topology;

  final List<Float32List> _reach = [];

  /// Model-space matrices of every node in [pose], column-major, 16 floats
  /// each, into [out] (`nodeCount * 16` long). A node the file gave as a
  /// matrix uses that matrix. See [SkeletonTopology.evaluate].
  void evaluate(Pose pose, Float32List out) => topology.evaluate(pose, out);

  /// [evaluate] for [node] and every node below it only. See
  /// [SkeletonTopology.evaluateSubtree].
  void evaluateSubtree(Pose pose, Float32List out, int node) =>
      topology.evaluateSubtree(pose, out, node);

  /// The palette of skin [skin] for [nodeMatrices] (from [evaluate]): per
  /// joint, the top three rows of `jointMatrix · inverseBind`
  /// ([kPaletteFloats] floats), into [out] from [offset].
  void palette(
    int skin,
    Float32List nodeMatrices,
    Float32List out, [
    int offset = 0,
  ]) {
    final data = model.skins[skin];
    final ibm = data.inverseBindMatrices;
    for (var j = 0; j < data.joints.length; j++) {
      final n = data.joints[j] * 16;
      final b = j * 16;
      final o = offset + j * kPaletteFloats;
      // Row r of (N · B): sum over k of N[k*4 + r] * B[c*4 + k], for column c.
      for (var r = 0; r < 3; r++) {
        for (var c = 0; c < 4; c++) {
          out[o + r * 4 + c] =
              nodeMatrices[n + r] * ibm[b + c * 4] +
              nodeMatrices[n + 4 + r] * ibm[b + c * 4 + 1] +
              nodeMatrices[n + 8 + r] * ibm[b + c * 4 + 2] +
              nodeMatrices[n + 12 + r] * ibm[b + c * 4 + 3];
        }
      }
    }
  }

  /// Bounds, in model space, of everything skin [skin] can draw in the pose
  /// of [nodeMatrices]: its joints' positions, grown by the furthest any
  /// vertex sits from its joint.
  void boundsInto(int skin, Float32List nodeMatrices, Aabb3 out) {
    final joints = model.skins[skin].joints;
    final reach = _reach[skin];
    out.setEmpty();
    for (var j = 0; j < joints.length; j++) {
      final o = joints[j] * 16;
      final x = nodeMatrices[o + 12],
          y = nodeMatrices[o + 13],
          z = nodeMatrices[o + 14];
      final r = reach[j];
      out
        ..addXYZ(x - r, y - r, z - r)
        ..addXYZ(x + r, y + r, z + r);
    }
  }

  /// Per joint of [skin], the furthest a vertex it moves sits from it in
  /// the bind pose (0 for a joint no vertex follows).
  Float32List _reachOf(SkinData skin) {
    final count = skin.joints.length;
    final reach = Float32List(count);
    // Each joint's bind-pose position: the translation of inverse(IBM).
    final positions = Float32List(count * 3);
    final m = Matrix4.zero(), inverse = Matrix4.zero();
    for (var j = 0; j < count; j++) {
      for (var i = 0; i < 16; i++) {
        m.storage[i] = skin.inverseBindMatrices[j * 16 + i];
      }
      inverse.copyInverse(m);
      positions[j * 3] = inverse.storage[12];
      positions[j * 3 + 1] = inverse.storage[13];
      positions[j * 3 + 2] = inverse.storage[14];
    }
    final skinIndex = model.skins.indexOf(skin);
    for (final node in model.nodes) {
      if (node.skin != skinIndex || node.mesh == null) continue;
      for (final p in model.meshes[node.mesh!].primitives) {
        final data = p.skin;
        if (data == null) continue;
        for (var v = 0; v < p.vertexCount; v++) {
          final px = p.vertices[v * kVertexFloats];
          final py = p.vertices[v * kVertexFloats + 1];
          final pz = p.vertices[v * kVertexFloats + 2];
          for (var i = 0; i < 4; i++) {
            if (data[v * kSkinFloats + 4 + i] <= 0) continue;
            final j = data[v * kSkinFloats + i].toInt();
            if (j < 0 || j >= count) continue;
            final dx = px - positions[j * 3],
                dy = py - positions[j * 3 + 1],
                dz = pz - positions[j * 3 + 2];
            final d = math.sqrt(dx * dx + dy * dy + dz * dz);
            if (d > reach[j]) reach[j] = d;
          }
        }
      }
    }
    return reach;
  }
}

/// One posed skin, ready to draw: [rows] holds its joint palette
/// ([kPaletteFloats] floats per joint), refreshed by its owner each frame.
final class SkinPalette {
  /// A palette of [jointCount] joints, all at the identity.
  SkinPalette(this.jointCount)
    : rows = Float32List(jointCount * kPaletteFloats) {
    for (var j = 0; j < jointCount; j++) {
      rows[j * kPaletteFloats] = 1;
      rows[j * kPaletteFloats + 5] = 1;
      rows[j * kPaletteFloats + 10] = 1;
    }
  }

  /// Joints.
  final int jointCount;

  /// Joint rows.
  final Float32List rows;

  int _frame = -10;
  Float32List? _now, _before;

  /// The rows of the frame before, once [noteMotion] has been called for
  /// two in a row; [rows] until then.
  @internal
  Float32List get rowsBefore => _before ?? rows;

  /// Takes down the pose of frame [frame] (counted one by one).
  @internal
  void noteMotion(int frame) {
    if (frame == _frame) return;
    final follows = frame == _frame + 1;
    _frame = frame;
    final last = _now, spare = _before;
    final now = spare ?? Float32List(rows.length);
    now.setAll(0, rows);
    _now = now;
    _before = last != null && follows ? last : Float32List.fromList(rows);
  }
}
