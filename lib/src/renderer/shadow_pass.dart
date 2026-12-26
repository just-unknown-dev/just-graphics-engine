part of 'renderer_3d.dart';

/// The sun's shadow maps: placing the cascades, gathering what casts into
/// each, and drawing it — alpha-masked casters cut out as they are drawn.
extension _ShadowPass on Renderer3D {
  /// Places this frame's cascades ([_cascades] of [_shadowFits]) and
  /// gathers the casters of each.
  void _fitShadows(Render3DScene scene, Render3DView view) {
    final sun = scene.sun;
    _cascades = 0;
    if (_depthMaps && shadows.enabled && shadows.strength > 0 && sun.enabled) {
      final count = shadows.cascades.clamp(1, 2);
      _cascadeSplit = shadows.distance * shadows.cascadeSplit.clamp(0.05, 0.95);
      if (_fitter.fit(
        view,
        sun.direction,
        shadows,
        _shadowFits[0],
        to: count == 2 ? _cascadeSplit : null,
      )) {
        _cascades = 1;
        if (count == 2 &&
            _fitter.fit(
              view,
              sun.direction,
              shadows,
              _shadowFits[1],
              from: _cascadeSplit,
            )) {
          _cascades = 2;
        }
      }
    }
    // Lines only: nothing to shadow.
    if (viewMode == Render3DViewMode.wireframe) _cascades = 0;
    for (final list in _casters) {
      list.clear();
    }
    for (final list in _batchCasters) {
      list.clear();
    }
    final index = _indexOf(scene);
    for (var c = 0; c < _cascades; c++) {
      _collectCasters(scene, index, view, _shadowFits[c], _casters[c]);
      _collectBatchCasters(scene, index, view, _shadowFits[c], _batchCasters[c]);
    }
  }

  /// The instances casting into [fit]'s shadow map, into [casters]:
  /// visible casters inside the sun's box (what the scene's index finds
  /// there), by pipeline, then (masked casters) material, then mesh, so
  /// each run is one draw.
  void _collectCasters(
    Render3DScene scene,
    _SceneIndex index,
    Render3DView view,
    ShadowFit fit,
    _DrawQueue casters,
  ) {
    // Hands drawn through their own lens would cast from where the world's
    // lens never puts them: they are not in the index.
    void visit(MeshInstance instance, int _, bool inside) {
      if (!instance.visible || !instance.castShadows) return;
      // its HLOD cluster's proxy casts for it
      if (instance.hlodFrame == _lodFrame && instance.hlodHidden) return;
      final alpha = instance.material.data.alphaMode;
      if (alpha == AlphaMode.blend) return;
      // A model's shadow: none when it is culled, far or small; else drawn
      // a level coarser than the model is.
      final group = instance.lod;
      GpuPrimitive? caster = instance.primitive;
      if (group != null) {
        if (instance.stillOwner != null) _pickStill(group, view);
        final level = group.shadowLevel(lod);
        caster = level < 0 ? null : instance.primitive.atLevel(level);
        if (caster == null) {
          stats.lodShadowsDropped++;
          return;
        }
      }
      instance.lodShadow = identical(caster, instance.primitive) ? null : caster;
      if (!inside && !fit.frustum.intersectsAabb(instance.bounds)) return;
      final masked = alpha == AlphaMode.mask;
      casters.add(
        SortKey.opaque(
          phase: 1,
          pipeline: _pipelineBits(instance, masked: masked),
          material: masked ? _materialId(instance.material) : 0,
          mesh: _primitiveId(caster),
          depth: 0,
        ),
        0.0,
        instance,
      );
    }

    index.instances.queryFrustum(fit.frustum, visit);
    scene.stills.queryFrustum(fit.frustum, visit);
    casters.sortByKey();
    stats.shadowCasters += casters.length;
  }

  GpuPipeline _shadowPipeline({required bool skinned, required bool masked}) {
    final uniformSkins = skinning == SkinningMode.uniforms;
    return _pipelines[switch ((skinned, uniformSkins, masked)) {
      (false, _, false) => Renderer3DPipelines.shadow,
      (false, _, true) => Renderer3DPipelines.shadowMasked,
      (true, false, false) => Renderer3DPipelines.shadowSkinned,
      (true, false, true) => Renderer3DPipelines.shadowSkinnedMasked,
      (true, true, false) => Renderer3DPipelines.shadowSkinnedUniform,
      (true, true, true) => Renderer3DPipelines.shadowSkinnedUniformMasked,
    }];
  }

