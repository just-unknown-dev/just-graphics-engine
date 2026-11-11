import 'dart:typed_data';

import 'model_data.dart';
import 'pose.dart';

/// A model's node tree as flat arrays: each node's parent, an order that
/// visits parents first, depths, children and names — what posing, bone
/// masks, IK and retargeting walk.
///
/// One per [ModelData] ([SkeletonTopology.of]), built on first use and
/// shared by every copy of the model.
final class SkeletonTopology {
  /// [model]'s topology, built once and kept for as long as [model] is.
  factory SkeletonTopology.of(ModelData model) =>
      _cache[model] ??= SkeletonTopology._(model);

  SkeletonTopology._(this.model)
    : nodeCount = model.nodes.length,
      parents = Int32List(model.nodes.length)
        ..fillRange(0, model.nodes.length, -1),
      depths = Int32List(model.nodes.length),
      order = Int32List(model.nodes.length),
      orderIndex = Int32List(model.nodes.length),
      subtreeSizes = Int32List(model.nodes.length),
      isJoint = Uint8List(model.nodes.length) {
    final seen = List<bool>.filled(nodeCount, false);
    var next = 0;
    void walk(int node, int parent) {
      if (node < 0 || node >= nodeCount || seen[node]) return;
      seen[node] = true;
      parents[node] = parent;
      depths[node] = parent < 0 ? 0 : depths[parent] + 1;
      orderIndex[node] = next;
      order[next++] = node;
      for (final child in model.nodes[node].children) {
        walk(child, node);
      }
      subtreeSizes[node] = next - orderIndex[node];
    }

    for (final root in model.roots) {
      walk(root, -1);
    }
    // Nodes outside the shown scene too (a joint may be left out of it by a
    // careless exporter).
    for (var n = 0; n < nodeCount; n++) {
      if (!seen[n]) walk(n, -1);
    }

    // Children as one array, by the parent each node was walked from.
    final counts = Int32List(nodeCount + 1);
    for (var n = 0; n < nodeCount; n++) {
      final p = parents[n];
      if (p >= 0) counts[p + 1]++;
    }
    for (var n = 0; n < nodeCount; n++) {
      counts[n + 1] += counts[n];
    }
    _childStart = counts;
    _children = Int32List(counts[nodeCount]);
    final fill = Int32List(nodeCount);
    for (final n in order) {
      final p = parents[n];
      if (p >= 0) _children[counts[p] + fill[p]++] = n;
    }

    for (var n = 0; n < nodeCount; n++) {
      final name = model.nodes[n].name;
      if (name != null) _byName.putIfAbsent(name, () => n);
    }
    for (final skin in model.skins) {
      for (final j in skin.joints) {
        if (j >= 0 && j < nodeCount) isJoint[j] = 1;
      }
    }
  }

  static final Expando<SkeletonTopology> _cache = Expando('SkeletonTopology');

  /// The model.
  final ModelData model;

  /// How many nodes.
  final int nodeCount;

  /// Each node's parent; -1 for a root.
  final Int32List parents;

  /// Every node, each after its parent, depth first: a node's subtree is
  /// the [subtreeSizes] nodes from its place ([orderIndex]) on.
  final Int32List order;

  /// Each node's place in [order].
  final Int32List orderIndex;

  /// How many nodes each node's subtree has, itself included.
  final Int32List subtreeSizes;

  /// Each node's depth: 0 for a root.
  final Int32List depths;

  /// 1 for a node that is a joint of any skin, else 0.
  final Uint8List isJoint;

  late final Int32List _childStart;
  late final Int32List _children;
  final Map<String, int> _byName = {};

  /// The node called [name] (the first, when several are), or -1.
  int indexOf(String name) => _byName[name] ?? -1;

  /// Node [node]'s name in the file, or null.
  String? nameOf(int node) => model.nodes[node].name;

  /// Node [node]'s children, in the order they were walked.
  Int32List childrenOf(int node) => Int32List.sublistView(
    _children,
    _childStart[node],
    _childStart[node + 1],
  );

  /// Whether [ancestor] is above [node] (not [node] itself).
  bool isAncestor(int ancestor, int node) {
    for (var p = parents[node]; p >= 0; p = parents[p]) {
      if (p == ancestor) return true;
    }
    return false;
  }

  /// The nodes from [root] down to [tip], both included; empty when [tip]
  /// is not [root] or below it.
  List<int> pathBetween(int root, int tip) {
    final path = <int>[];
    for (var n = tip; n >= 0; n = parents[n]) {
      path.add(n);
      if (n == root) return path.reversed.toList();
    }
    return const [];
  }

  /// [node] and everything below it, parents first.
  Int32List subtreeOf(int node) {
    final start = orderIndex[node];
    return Int32List.sublistView(order, start, start + subtreeSizes[node]);
  }

