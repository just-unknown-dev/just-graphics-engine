part of 'renderer_3d.dart';

/// One instanced draw of a batch: its primitive (at a level of detail),
/// the material it is drawn with, and its instances — all of the batch's
/// (its own GPU buffer) or this frame's share of them ([data], [count]).
final class _BatchDraw {
  late InstanceBatch batch;
  late GpuPrimitive primitive;
  late GpuMaterial material;

  /// This frame's share of the instances, [kBatchInstanceFloats] each;
  /// null: all of the batch's.
  Float32List? data;
  int count = 0;

  /// [data] in this frame's memory, once copied there.
  GpuBufferView? view;
}

/// A batch's instances this frame by level of detail: each level's share
/// (and each shadow level's), copied from the batch's own with their
/// screen-door fades.
final class _BatchSplit {
  final List<Float32List> levels = [];
  final List<int> counts = [];
  final List<Float32List> shadows = [];
  final List<int> shadowCounts = [];

  /// Each shadow level's draw, made once a frame for every cascade.
  final List<_BatchDraw?> shadowDraws = [];

  /// The frame it was split in; another: not split (drawn whole, or not
  /// at all).
  int frame = -1;

  void begin(int levelCount, int frame) {
    this.frame = frame;
    while (levels.length < levelCount) {
      levels.add(Float32List(kBatchInstanceFloats * 16));
      counts.add(0);
      shadows.add(Float32List(kBatchInstanceFloats * 16));
      shadowCounts.add(0);
      shadowDraws.add(null);
    }
    counts.fillRange(0, counts.length, 0);
    shadowCounts.fillRange(0, shadowCounts.length, 0);
    shadowDraws.fillRange(0, shadowDraws.length, null);
  }

  /// Instance [i] of [source] into level [level]'s share, its fade [fade].
  void add(int level, Float32List source, int i, double fade) {
    final n = counts[level];
    levels[level] = _put(levels[level], n, source, i, fade);
    counts[level] = n + 1;
  }

  /// Instance [i] of [source] into shadow level [level]'s share.
  void addShadow(int level, Float32List source, int i) {
    final n = shadowCounts[level];
    shadows[level] = _put(shadows[level], n, source, i, 0);
    shadowCounts[level] = n + 1;
  }

  static Float32List _put(
    Float32List list,
    int n,
    Float32List source,
    int i,
    double fade,
  ) {
    const f = kBatchInstanceFloats;
    if (list.length < (n + 1) * f) {
      list = Float32List(list.length * 2)..setRange(0, n * f, list);
    }
    list.setRange(n * f, n * f + f, source, i * f);
    // normal_0.w: the screen-door fade
    list[n * f + 19] = fade;
    return list;
  }
}

/// Instance batches: culled, and those with levels of detail ([BatchLod])
/// drawn a level at a time — each copy at its own, or the whole batch at
/// one when every copy is at that one — their shadows too.
extension _BatchDraws on Renderer3D {
  _BatchDraw _batchDraw(
    InstanceBatch batch,
    GpuPrimitive primitive,
    GpuMaterial material, {
    Float32List? data,
    int? count,
  }) {
    if (_batchDrawsUsed == _batchDrawPool.length) {
      _batchDrawPool.add(_BatchDraw());
    }
    final draw = _batchDrawPool[_batchDrawsUsed++]
      ..batch = batch
      ..primitive = primitive
      ..material = material
      ..data = data
      ..count = count ?? batch.count
      ..view = null;
    return draw;
  }

  /// Whether the sphere at ([x], [y], [z]) of [radius] is at least partly
  /// in the view's frustum.
  bool _inFrustum(double x, double y, double z, double radius) {
    final planes = _frustum.planes;
    for (var i = 0; i < 6; i++) {
      if (planes[i].distanceToXYZ(x, y, z) < -radius) return false;
    }
    return true;
  }

  /// [batch]'s instances on the GPU, uploaded again when they changed —
  /// or, streamed, copied into this frame's memory once.
  GpuBufferView _batchBuffer(InstanceBatch batch) {
    if (batch.streamed) {
      return _streamedViews[batch] ??= device.frameData(
        batch.data.buffer.asByteData(
          batch.data.offsetInBytes,
          batch.data.lengthInBytes,
        ),
      );
    }
    var upload = _batchUploads[batch];
    if (upload == null || upload.revision != batch.revision) {
      final data = batch.data;
      upload = _batchUploads[batch] = _BatchUpload(
        device.createBuffer(
          data.buffer.asByteData(data.offsetInBytes, data.lengthInBytes),
        ),
        batch.revision,
      );
    }
    return upload.buffer.view();
  }