  /// Draws [casters] and [batchCasters] into a fresh shadow map placed by
  /// [fit] and returns it.
  GpuTexture _shadowPass(
    GpuCommands commands,
    GpuTexture? joints,
    ShadowFit fit,
    _DrawQueue casters,
    List<_BatchDraw> batchCasters,
  ) {
    final size = shadows.mapSize;
    final map = targets.acquire(
      GpuTextureDesc(
        width: size,
        height: size,
        format: GpuFormat.r32f,
        renderTarget: true,
      ),
    );
    final depth = targets.acquire(
      GpuTextureDesc(
        width: size,
        height: size,
        format: device.caps.depthFormat,
        storage: GpuStorage.transient,
        renderTarget: true,
        shaderRead: false,
      ),
    );
    ClipFixup.flipY(fit.projection, _gpuShadowProjection);
    _gpuShadowViewProjection.setProduct(_gpuShadowProjection, fit.view);
    _drawDepths(
      commands,
      joints,
      map,
      depth,
      _gpuShadowViewProjection,
      casters,
      batchCasters,
      clear: 1,
      shadow: true,
    );
    return map;
  }

  /// The scene's depth seen from the camera, for soft particles: what the
  /// opaque draws and batches of this frame cover, as the clip z the
  /// camera sees there, at [softParticleScale] of [width] × [height] —
  /// drawn as shadow casters are, into an `r32f` colour target.
  GpuTexture _sceneDepthPass(
    GpuCommands commands,
    GpuTexture? joints,
    int width,
    int height, {
    required double scale,
  }) {
    scale = scale.clamp(0.125, 1.0);
    final w = math.max(1, (width * scale).round());
    final h = math.max(1, (height * scale).round());
    final map = targets.acquire(
      GpuTextureDesc(
        width: w,
        height: h,
        format: GpuFormat.r32f,
        renderTarget: true,
      ),
    );
    final depth = targets.acquire(
      GpuTextureDesc(
        width: w,
        height: h,
        format: device.caps.depthFormat,
        storage: GpuStorage.transient,
        renderTarget: true,
        shaderRead: false,
      ),
    );
    // Only what lies behind the soft particles and projected decals: the
    // opaque draws and batches within the frustum cut down to the
    // rectangle round them.
    var casters = _opaque;
    var batches = _batches;
    final whole =
        _softX0 <= -0.98 &&
        _softX1 >= 0.98 &&
        _softY0 <= -0.98 &&
        _softY1 >= 0.98;
    if (!whole) {
      final sx = 2 / (_softX1 - _softX0), sy = 2 / (_softY1 - _softY0);
      _softCrop.setIdentity();
      _softCrop.storage
        ..[0] = sx
        ..[5] = sy
        ..[12] = -(_softX1 + _softX0) / (_softX1 - _softX0)
        ..[13] = -(_softY1 + _softY0) / (_softY1 - _softY0);
      _softViewProjection.setProduct(_softCrop, _engineViewProjection);
      _softFrustum.setFromViewProjection(_softViewProjection);
      _softCasters.clear();
      _softBatches.clear();
      for (var i = 0; i < _opaque.length; i++) {
        if (_softFrustum.intersectsAabb(_opaque[i].bounds)) {
          _softCasters.addFrom(_opaque, i);
        }
      }
      for (final draw in _batches) {
        if (_softFrustum.intersectsAabb(draw.batch.bounds)) {
          _softBatches.add(draw);
        }
      }
      casters = _softCasters;
      batches = _softBatches;
    }
    _drawDepths(
      commands,
      joints,
      map,
      depth,
      _gpuViewProjection,
      casters,
      batches,
      clear: Renderer3D._farDepth,
      shadow: false,
    );
    return map;
  }

