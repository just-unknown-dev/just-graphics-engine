part of 'renderer_3d.dart';

/// The frame's draw lists: culling, sorting and batching, and drawing them.
extension _DrawLists on Renderer3D {
  int _primitiveId(GpuPrimitive p) => _primitiveIds.putIfAbsent(
    p,
    () => _primitiveIds.length % (SortKey.maxMesh + 1),
  );

  int _materialId(GpuMaterial m) => _materialIds.putIfAbsent(
    m,
    () => _materialIds.length % (SortKey.maxMaterial + 1),
  );

  /// The pipeline field of a draw's key: skinned, mirrored (its triangles
  /// wind the other way) and alpha-masked draws sort apart.
  int _pipelineBits(MeshInstance instance, {bool masked = false}) =>
      (_skinned(instance) ? 1 : 0) |
      (InstanceBatch.isMirrored(instance.world) ? 2 : 0) |
      (masked ? 4 : 0);

  /// Culls, keys and sorts the scene's instances: the scene's spatial
  /// index brought up to date, every model's level of detail picked, then
  /// what the view's frustum holds visited (not everything).
  /// [instance] seen: its streamed maps told how many pixels across it
  /// covers (its bounds' sphere, at its distance).
  void _wantTextures(MeshInstance instance, List<StreamedTexture> streamed, Render3DView view, Vector3 eye, int frame) {
    final b = instance.bounds;
    final dx = b.max.x - b.min.x, dy = b.max.y - b.min.y, dz = b.max.z - b.min.z;
    final diameter = math.sqrt(dx * dx + dy * dy + dz * dz);
    final p = view.projection.storage;
    double pixels;
    if (p[11] != 0) {
      final cx = (b.min.x + b.max.x) / 2 - eye.x, cy = (b.min.y + b.max.y) / 2 - eye.y, cz = (b.min.z + b.max.z) / 2 - eye.z;
      final distance = math.max(math.sqrt(cx * cx + cy * cy + cz * cz) - diameter / 2, 0.05);
      pixels = diameter / distance * p[5].abs() * view.height / 2;
    } else {
      pixels = diameter * p[5].abs() * view.height / 2;
    }
    for (final t in streamed) {
      t.want(pixels, frame);
    }
  }

