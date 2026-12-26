import 'package:just_dart/just_dart.dart' show Aabb3, Frustum, Vector3;
import 'package:meta/meta.dart' show internal;

import 'aabb_tree.dart';
import 'instance_batch.dart';
import 'render_3d_scene.dart';

/// Mesh instances that stay where they are (`Render3DScene.stills`): kept in
/// a spatial index from frame to frame, so what a frame costs goes by how
/// many of them are in view, not by how many there are. Those in
/// `Render3DScene.instances` are gone through every frame, seen or not.
///
/// Nobody looks whether one moved: say so with [changed], after its `world`,
/// `localBounds` or `primitive` changed. Anything that leaves its bounds
/// alone (whether it is visible, its material, whether it casts shadows) may
/// be set at any time. An instance's `lod` is set before it is added; the
/// instances of one group are all still, or none is.
final class StillInstances extends Iterable<MeshInstance> {
  // Its boxes are the instances' own: they don't move, so there is nothing
  // to gain from a margin.
  final AabbTree<MeshInstance> _tree = AabbTree(margin: 0, marginRatio: 0);
  final List<MeshInstance> _items = [];
  int _version = 0;
  int _drawable = 0;

  /// Moves on whenever one is added, removed or [changed].
  int get version => _version;

  /// How many are drawn when in view: visible, and not only a shadow.
  int get drawable => _drawable;

  /// [by] more of them are drawn when in view.
  @internal
  void countDrawable(int by) => _drawable += by;

  @override
  int get length => _items.length;

  @override
  bool get isEmpty => _items.isEmpty;

  @override
  Iterator<MeshInstance> get iterator => _items.iterator;

  @override
  bool contains(Object? element) =>
      element is MeshInstance && _holds(element);

  bool _holds(MeshInstance i) => identical(i.stillOwner, this);

  /// Puts [instance] in; one already in is brought up to date.
  void add(MeshInstance instance) {
    if (_holds(instance)) {
      changed(instance);
      return;
    }
    assert(instance.stillOwner == null, 'It is in another scene.');
    assert(
      instance.layer == MeshLayer.world,
      'What a view holds in its hands moves with it.',
    );
    _version++;
    instance
      ..stillOwner = this
      ..stillSlot = _items.length
      ..stillProxy = _tree.insert(instance.bounds, instance)
      ..stillPacked = null
      ..stillMirrored = InstanceBatch.isMirrored(instance.world);
    _items.add(instance);
    if (instance.visible && !instance.shadowOnly) _drawable++;
    instance.lod?.addStill(instance);
  }

  /// [add], for each.
  void addAll(Iterable<MeshInstance> instances) => instances.forEach(add);

  /// Takes [instance] out; whether it was in.
  bool remove(MeshInstance instance) {
    if (!_holds(instance)) return false;
    _version++;
    _tree.remove(instance.stillProxy);
    final slot = instance.stillSlot;
    final last = _items.removeLast();
    if (!identical(last, instance)) {
      _items[slot] = last;
      last.stillSlot = slot;
    }
    if (instance.visible && !instance.shadowOnly) _drawable--;
    _forget(instance);
    return true;
  }

  /// [instance] moved, or is another shape: put where it is now.
  void changed(MeshInstance instance) {
    if (!_holds(instance)) return;
    _version++;
    instance
      ..markMoved()
      ..stillPacked = null
      ..stillMirrored = InstanceBatch.isMirrored(instance.world);
    _tree.move(instance.stillProxy, instance.bounds);
    instance.lod?.stillChanged();
  }

  /// All of them moved back by [by] (the world's origin shifted): their
  /// places, and the index with them, nothing sorted anew.
  void shift(Vector3 by) {
    if (_items.isEmpty) return;
    _version++;
    for (final i in _items) {
      final m = i.world.storage;
      m[12] -= by.x;
      m[13] -= by.y;
      m[14] -= by.z;
      i
        ..markMoved()
        ..stillPacked = null;
      i.lod?.stillChanged();
    }
    _tree.shift(by);
  }

  /// Takes all out.
  void clear() {
    if (_items.isEmpty) return;
    _version++;
    // Forgetting changes nothing in the list.
    _items.forEach(_forget);
    _items.clear();
    _drawable = 0;
    _tree.clear();
  }

  void _forget(MeshInstance i) {
    i
      ..stillOwner = null
      ..stillSlot = -1
      ..stillProxy = -1
      ..stillPacked = null;
    i.lod?.removeStill(i);
  }

  /// Each whose box [region] meets, to [visit].
  void queryBox(Aabb3 region, void Function(MeshInstance instance) visit) =>
      _tree.queryBox(region, (i, _) => visit(i));

  /// Each that may be in [frustum], to [visit]; `inside` when it certainly
  /// is, whole.
  @internal
  void queryFrustum(
    Frustum frustum,
    void Function(MeshInstance instance, int proxy, bool inside) visit,
  ) => _tree.queryFrustum(frustum, visit);
}
