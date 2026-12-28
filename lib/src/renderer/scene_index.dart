part of 'renderer_3d.dart';

/// A scene's spatial index, kept by the renderer that draws it: its world
/// instances and its batches each in an [AabbTree], so a view or a shadow
/// cascade visits what may be in it, not everything.
///
/// The scene's lists are changed by whoever fills them, as lists; the
/// index follows by a walk each frame — each thing stamped, put in when
/// new, moved when its bounds changed (and only then, outside the margin
/// its tree keeps) — then a sweep of what was not stamped: cheap per thing,
/// where culling and keying it is not.
final class _SceneIndex {
  final AabbTree<MeshInstance> instances = AabbTree(margin: 0.25);
  final AabbTree<InstanceBatch> batches = AabbTree(margin: 0.5);

  /// What [instances] and [batches] hold, for the sweep.
  final List<MeshInstance> indexed = [];
  final List<InstanceBatch> indexedBatches = [];
}

extension _SceneIndexing on Renderer3D {
  _SceneIndex _indexOf(Render3DScene scene) => _sceneIndices[scene] ??= _SceneIndex();

  /// Brings [index]'s instances up to date with [scene]'s for frame
  /// [frame], and in the same walk: each instance's per-frame state
  /// cleared, its model's group given its bounds (and listed in [groups]),
  /// and the viewmodel instances (never culled by the world's lens) listed
  /// in [viewmodels]. How many world instances are to be drawn.
  int _syncInstances(
    Render3DScene scene,
    _SceneIndex index,
    int frame,
    List<LodGroup> groups,
    List<MeshInstance> viewmodels,
  ) {
    final tree = index.instances;
    var drawable = 0;
    for (final instance in scene.instances) {
      instance
        ..lodDrawn = null
        ..lodFade = 0
        ..lodMaterial = null
        ..indexStamp = frame;
      final inTree = identical(instance.indexOwner, tree);
      if (instance.layer == MeshLayer.viewmodel) {
        if (inTree) {
          tree.remove(instance.indexProxy);
          instance.indexOwner = null;
        }
        if (instance.visible && !instance.shadowOnly) viewmodels.add(instance);
        continue;
      }
      if (!inTree) {
        instance
          ..indexProxy = tree.insert(instance.bounds, instance)
          ..indexOwner = tree
          ..indexRevision = instance.boundsRevision
          ..indexMoved = -1000;
        _notePlace(scene, instance);
        index.indexed.add(instance);
      } else if (instance.indexRevision != instance.boundsRevision) {
        tree.move(instance.indexProxy, instance.bounds);
        instance.indexRevision = instance.boundsRevision;
        if (_notePlace(scene, instance)) instance.indexMoved = frame;
      }
      if (!instance.visible) continue;
      if (!instance.shadowOnly) drawable++;
      final group = instance.lod;
      if (group != null) {
        if (group.listedFrame != frame) {
          group.listedFrame = frame;
          groups.add(group);
        }
        group.include(instance.bounds, frame);
      }
    }
    // What was not stamped has left the scene (or this tree).
    final indexed = index.indexed;
    var kept = 0;
    for (var i = 0; i < indexed.length; i++) {
      final instance = indexed[i];
      if (!identical(instance.indexOwner, tree)) continue;
      if (instance.indexStamp != frame) {
        tree.remove(instance.indexProxy);
        instance.indexOwner = null;
        continue;
      }
      indexed[kept++] = instance;
    }
    indexed.length = kept;
    return drawable;
  }

  /// Takes down where [instance] is, if that is more than a centimetre from
  /// where it was: whether it is. Moving [scene]'s origin moves nothing.
  bool _notePlace(Render3DScene scene, MeshInstance instance) {
    final m = instance.world.storage, origin = scene.origin;
    final x = m[12] + origin.x, y = m[13] + origin.y, z = m[14] + origin.z;
    final dx = x - instance.indexX, dy = y - instance.indexY;
    final dz = z - instance.indexZ;
    if (dx * dx + dy * dy + dz * dz < 1e-4) return false;
    instance
      ..indexX = x
      ..indexY = y
      ..indexZ = z;
    return true;
  }

  /// Brings [index]'s batches up to date with [scene]'s for frame [frame].
  void _syncBatches(Render3DScene scene, _SceneIndex index, int frame) {
    final tree = index.batches;
    for (final batch in scene.batches) {
      batch.indexStamp = frame;
      if (batch.count == 0) {
        // nothing to place: out of the tree until it has copies
        if (identical(batch.indexOwner, tree)) {
          tree.remove(batch.indexProxy);
          batch.indexOwner = null;
        }
        continue;
      }
      if (!identical(batch.indexOwner, tree)) {
        batch
          ..indexProxy = tree.insert(batch.bounds, batch)
          ..indexOwner = tree
          ..indexRevision = batch.revision;
        index.indexedBatches.add(batch);
      } else if (batch.indexRevision != batch.revision) {
        tree.move(batch.indexProxy, batch.bounds);
        batch.indexRevision = batch.revision;
      }
    }
    final indexed = index.indexedBatches;
    var kept = 0;
    for (var i = 0; i < indexed.length; i++) {
      final batch = indexed[i];
      if (!identical(batch.indexOwner, tree)) continue;
      if (batch.indexStamp != frame) {
        tree.remove(batch.indexProxy);
        batch.indexOwner = null;
        continue;
      }
      indexed[kept++] = batch;
    }
    indexed.length = kept;
  }
}
