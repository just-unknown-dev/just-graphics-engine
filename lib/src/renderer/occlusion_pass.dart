part of 'renderer_3d.dart';

/// Occlusion culling, a frame at a time: the biggest occluders the frustum
/// holds drawn into the culler's depth image, then what the frustum holds
/// tested against it — a model once for all its parts (its group's
/// bounds), a batch whole, a batch drawn a copy at a time copy by copy.
/// Shadows are not touched: what is hidden may still cast onto what is
/// seen.
extension _OcclusionPass on Renderer3D {
  /// Whether occlusion culling runs this frame.
  bool get _occluding => occlusion != null && occlusionSettings.enabled;

  /// Draws this frame's occluders (from [_inView]) and tests [_inView]:
  /// those hidden are stamped with [frame].
  void _occlude(Render3DView view, int frame) {
    final culler = occlusion;
    if (culler == null || !occlusionSettings.enabled) return;
    final clock = Stopwatch()..start();
    final settings = occlusionSettings;
    culler.begin(_engineViewProjection);
    // The occluders: the biggest on screen first, within the budgets.
    final eye = view.cameraPosition;
    final p5 = view.projection.storage[5];
    final ortho = view.projection.storage[15] != 0;
    _occluderPicks.clear();
    void consider(MeshInstance instance) {
      if (instance.occluder == null) return;
      final b = instance.bounds;
      b.centerInto(_centre);
      final dx = b.max.x - b.min.x, dy = b.max.y - b.min.y, dz = b.max.z - b.min.z;
      final r = 0.5 * math.sqrt(dx * dx + dy * dy + dz * dz);
      final d = _centre.distanceTo(eye);
      final size = ortho ? r * p5 : (d <= r ? double.infinity : r * p5 / d);
      if (size < settings.minOccluderSize) return;
      _occluderPicks.add((size, d, instance));
    }

    _inView.forEach(consider);
    _hiddenOccluders.forEach(consider);
    // the biggest on screen within the budgets, then drawn nearest first:
    // what lies behind a near one skips the tiles it already covers
    _occluderPicks.sort((a, b) => b.$1.compareTo(a.$1));
    var picked = 0, budget = 0;
    for (var i = 0; i < _occluderPicks.length && picked < settings.maxOccluders; i++) {
      final t = _occluderPicks[i].$3.occluder!.triangleCount;
      if (budget + t > settings.maxOccluderTriangles && picked > 0) continue;
      budget += t;
      _occluderPicks[picked++] = _occluderPicks[i];
    }
    _occluderPicks.length = picked;
    _occluderPicks.sort((a, b) => a.$2.compareTo(b.$2));
    var triangles = 0;
    final drawing = Stopwatch()..start();
    for (final (_, _, instance) in _occluderPicks) {
      triangles += culler.draw(instance.occluder!, instance.occluderWorld ?? instance.world, cullBack: instance.occluderCullBack);
    }
    final occluders = picked;
    culler.finish();
    stats
      ..occluders = occluders
      ..occluderTriangles = triangles
      ..occluderMicros = drawing.elapsedMicroseconds;
    // What may be hidden: each model once, by its group's bounds.
    var n = 0;
    _ensureOcclusionBoxes(_inView.length);
    for (final instance in _inView) {
      if (!instance.occludable) {
        instance.occlusionSlot = -1;
        continue;
      }
      final group = instance.lod;
      if (group != null) {
        if (group.occlusionFrame != frame) {
          group
            ..occlusionFrame = frame
            ..occlusionSlot = n;
          _putBox(n++, group.unionBounds);
        }
        instance.occlusionSlot = group.occlusionSlot;
      } else {
        instance.occlusionSlot = n;
        _putBox(n++, instance.bounds);
      }
    }
    culler.testBoxes(_occlusionBoxes, n, _occlusionSeen);
    for (final instance in _inView) {
      final slot = instance.occlusionSlot;
      if (slot >= 0 && _occlusionSeen[slot] == 0) {
        instance.hiddenFrame = frame;
        stats.occluded++;
      }
    }
    stats.occlusionMicros += clock.elapsedMicroseconds;
  }

  /// Which of [batch]'s copies may be seen, by their spheres: 1 seen, 0
  /// hidden; how many are hidden.
  int _copiesSeen(InstanceBatch batch, Uint8List out) {
    final clock = Stopwatch()..start();
    final hidden = occlusion!.testSpheres(batch.spheres, batch.count, out);
    stats.occlusionMicros += clock.elapsedMicroseconds;
    return hidden;
  }

  void _ensureOcclusionBoxes(int count) {
    if (_occlusionBoxes.length < count * 6) {
      _occlusionBoxes = Float32List(math.max(count * 6, _occlusionBoxes.length * 2));
    }
    if (_occlusionSeen.length < count) {
      _occlusionSeen = Uint8List(math.max(count, _occlusionSeen.length * 2));
    }
  }

  void _putBox(int i, Aabb3 b) {
    _occlusionBoxes
      ..[i * 6] = b.min.x
      ..[i * 6 + 1] = b.min.y
      ..[i * 6 + 2] = b.min.z
      ..[i * 6 + 3] = b.max.x
      ..[i * 6 + 4] = b.max.y
      ..[i * 6 + 5] = b.max.z;
  }

  /// What [OcclusionSettings3D.showHidden] draws hidden things with.
  GpuMaterial get _hiddenMaterial => _hiddenTint ??= uploader.material(
    const Material3DData(name: 'hidden', baseColor: (1, 0.1, 0.1, 1), metallic: 0, roughness: 0.9),
  );
}
