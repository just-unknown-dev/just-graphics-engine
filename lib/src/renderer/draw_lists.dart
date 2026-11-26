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

  /// Culls, keys and sorts the scene's instances.
  void _collect(Render3DScene scene, Render3DView view) {
    _opaque.clear();
    _transparent.clear();
    _viewmodelOpaque.clear();
    _viewmodelTransparent.clear();
    _materialIds.clear();
    _primitiveIds.clear();
    // Opaque draws go front to back in depth buckets over the first
    // kilometre: a hint for early depth rejection, nothing depends on it.
    const near = 0.0;
    const far = 1000.0;
    final eye = view.cameraPosition;
    for (final instance in scene.instances) {
      if (!instance.visible || instance.shadowOnly) continue;
      final bounds = instance.bounds;
      final viewmodel = instance.layer == MeshLayer.viewmodel;
      // Hands are held in view: their own lens decides what of them shows.
      if (!viewmodel && !_frustum.intersectsAabb(bounds)) {
        stats.culled++;
        continue;
      }
      final material = _materialId(instance.material);
      final mesh = _primitiveId(instance.primitive);
      final pipeline = _pipelineBits(instance);
      bounds.centerInto(_centre);
      final distance2 = _centre.distanceToSquared(eye);
      final data = instance.material.data;
      if (data.alphaMode == AlphaMode.blend) {
        (viewmodel ? _viewmodelTransparent : _transparent).add((
          SortKey.transparent(
            phase: 3,
            depth: 0,
            pipeline: pipeline,
            material: material,
            mesh: mesh,
          ),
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
    // Decals in the order given: a later one lies over an earlier.
    _decals.clear();
    for (final decal in scene.decals) {
      if (!decal.visible) continue;
      if (!_frustum.intersectsAabb(decal.bounds)) {
        stats.culled++;
        continue;
      }
      _decals.add((0, 0, decal));
      stats.decals++;
    }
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

  /// The batches seen from [view]: visible, in the frustum and within
  /// their reach, by material so each material is bound once.
  void _collectBatches(Render3DScene scene, Render3DView view) {
    _batches.clear();
    _streamedViews.clear();
    void add(InstanceBatch batch) {
      if (!batch.visible || batch.count == 0) return;
      if (!_frustum.intersectsAabb(batch.bounds) ||
          !_withinReach(batch, view)) {
        stats.culled += batch.count;
        return;
      }
      _batches.add(batch);
    }

    scene.batches.forEach(add);
    scene.particleMeshes.forEach(add);
    _batches.sort((a, b) {
      final m = _materialId(a.material).compareTo(_materialId(b.material));
      return m != 0
          ? m
          : _primitiveId(a.primitive).compareTo(_primitiveId(b.primitive));
    });
  }

  /// The batches casting into [fit]'s shadow map, into [casters].
  void _collectBatchCasters(
    Render3DScene scene,
    Render3DView view,
    ShadowFit fit,
    List<InstanceBatch> casters,
  ) {
    void add(InstanceBatch batch) {
      if (!batch.visible || !batch.castShadows || batch.count == 0) return;
      if (!_withinReach(batch, view)) return;
      if (!fit.frustum.intersectsAabb(batch.bounds)) return;
      casters.add(batch);
      stats.shadowCasters += batch.count;
    }

    scene.batches.forEach(add);
    scene.particleMeshes.forEach(add);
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

  /// Draws the batches collected for this frame, each in one call.
  void _drawBatches(GpuPass pass, _LitBindings bindings) {
    if (_batches.isEmpty) return;
    final lit = _pipelines[Renderer3DPipelines.lit];
    _bindLit(pass, false, bindings, transparent: false);
    GpuMaterial? bound;
    for (final batch in _batches) {
      if (!identical(bound, batch.material)) {
        _bindMaterial(pass, lit, batch.material, transparent: false);
        bound = batch.material;
      }
      _setCull(pass, batch.material.data, mirrored: batch.mirrored);
      final primitive = batch.primitive;
      pass
        ..setVertexBuffer(0, primitive.vertices.view())
        ..setVertexBuffer(1, _batchBuffer(batch))
        ..setIndexBuffer(primitive.indices.view(), primitive.indexType)
        ..drawIndexed(primitive.indexCount, instances: batch.count);
      stats
        ..drawCalls += 1
        ..batches += 1
        ..instances += batch.count
        ..triangles += primitive.indexCount ~/ 3 * batch.count;
    }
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
      final skinned = _skinned(first);
      final mirrored = InstanceBatch.isMirrored(first.world);
      var end = start + 1;
      if (!transparent && !(skinned && uniformSkins)) {
        while (end < list.length) {
          final next = list[end].$3;
          if (!identical(next.primitive, first.primitive) ||
              !identical(next.material, first.material) ||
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
      if (!identical(boundMaterial, first.material)) {
        _bindMaterial(pass, lit, first.material, transparent: transparent);
        boundMaterial = first.material;
      }
      _setCull(pass, first.material.data, mirrored: mirrored);
      final primitive = first.primitive;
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
      material.data,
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