  /// The first joint whose parent is not a joint, in [order]; -1 for a
  /// model with no skin. Where a skeleton's body hangs from.
  int get rootJoint {
    for (final n in order) {
      if (isJoint[n] == 1 && (parents[n] < 0 || isJoint[parents[n]] == 0)) {
        return n;
      }
    }
    return -1;
  }

  /// Model-space matrices of every node in [pose], column-major, 16 floats
  /// each, into [out] (`nodeCount * 16` long). A node the file gave as a
  /// matrix uses that matrix.
  void evaluate(Pose pose, Float32List out) {
    for (final n in order) {
      _evaluateNode(pose, n, out);
    }
  }

  /// [evaluate] for [node] and every node below it only: what changing
  /// [node]'s transform in [pose] moves, its parent's matrix in [out]
  /// already up to date.
  void evaluateSubtree(Pose pose, Float32List out, int node) {
    final start = orderIndex[node];
    final end = start + subtreeSizes[node];
    for (var i = start; i < end; i++) {
      _evaluateNode(pose, order[i], out);
    }
  }

  void _evaluateNode(Pose pose, int n, Float32List out) {
    final o = n * 16;
    final node = model.nodes[n];
    if (node.translation == null) {
      out.setAll(o, node.local.storage);
    } else {
      _compose(pose, n, out, o);
    }
    final parent = parents[n];
    if (parent >= 0) _multiplyInPlace(out, parent * 16, o);
  }

  /// Writes node [n]'s translation · rotation · scale from [pose] into
  /// [out] at [o].
  static void _compose(Pose pose, int n, Float32List out, int o) {
    final t = pose.translations, r = pose.rotations, s = pose.scales;
    final x = r[n * 4], y = r[n * 4 + 1], z = r[n * 4 + 2], w = r[n * 4 + 3];
    final sx = s[n * 3], sy = s[n * 3 + 1], sz = s[n * 3 + 2];
    final xx = x * x, yy = y * y, zz = z * z;
    final xy = x * y, xz = x * z, yz = y * z;
    final wx = w * x, wy = w * y, wz = w * z;
    out[o] = (1 - 2 * (yy + zz)) * sx;
    out[o + 1] = 2 * (xy + wz) * sx;
    out[o + 2] = 2 * (xz - wy) * sx;
    out[o + 3] = 0;
    out[o + 4] = 2 * (xy - wz) * sy;
    out[o + 5] = (1 - 2 * (xx + zz)) * sy;
    out[o + 6] = 2 * (yz + wx) * sy;
    out[o + 7] = 0;
    out[o + 8] = 2 * (xz + wy) * sz;
    out[o + 9] = 2 * (yz - wx) * sz;
    out[o + 10] = (1 - 2 * (xx + yy)) * sz;
    out[o + 11] = 0;
    out[o + 12] = t[n * 3];
    out[o + 13] = t[n * 3 + 1];
    out[o + 14] = t[n * 3 + 2];
    out[o + 15] = 1;
  }

  final Float64List _tmp = Float64List(16);

  /// `m[child] = m[parent] · m[child]` (both affine, column-major).
  void _multiplyInPlace(Float32List m, int a, int b) {
    final t = _tmp;
    for (var c = 0; c < 4; c++) {
      final b0 = m[b + c * 4],
          b1 = m[b + c * 4 + 1],
          b2 = m[b + c * 4 + 2],
          b3 = m[b + c * 4 + 3];
      for (var r = 0; r < 4; r++) {
        t[c * 4 + r] =
            m[a + r] * b0 +
            m[a + 4 + r] * b1 +
            m[a + 8 + r] * b2 +
            m[a + 12 + r] * b3;
      }
    }
    for (var i = 0; i < 16; i++) {
      m[b + i] = t[i];
    }
  }

  /// Every node's rest pose in model space: column-major 4×4 matrices,
  /// 16 floats each, from the nodes' local transforms.
  late final Float32List restModelSpace = _restModelSpace();

  Float32List _restModelSpace() {
    final out = Float32List(nodeCount * 16);
    final tmp = Float64List(16);
    for (final n in order) {
      final o = n * 16;
      out.setAll(o, model.nodes[n].local.storage);
      final p = parents[n];
      if (p < 0) continue;
      final a = p * 16;
      for (var c = 0; c < 4; c++) {
        final b0 = out[o + c * 4],
            b1 = out[o + c * 4 + 1],
            b2 = out[o + c * 4 + 2],
            b3 = out[o + c * 4 + 3];
        for (var r = 0; r < 4; r++) {
          tmp[c * 4 + r] =
              out[a + r] * b0 +
              out[a + 4 + r] * b1 +
              out[a + 8 + r] * b2 +
              out[a + 12 + r] * b3;
        }
      }
      for (var i = 0; i < 16; i++) {
        out[o + i] = tmp[i];
      }
    }
    return out;
  }
}