  /// Draws [casters] and [batchCasters] into [map] (cleared to [clear]),
  /// each fragment's clip z through [viewProjection] in its red channel —
  /// the sun's shadow map, or the camera's depth ([shadow] false).
  void _drawDepths(
    GpuCommands commands,
    GpuTexture? joints,
    GpuTexture map,
    GpuTexture depth,
    Matrix4 viewProjection,
    _DrawQueue casters,
    List<_BatchDraw> batchCasters, {
    required double clear,
    required bool shadow,
  }) {
    final block = _pipelines[Renderer3DPipelines.shadow].uniformBlock(
      'Shadow',
    )!;
    final shadowUniforms = device.frameData(
      (_writers.of(block)
            ..matrix4(block.offsetOf('light_view_projection')!, viewProjection))
          .bytes,
    );
    final pass = commands.beginPass(
      GpuRenderTargets([
        GpuColorTarget(map, clear: (clear, clear, clear, 1.0)),
      ], depth: GpuDepthTarget(depth)),
    );
    void counted() {
      stats.drawCalls += 1;
      if (shadow) {
        stats.shadowDrawCalls += 1;
      } else {
        stats.depthDrawCalls += 1;
      }
    }

    final uniformSkins = skinning == SkinningMode.uniforms;
    final instances = _instancesOf(casters);

    // The level of detail a shadow is drawn at; the camera's depth, as what
    // is seen there is drawn.
    GpuPrimitive shapeOf(MeshInstance i) =>
        (shadow ? i.lodShadow : i.lodDrawn) ?? i.primitive;

    // Switches to the pipeline of [skinned], [masked] draws when it isn't
    // the one bound.
    int? bound;
    GpuMaterial? boundMask;
    void use({required bool skinned, required bool masked}) {
      final kind = (skinned ? 1 : 0) | (masked ? 2 : 0);
      if (kind == bound) return;
      bound = kind;
      boundMask = null;
      pass
        ..setPipeline(_shadowPipeline(skinned: skinned, masked: masked))
        ..setUniforms('Shadow', shadowUniforms)
        ..setDepth()
        ..setCull(GpuCull.none)
        ..setBlend(GpuBlend.off);
      if (skinned && !uniformSkins) {
        pass.setTexture(
          'joint_texture',
          joints!,
          sampler: GpuSampler.nearestClamp,
          vertexStage: true,
        );
      }
    }

    void mask(GpuMaterial material) {
      if (identical(boundMask, material)) return;
      boundMask = material;
      _bindShadowMask(pass, material);
    }

    var start = 0;
    while (start < casters.length) {
      final first = casters[start];
      final skinned = _skinned(first);
      final masked = first.material.data.alphaMode == AlphaMode.mask;
      final primitive = shapeOf(first);
      var end = start + 1;
      if (!(skinned && uniformSkins)) {
        while (end < casters.length) {
          final next = casters[end];
          if (!identical(shapeOf(next), primitive) ||
              _skinned(next) != skinned ||
              (next.material.data.alphaMode == AlphaMode.mask) != masked ||
              (masked && !identical(next.material, first.material))) {
            break;
          }
          end++;
        }
      }
      use(skinned: skinned, masked: masked);
      if (masked) mask(first.material);
      pass.setVertexBuffer(0, primitive.vertices.view());
      if (skinned) {
        pass
          ..setVertexBuffer(1, primitive.skin!.view())
          ..setVertexBuffer(2, instances.next(end - start, skinned: true));
        if (uniformSkins) {
          pass.setUniforms(
            'Skin',
            device.frameData(_paletteBlock(first.skin!)),
          );
        }
      } else {
        pass.setVertexBuffer(
          1,
          instances.next(end - start, skinned: false),
        );
      }
      pass
        ..setIndexBuffer(primitive.indices.view(), primitive.indexType)
        ..drawIndexed(primitive.indexCount, instances: end - start);
      counted();
      start = end;
    }
    for (final draw in batchCasters) {
      final masked = draw.material.data.alphaMode == AlphaMode.mask;
      use(skinned: false, masked: masked);
      if (masked) mask(draw.material);
      final primitive = draw.primitive;
      pass
        ..setVertexBuffer(0, primitive.vertices.view())
        ..setVertexBuffer(1, _drawBuffer(draw))
        ..setIndexBuffer(primitive.indices.view(), primitive.indexType)
        ..drawIndexed(primitive.indexCount, instances: draw.count);
      counted();
    }
  }

  /// Binds what an alpha-masked caster is cut out by: [material]'s base
  /// colour texture and alpha, its cutoff and its texture transform.
  void _bindShadowMask(GpuPass pass, GpuMaterial material) {
    final block = _pipelines[Renderer3DPipelines.shadowMasked].uniformBlock(
      'ShadowMask',
    )!;
    final data = material.data;
    final ref = _textureTransformOf(data);
    final w = _writers.of(block)
      ..vec4(
        block.offsetOf('uv_transform')!,
        ref.offset.$1,
        ref.offset.$2,
        ref.scale.$1,
        ref.scale.$2,
      )
      ..vec4(
        block.offsetOf('options')!,
        data.alphaCutoff,
        data.baseColor.$4,
        ref.rotation,
        0,
      );
    final (texture, sampler) = material.textures[0];
    pass
      ..setUniforms('ShadowMask', device.frameData(w.bytes))
      ..setTexture('base_color_texture', texture, sampler: sampler);
  }
}