  /// [draw]'s instances on the GPU: the batch's own buffer, or this
  /// frame's share copied into the frame's memory once.
  GpuBufferView _drawBuffer(_BatchDraw draw) {
    final data = draw.data;
    if (data == null) return _batchBuffer(draw.batch);
    return draw.view ??= device.frameData(
      data.buffer.asByteData(0, draw.count * kBatchInstanceFloats * 4),
    );
  }

  /// The batches seen from [view]: visible, in the frustum and within
  /// their reach, by material so each material is bound once; those with
  /// levels of detail a draw a level.
  void _collectBatches(Render3DScene scene, Render3DView view) {
    _batches.clear();
    _impostorDraws.clear();
    _streamedViews.clear();
    _batchDrawsUsed = 0;
    final occluding = _occluding;
    void plain(InstanceBatch batch, {bool hidden = false}) {
      if (!batch.visible || batch.count == 0) return;
      if (!_frustum.intersectsAabb(batch.bounds) ||
          !_withinReach(batch, view)) {
        stats.culled += batch.count;
        return;
      }
      if (hidden) {
        stats.occluded += batch.count;
        return;
      }
      var count = batch.count;
      if (batch.thinFrom < double.infinity) {
        final (near, far) = _distanceRange(batch.bounds, view.cameraPosition);
        count = batch.countAt((near + far) / 2);
        if (count == 0) return;
      }
      _batches.add(
        _batchDraw(batch, batch.primitive, batch.material, count: count),
      );
    }

    // What the scene's index finds in the frustum (the index is brought up
    // to date by _collect), and which of it lies behind what hides it: one
    // test for all.
    final index = _indexOf(scene);
    var seen = 0;
    _batchCandidates.clear();
    index.batches.queryFrustum(_frustum, (batch, _, _) {
      seen += batch.count;
      if (batch.visible && batch.count > 0) _batchCandidates.add(batch);
    });
    final tested = occluding && _batchCandidates.isNotEmpty;
    if (tested) {
      final clock = Stopwatch()..start();
      _ensureOcclusionBoxes(_batchCandidates.length);
      for (var i = 0; i < _batchCandidates.length; i++) {
        _putBox(i, _batchCandidates[i].bounds);
      }
      occlusion!.testBoxes(_occlusionBoxes, _batchCandidates.length, _occlusionSeen);
      stats.occlusionMicros += clock.elapsedMicroseconds;
    }
    for (var i = 0; i < _batchCandidates.length; i++) {
      final batch = _batchCandidates[i];
      final hidden = tested && _occlusionSeen[i] == 0;
      if (batch.lod == null) {
        plain(batch, hidden: hidden);
      } else {
        _collectLodBatch(batch, view, wholeHidden: hidden);
      }
    }
    for (final batch in index.indexedBatches) {
      if (batch.visible) stats.culled += batch.count;
    }
    stats.culled -= seen;
    for (final batch in scene.particleMeshes) {
      plain(batch);
    }
    _batches.sort((a, b) {
      final m = _materialId(a.material).compareTo(_materialId(b.material));
      return m != 0
          ? m
          : _primitiveId(a.primitive).compareTo(_primitiveId(b.primitive));
    });
  }

  /// How big a copy of [radius] looks [distance] away in [view] (its
  /// bounding sphere's diameter as a share of the view's height), the
  /// renderer's bias applied.
  double _copySize(Render3DView view, double radius, double distance) {
    final p = view.projection.storage;
    final s = p[15] != 0
        ? radius * p[5]
        : (distance <= radius ? double.infinity : radius * p[5] / distance);
    return s * lod.bias;
  }