  void _collect(Render3DScene scene, Render3DView view) {
    _opaque.clear();
    _transparent.clear();
    _viewmodelOpaque.clear();
    _viewmodelTransparent.clear();
    _materialIds.clear();
    _primitiveIds.clear();
    final eye = view.cameraPosition;
    final frame = ++_lodFrame;
    final index = _indexOf(scene);
    _frameGroups.clear();
    _frameViewmodels.clear();
    final drawable = _syncInstances(scene, index, frame, _frameGroups, _frameViewmodels);
    _syncBatches(scene, index, frame);
    // Every model's level (in view or not: its shadow may be), counted.
    final time = _lodClock.elapsedMicroseconds / 1e6;
    _pickHlod(scene, view, frame, time);
    for (final group in _frameGroups) {
      group.pick(view, frame, eye, view.projection, time, lod);
      group.countedFrame = frame;
      if (group.culled) {
        stats.lodCulled++;
      } else {
        stats.lodLevels[math.min(group.level, stats.lodLevels.length - 1)]++;
        if (group.fading || group.fadingAway) stats.lodFading++;
      }
    }
    // What the frustum holds, not culled whole with its model.
    _inView.clear();
    _hiddenOccluders.clear();
    var inFrustum = 0;
    index.instances.queryFrustum(_frustum, (instance, _, inside) {
      if (!instance.visible) {
        // drawn by a batch, but blocking with its own shape
        if (instance.occludesWhileHidden &&
            instance.occluder != null &&
            (inside || _frustum.intersectsAabb(instance.bounds))) {
          _hiddenOccluders.add(instance);
        }
        return;
      }
      if (instance.shadowOnly) return;
      // its HLOD cluster's proxy stands for it
      if (instance.hlodFrame == frame && instance.hlodHidden) return;
      if (!inside && !_frustum.intersectsAabb(instance.bounds)) return;
      inFrustum++;
      final group = instance.lod;
      if (group != null && group.culled) return;
      _inView.add(instance);
    });
    stats.culled += drawable - inFrustum;
    // What lies behind the biggest of it.
    _occlude(view, frame);
    final showHidden = occlusionSettings.showHidden;
    final debugMaterials = lod.debugView ? lodDebugMaterials : null;
    for (final instance in _inView) {
      final hidden = instance.hiddenFrame == frame;
      if (hidden && !showHidden) continue;
      // A model's level of detail: a part dropped, or the level to draw
      // (and, fading, the level going too).
      final group = instance.lod;
      if (group != null) {
        group.seenFrame = frame;
        if (debugMaterials != null && debugMaterials.isNotEmpty) {
          instance.lodMaterial = debugMaterials[math.min(group.level, debugMaterials.length - 1)];
        }
        if (group.fading) _fadeTwin(instance, group, eye);
        final drawn = instance.primitive.atLevel(group.level);
        if (drawn == null) {
          stats.lodPartsDropped++;
          continue;
        }
        instance
          ..lodDrawn = drawn
          ..lodFade = group.drawnFade;
      }
      if (hidden) instance.lodMaterial = _hiddenMaterial;
      final streamed = instance.material.streamed;
      if (streamed != null) _wantTextures(instance, streamed, view, eye, frame);
      // fading with its HLOD cluster's proxy
      if (instance.hlodFrame == frame) {
        if (instance.hlodFade != 0) instance.lodFade = instance.hlodFade;
        if (instance.hlodDebug >= 0 && debugMaterials != null && debugMaterials.isNotEmpty) {
          instance.lodMaterial = debugMaterials[math.min(instance.hlodDebug, debugMaterials.length - 1)];
        }
      }
      _addDraw(instance, eye, viewmodel: false);
    }
    // Hands are held in view: their own lens decides what of them shows.
    for (final instance in _frameViewmodels) {
      _addDraw(instance, eye, viewmodel: true);
    }
    // Decals in the order given: a later one lies over an earlier.
    _decals.clear();
    for (final decal in scene.decals) {
      if (!decal.visible) continue;
      if (!_frustum.intersectsAabb(decal.bounds)) {
        stats.culled++;
        continue;
      }
      _decals.add((0, 0, decal));
    }
    if (_occluding && _decals.isNotEmpty) {
      // decals behind what hides them: one test for all
      _ensureOcclusionBoxes(_decals.length);
      for (var i = 0; i < _decals.length; i++) {
        _putBox(i, _decals[i].$3.bounds);
      }
      final hidden = occlusion!.testBoxes(_occlusionBoxes, _decals.length, _occlusionSeen);
      if (hidden > 0) {
        var kept = 0;
        for (var i = 0; i < _decals.length; i++) {
          if (_occlusionSeen[i] == 1) _decals[kept++] = _decals[i];
        }
        _decals.length = kept;
        stats.occluded += hidden;
      }
    }
    stats.decals += _decals.length;
    _opaque.sort((a, b) => a.$1.compareTo(b.$1));
    _viewmodelOpaque.sort((a, b) => a.$1.compareTo(b.$1));
    // Back to front by the exact distance (a bucket would put two panes a
    // metre apart in one); equal distances by pipeline, material and mesh.
    int backToFront(_Draw a, _Draw b) {
      final d = b.$2.compareTo(a.$2);
      return d != 0 ? d : a.$1.compareTo(b.$1);
    }

    _transparent.sort(backToFront);
    _viewmodelTransparent.sort(backToFront);
    _collectBatches(scene, view);
  }

  /// Adds [instance]'s draw (its level of detail's primitive, its debug
  /// material) to the frame's lists, keyed and with its distance from [eye].
  void _addDraw(MeshInstance instance, Vector3 eye, {required bool viewmodel}) {
    // Opaque draws go front to back in depth buckets over the first
    // kilometre: a hint for early depth rejection, nothing depends on it.
    const near = 0.0;
    const far = 1000.0;
    final drawnMaterial = instance.lodMaterial ?? instance.material;
    final material = _materialId(drawnMaterial);
    final mesh = _primitiveId(instance.lodDrawn ?? instance.primitive);
    final pipeline = _pipelineBits(instance);
    instance.bounds.centerInto(_centre);
    final distance2 = _centre.distanceToSquared(eye);
    final data = instance.material.data;
    if (data.alphaMode == AlphaMode.blend) {
      (viewmodel ? _viewmodelTransparent : _transparent).add((
        SortKey.transparent(phase: 3, depth: 0, pipeline: pipeline, material: material, mesh: mesh),
        distance2,
        instance,
      ));
    } else {
      (viewmodel ? _viewmodelOpaque : _opaque).add((
        SortKey.opaque(
          phase: data.alphaMode == AlphaMode.mask ? 2 : 1,
          pipeline: pipeline,
          material: material,
          mesh: mesh,
          depth: SortKey.depthBucket(math.sqrt(distance2), near, far),
        ),
        distance2,
        instance,
      ));
    }
  }

