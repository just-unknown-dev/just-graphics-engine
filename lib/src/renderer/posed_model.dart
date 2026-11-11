import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';

import '../gpu/gpu_device.dart';

import '../assets/pose.dart';
import 'gpu_model.dart';
import 'morph_deformer.dart';
import 'render_3d_scene.dart';
import 'skinning.dart';

/// One placed copy of a model in a pose of its own: what an animated
/// character is to the renderer.
///
/// Set [pose] (sample clips into it), call [update], then [place] with the
/// model root's world matrix: the instances it was added with
/// (`Render3DScene.addModel(..., posed: this)`) move with its nodes, and
/// skinned ones with its joints.
final class PosedModel {
  /// [model] in its rest pose.
  PosedModel(this.model)
    : pose = Pose.rest(model.data),
      nodeMatrices = Float32List(model.data.nodes.length * 16),
      palettes = [
        for (final skin in model.data.skins) SkinPalette(skin.joints.length),
      ],
      skinBounds = [for (final _ in model.data.skins) Aabb3()] {
    update();
  }

  /// The model.
  final GpuModel model;

  /// The pose shown after the next [update].
  final Pose pose;

  /// Model-space matrices of every node in the pose, 16 floats each.
  final Float32List nodeMatrices;

  /// Each skin's joint palette.
  final List<SkinPalette> palettes;

  /// Each skin's bounds in model space.
  final List<Aabb3> skinBounds;

  /// The instances that show it.
  final List<MeshInstance> instances = [];

  final Matrix4 _node = Matrix4.identity();

  final Map<MeshInstance, MorphedPrimitive?> _morphs = {};

  /// Brings [nodeMatrices], [palettes] and [skinBounds] up to [pose], and
  /// each of [instances] with morph targets to its weights in it.
  void update() {
    final skeleton = model.skeleton;
    skeleton.evaluate(pose, nodeMatrices);
    for (var s = 0; s < palettes.length; s++) {
      skeleton.palette(s, nodeMatrices, palettes[s].rows);
      skeleton.boundsInto(s, nodeMatrices, skinBounds[s]);
    }
    if (pose.weights.isNotEmpty) _morph();
  }

  /// Each instance with morph targets drawing its weights' shape: its own
  /// primitive at all 0, else a morphed copy made again only when they
  /// change.
  void _morph() {
    final device = model.device;
    if (device == null) return;
    final offsets = pose.morphOffsets;
    for (final instance in instances) {
      final node = instance.node;
      if (node < 0 || node >= offsets.length || offsets[node] < 0) continue;
      final morph = _morphs.putIfAbsent(
        instance,
        () => _morphFor(device, instance),
      );
      if (morph == null) continue;
      instance.primitive = morph.update(
        pose.weights,
        offsets[node],
        pose.morphCounts[node],
      );
    }
  }

  MorphedPrimitive? _morphFor(GpuDevice device, MeshInstance instance) {
    final mesh = model.data.nodes[instance.node].mesh;
    if (mesh == null || mesh >= model.meshes.length) return null;
    final gpu = model.meshes[mesh];
    final i = gpu.indexWhere((p) => identical(p, instance.primitive));
    final data = model.data.meshes[mesh].primitives;
    if (i < 0 || i >= data.length || data[i].targets.isEmpty) return null;
    return MorphedPrimitive(device, data[i], gpu[i]);
  }

  /// Moves [instances] for the model root at [worldFromModelRoot] (engine
  /// world from the model's own axes, so including `gltfToEngine`): rigid
  /// meshes to their nodes, skinned ones to the root (their joints place
  /// them).
  void place(Matrix4 worldFromModelRoot) {
    for (final instance in instances) {
      if (instance.skin != null ||
          instance.node < 0 ||
          _skinned(instance.node)) {
        instance.world.setFrom(worldFromModelRoot);
      } else {
        nodeMatrixInto(instance.node, _node);
        instance.world.setProduct(worldFromModelRoot, _node);
      }
      instance.markMoved();
    }
  }

  bool _skinned(int node) => model.data.nodes[node].skin != null;

  /// Node [node]'s model-space matrix in the pose, into [out].
  void nodeMatrixInto(int node, Matrix4 out) {
    final s = out.storage;
    for (var i = 0; i < 16; i++) {
      s[i] = nodeMatrices[node * 16 + i];
    }
  }

  /// The index of the node called [name] (the first, when several are), or
  /// -1.
  int nodeNamed(String name) => model.skeleton.topology.indexOf(name);
}