  /// [batch] (with levels of detail) seen from [view]: drawn whole at one
  /// level when all its copies are at that one, else a copy at a time.
  void _collectLodBatch(InstanceBatch batch, Render3DView view, {bool wholeHidden = false}) {
    final bl = batch.lod!;
    final split = _batchSplits[batch] ??= _BatchSplit();
    split.frame = -1;
    if (!batch.visible || batch.count == 0) return;
    if (!_withinReach(batch, view) || !_frustum.intersectsAabb(batch.bounds)) {
      stats.culled += batch.count;
      return;
    }
    final eye = view.cameraPosition;
    final (near, far) = _distanceRange(batch.bounds, eye);
    final (rMin, rMax) = batch.radiusRange;
    // The nearest, largest copy could be and the furthest, smallest: one
    // level for both, no fade, and every copy is at it.
    bl.classify(_copySize(view, rMax, near), near, batch.maxDistance, lod, _pickNear);
    bl.classify(_copySize(view, rMin, far), far, batch.maxDistance, lod, _pickFar);
    if (_pickNear.levelA < 0) {
      // the nearest culled: all of them
      stats.culled += batch.count;
      return;
    }
    // Behind what hides it, whole: drawn not at all (its shadow still is,
    // with the casters); else which of its copies may be seen, a test each.
    final occluding = _occluding;
    var copiesTested = false, copiesHidden = 0;
    if (occluding && !wholeHidden && batch.count > 1) {
      if (_copiesVisible.length < batch.count) {
        _copiesVisible = Uint8List(math.max(batch.count, _copiesVisible.length * 2));
      }
      copiesHidden = _copiesSeen(batch, _copiesVisible);
      // a few hidden: not worth copying the rest a copy at a time (the GPU
      // draws a few hidden copies for less than the CPU copies the others)
      if (copiesHidden * 4 < batch.count) {
        stats.occludedNotSplit += copiesHidden;
        copiesHidden = 0;
      } else {
        copiesTested = true;
      }
    }
    if (_pickNear.levelB < 0 &&
        _pickFar.levelB < 0 &&
        _pickNear.fadeA == 0 &&
        _pickFar.fadeA == 0 &&
        _pickNear.levelA == _pickFar.levelA &&
        copiesHidden == 0) {
      if (wholeHidden) {
        stats.occluded += batch.count;
        return;
      }
      _addLevelDraw(batch, bl, _pickNear.levelA, null, batch.count);
      return;
    }
    // A copy at a time: its level (two while it crosses a line), its fade.
    final levels = bl.impostorLevel + 1;
    split.begin(levels, _lodFrame);
    stats.lodBatchesSplit++;
    final data = batch.data, spheres = batch.spheres;
    final shadowsWanted =
        batch.castShadows && !bl.impostorBatch && shadows.enabled;
    final pick = _pickNear;
    for (var i = 0; i < batch.count; i++) {
      final x = spheres[i * 4], y = spheres[i * 4 + 1], z = spheres[i * 4 + 2];
      final r = spheres[i * 4 + 3];
      final dx = x - eye.x, dy = y - eye.y, dz = z - eye.z;
      final d = math.sqrt(dx * dx + dy * dy + dz * dz);
      final s = _copySize(view, r, d);
      bl.classify(s, d, batch.maxDistance, lod, pick);
      if (pick.levelA < 0) {
        stats.culled++;
        continue;
      }
      final seen = !wholeHidden && (!copiesTested || _copiesVisible[i] == 1);
      if (!seen) stats.occluded++;
      if (seen && _inFrustum(x, y, z, r)) {
        if (_drawsLevel(batch, bl, pick.levelA)) {
          split.add(pick.levelA, data, i, pick.fadeA);
        }
        if (pick.levelB >= 0 && _drawsLevel(batch, bl, pick.levelB)) {
          split.add(pick.levelB, data, i, pick.fadeB);
        }
        if (pick.fadeA != 0) stats.lodFading++;
      } else if (seen) {
        stats.culled++;
      }
      if (shadowsWanted && s >= lod.shadowScreenSize) {
        final finer = pick.levelB < 0
            ? pick.levelA
            : math.min(pick.levelA, pick.levelB);
        final at = bl.shadowLevel(math.min(finer, lod.maxLevel));
        if (at >= 0 && batch.primitive.atLevel(at) != null) {
          split.addShadow(at, data, i);
        }
      }
    }
    for (var level = 0; level < levels; level++) {
      final count = split.counts[level];
      if (count > 0) {
        _addLevelDraw(batch, bl, level, split.levels[level], count);
      }
    }
  }

  /// Whether [batch] draws its copies at [level]: an impostor batch only
  /// its impostor's, a part's batch its mesh levels where the part is kept.
  bool _drawsLevel(InstanceBatch batch, BatchLod bl, int level) =>
      bl.impostorBatch
      ? level == bl.impostorLevel
      : level < bl.meshLevels && batch.primitive.atLevel(level) != null;

  /// [batch]'s copies at [level] — [data] and [count], or all of them
  /// (null) — into the frame's draws: its primitive at that level, or its
  /// impostor.
  void _addLevelDraw(
    InstanceBatch batch,
    BatchLod bl,
    int level,
    Float32List? data,
    int count,
  ) {
    if (bl.impostorBatch) {
      final impostor = bl.impostor?.impostor;
      if (level != bl.impostorLevel || impostor == null) return;
      _impostorDraws.add(
        _batchDraw(batch, impostor.quad, batch.material, data: data, count: count),
      );
      stats.impostors += count;
      return;
    }
    if (level >= bl.meshLevels) return;
    final primitive = batch.primitive.atLevel(level);
    if (primitive == null) {
      stats.lodPartsDropped++;
      return;
    }
    final debug = lod.debugView ? lodDebugMaterials : null;
    final material = debug != null && debug.isNotEmpty
        ? debug[math.min(level, debug.length - 1)]
        : batch.material;
    _batches.add(
      _batchDraw(batch, primitive, material, data: data, count: count),
    );
  }