  /// Decides every HLOD cluster for this frame (parents first, each asking
  /// its own), and tells its members and proxy: hidden, faded, or drawn as
  /// they are.
  void _pickHlod(Render3DScene scene, Render3DView view, int frame, double time) {
    if (scene.hlodClusters.isEmpty) return;
    final eye = view.cameraPosition;
    for (final c in scene.hlodClusters) {
      c.pick(frame, eye, view.projection, time, lod, fades: lod.crossFade);
    }
    for (final c in scene.hlodClusters) {
      final cover = c.coveredBy, q = c.toward;
      var membersHidden = false, proxyHidden = false;
      var memberFade = 0.0, proxyFade = 0.0;
      if (cover >= 1) {
        membersHidden = proxyHidden = true;
      } else if (cover > 0) {
        // its parent's proxy coming over it: whichever of its own shows
        final proxyShows = q >= 0.5;
        membersHidden = proxyShows;
        proxyHidden = !proxyShows;
        memberFade = proxyFade = -cover;
      } else if (q <= 0) {
        proxyHidden = true;
      } else if (q >= 1) {
        membersHidden = true;
      } else {
        proxyFade = q;
        memberFade = -q;
      }
      for (final m in c.members) {
        m
          ..hlodFrame = frame
          ..hlodHidden = membersHidden
          ..hlodFade = memberFade
          ..hlodDebug = -1;
      }
      for (final p in c.proxy) {
        p
          ..hlodFrame = frame
          ..hlodHidden = proxyHidden
          ..hlodFade = proxyFade
          ..hlodDebug = c.level + 2;
      }
      if (!proxyHidden) stats.hlodProxies++;
      // each hidden member once: a covered cell's are its region's count
      if (membersHidden && cover <= 0) stats.hlodHidden += c.members.length;
    }
  }

  /// Draws the level going while [instance]'s [group] fades: its twin,
  /// placed and posed as it is, dithered out as the level coming dithers
  /// in.
  void _fadeTwin(MeshInstance instance, LodGroup group, Vector3 eye) {
    final from = instance.primitive.atLevel(group.fromLevel);
    if (from == null) return;
    final twin = instance.lodTwin ??= MeshInstance(from, instance.material, instance.world);
    twin
      ..primitive = from
      ..material = instance.material
      ..skin = instance.skin
      ..localBounds = instance.localBounds
      ..layer = instance.layer
      ..castShadows = false
      ..lodMaterial = instance.lodMaterial
      ..lodDrawn = null
      ..lodFade = -math.max(group.fade, 1e-3)
      ..setWorld(instance.world);
    _addDraw(twin, eye, viewmodel: false);
  }

  /// Switches [pass] to the lit pipeline for [skinned] draws and binds
  /// what every lit draw reads.
  void _bindLit(
    GpuPass pass,
    bool skinned,
    _LitBindings b, {
    required bool transparent,
  }) {
    final uniformSkins = skinning == SkinningMode.uniforms;
    final pipeline =
        _pipelines[!skinned
            ? Renderer3DPipelines.lit
            : uniformSkins
            ? Renderer3DPipelines.litSkinnedUniform
            : Renderer3DPipelines.litSkinned];
    pass
      ..setPipeline(pipeline)
      ..setUniforms('Frame', b.frame)
      ..setUniforms('Lights', b.lights)
      ..setTexture(
        'shadow_texture',
        b.shadowMap,
        sampler: GpuSampler.nearestClamp,
      )
      ..setTexture(
        'shadow_texture_2',
        b.shadowMap2,
        sampler: GpuSampler.nearestClamp,
      )
      ..setTexture(
        'environment_texture',
        b.environment,
        sampler: GpuSampler.linearClamp,
      )
      ..setDepth(write: !transparent);
    if (skinned && !uniformSkins) {
      pass.setTexture(
        'joint_texture',
        b.joints!,
        sampler: GpuSampler.nearestClamp,
        vertexStage: true,
      );
    }
  }