  /// The batches casting into [fit]'s shadow map, into [casters]: those
  /// with levels of detail a level at a time, as they were split for the
  /// view (or whole, at the nearest copy's shadow level, when not split).
  void _collectBatchCasters(
    Render3DScene scene,
    _SceneIndex index,
    Render3DView view,
    ShadowFit fit,
    List<_BatchDraw> casters,
  ) {
    casters.clear();
    void plain(InstanceBatch batch) {
      if (!batch.visible || !batch.castShadows || batch.count == 0) return;
      if (!_withinReach(batch, view)) return;
      if (!fit.frustum.intersectsAabb(batch.bounds)) return;
      casters.add(_batchDraw(batch, batch.primitive, batch.material));
      stats.shadowCasters += batch.count;
    }

    index.batches.queryFrustum(fit.frustum, (batch, _, _) {
      final bl = batch.lod;
      if (bl == null) {
        plain(batch);
        return;
      }
      if (!batch.visible || !batch.castShadows || batch.count == 0) return;
      if (bl.impostorBatch) return;
      if (!_withinReach(batch, view)) return;
      if (!fit.frustum.intersectsAabb(batch.bounds)) return;
      final split = _batchSplits[batch];
      if (split != null && split.frame == _lodFrame) {
        for (var level = 0; level < split.shadowCounts.length; level++) {
          final count = split.shadowCounts[level];
          if (count == 0) continue;
          final draw = split.shadowDraws[level] ??= _batchDraw(
            batch,
            batch.primitive.atLevel(level)!,
            batch.material,
            data: split.shadows[level],
            count: count,
          );
          casters.add(draw);
          stats.shadowCasters += count;
        }
        return;
      }
      // Not split: drawn whole, at its nearest copy's shadow level.
      final (near, _) = _distanceRange(batch.bounds, view.cameraPosition);
      final (_, rMax) = batch.radiusRange;
      final s = _copySize(view, rMax, near);
      if (s < lod.shadowScreenSize) {
        stats.lodShadowsDropped++;
        return;
      }
      bl.classify(s, near, batch.maxDistance, lod, _pickNear);
      if (_pickNear.levelA < 0) return;
      final at = bl.shadowLevel(math.min(_pickNear.levelA, lod.maxLevel));
      final primitive = at < 0 ? null : batch.primitive.atLevel(at);
      if (primitive == null) {
        stats.lodShadowsDropped++;
        return;
      }
      casters.add(_batchDraw(batch, primitive, batch.material));
      stats.shadowCasters += batch.count;
    });
    scene.particleMeshes.forEach(plain);
  }

  /// Draws the batches collected for this frame, each in one call.
  void _drawBatches(GpuPass pass, _LitBindings bindings) {
    if (_batches.isEmpty) return;
    final lit = _pipelines[Renderer3DPipelines.lit];
    _bindLit(pass, false, bindings, transparent: false);
    GpuMaterial? bound;
    for (final draw in _batches) {
      if (!identical(bound, draw.material)) {
        _bindMaterial(pass, lit, draw.material, transparent: false);
        bound = draw.material;
      }
      _setCull(pass, draw.material.data, mirrored: draw.batch.mirrored);
      final primitive = draw.primitive;
      pass
        ..setVertexBuffer(0, primitive.vertices.view())
        ..setVertexBuffer(1, _drawBuffer(draw))
        ..setIndexBuffer(primitive.indices.view(), primitive.indexType)
        ..drawIndexed(primitive.indexCount, instances: draw.count);
      stats
        ..drawCalls += 1
        ..batches += 1
        ..instances += draw.count
        ..triangles += primitive.indexCount ~/ 3 * draw.count;
    }
  }
}

/// The nearest and furthest any point of [box] is from [eye].
(double, double) _distanceRange(Aabb3 box, Vector3 eye) {
  double gap(double v, double lo, double hi) =>
      v < lo ? lo - v : (v > hi ? v - hi : 0);
  double reach(double v, double lo, double hi) =>
      math.max((v - lo).abs(), (v - hi).abs());
  final gx = gap(eye.x, box.min.x, box.max.x);
  final gy = gap(eye.y, box.min.y, box.max.y);
  final gz = gap(eye.z, box.min.z, box.max.z);
  final rx = reach(eye.x, box.min.x, box.max.x);
  final ry = reach(eye.y, box.min.y, box.max.y);
  final rz = reach(eye.z, box.min.z, box.max.z);
  return (
    math.sqrt(gx * gx + gy * gy + gz * gz),
    math.sqrt(rx * rx + ry * ry + rz * rz),
  );
}