  /// Draws [list] in order. Opaque runs of one primitive, material,
  /// pipeline and winding become one instanced draw; transparent draws
  /// stay one per instance, back to front.
  void _drawList(
    GpuPass pass,
    List<_Draw> list,
    _LitBindings bindings, {
    required bool transparent,
  }) {
    final uniformSkins = skinning == SkinningMode.uniforms;
    final lit = _pipelines[Renderer3DPipelines.lit];
    bool? boundSkinned;
    GpuMaterial? boundMaterial;
    var start = 0;
    while (start < list.length) {
      final first = list[start].$3;
      final firstPrimitive = first.lodDrawn ?? first.primitive;
      final firstMaterial = first.lodMaterial ?? first.material;
      final skinned = _skinned(first);
      final mirrored = InstanceBatch.isMirrored(first.world);
      var end = start + 1;
      if (!transparent && !(skinned && uniformSkins)) {
        while (end < list.length) {
          final next = list[end].$3;
          if (!identical(next.lodDrawn ?? next.primitive, firstPrimitive) ||
              !identical(next.lodMaterial ?? next.material, firstMaterial) ||
              _skinned(next) != skinned ||
              InstanceBatch.isMirrored(next.world) != mirrored) {
            break;
          }
          end++;
        }
      }
      final count = end - start;
      if (boundSkinned != skinned) {
        _bindLit(pass, skinned, bindings, transparent: transparent);
        boundSkinned = skinned;
        // A new pipeline starts with no bindings.
        boundMaterial = null;
      }
      if (!identical(boundMaterial, firstMaterial)) {
        _bindMaterial(pass, lit, firstMaterial, transparent: transparent);
        boundMaterial = firstMaterial;
      }
      _setCull(pass, firstMaterial.data, mirrored: mirrored);
      final primitive = firstPrimitive;
      pass.setVertexBuffer(0, primitive.vertices.view());
      if (skinned) {
        pass
          ..setVertexBuffer(1, primitive.skin!.view())
          ..setVertexBuffer(
            2,
            device.frameData(_instances(list, start, end, skinned: true)),
          );
        if (uniformSkins) {
          pass.setUniforms(
            'Skin',
            device.frameData(_paletteBlock(first.skin!)),
          );
        }
        stats.skinnedInstances += count;
      } else {
        pass.setVertexBuffer(
          1,
          device.frameData(_instances(list, start, end, skinned: false)),
        );
      }
      pass
        ..setIndexBuffer(primitive.indices.view(), primitive.indexType)
        ..drawIndexed(primitive.indexCount, instances: count);
      stats
        ..drawCalls += 1
        ..instances += count
        ..triangles += primitive.indexCount ~/ 3 * count;
      start = end;
    }
  }

  void _bindMaterial(
    GpuPass pass,
    GpuPipeline lit,
    GpuMaterial material, {
    required bool transparent,
  }) {
    final uniforms = _materialUniforms[material] ??= _materialBuffer(
      lit,
      material,
    );
    pass
      ..setUniforms('Material', uniforms.view())
      ..setBlend(transparent ? GpuBlend.alpha : GpuBlend.off);
    for (var i = 0; i < GpuMaterial.textureNames.length; i++) {
      final (texture, sampler) = material.textures[i];
      pass.setTexture(GpuMaterial.textureNames[i], texture, sampler: sampler);
    }
  }

  /// Which faces [data]'s draws skip, and which way their front faces wind:
  /// a mirrored transform turns the winding round (and with it which face
  /// a double-sided material lights as its front).
  void _setCull(GpuPass pass, Material3DData data, {required bool mirrored}) =>
      pass.setCull(
        data.doubleSided ? GpuCull.none : GpuCull.back,
        frontClockwise: ClipFixup.frontFaceIsClockwise != mirrored,
      );

  /// The instances [start] to [end] of [list] as one per-instance buffer:
  /// each a model matrix and a normal matrix (and, [skinned], where its
  /// palette starts).
  ByteData _instances(
    List<_Draw> list,
    int start,
    int end, {
    required bool skinned,
  }) {
    final count = end - start;
    final stride = skinned ? kSkinnedInstanceFloats : kBatchInstanceFloats;
    if (_instanceData.length < count * stride) {
      _instanceData = Float32List(count * stride * 2);
    }
    final out = _instanceData;
    for (var i = 0; i < count; i++) {
      final instance = list[start + i].$3;
      _writeInstance(
        out,
        i * stride,
        instance.world,
        skinned ? instance.skin : null,
      );
      // normal_0.w, which the normal matrix leaves free: the level of
      // detail's screen-door fade (lit shaders read it, shadows ignore it)
      out[i * stride + 19] = instance.lodFade;
    }
    return out.buffer.asByteData(0, count * stride * 4);
  }

  /// One instance at [world] into [out] at [o]: [kBatchInstanceFloats]
  /// floats, then, for a [skin], where its palette starts in the frame's
  /// joint texture ([kSkinnedInstanceFloats] in all).
  void _writeInstance(
    Float32List out,
    int o,
    Matrix4 world,
    SkinPalette? skin,
  ) {
    InstanceBatch.writeInstance(out, o, world);
    if (skin == null) return;
    out[o + 28] = skinning == SkinningMode.texture
        ? (_paletteTexels[skin] ?? 0).toDouble()
        : 0;
    out[o + 29] = 0;
    out[o + 30] = 0;
    out[o + 31] = 0;
  }
}

/// Whether [batch]'s nearest point is within its reach of the camera.
bool _withinReach(InstanceBatch batch, Render3DView view) {
  final reach = batch.maxDistance;
  if (!reach.isFinite) return true;
  final b = batch.bounds, c = view.cameraPosition;
  double gap(double v, double lo, double hi) =>
      v < lo ? lo - v : (v > hi ? v - hi : 0);
  final dx = gap(c.x, b.min.x, b.max.x);
  final dy = gap(c.y, b.min.y, b.max.y);
  final dz = gap(c.z, b.min.z, b.max.z);
  return dx * dx + dy * dy + dz * dz <= reach * reach;
}
