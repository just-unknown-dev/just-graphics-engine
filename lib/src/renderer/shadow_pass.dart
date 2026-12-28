part of 'renderer_3d.dart';

/// The sun's shadow maps for one view: a square each of one atlas.
final class _SunMaps {
  /// How each square was looked through when it was last drawn.
  final List<ShadowFit> fits = [for (var i = 0; i < 4; i++) ShadowFit()];

  /// The view depth each cascade ends at.
  final Float64List ends = Float64List(4);

  /// Which are drawn this frame, by their bits.
  int fresh = 0;

  /// The atlas, where some squares are kept from frame to frame; else each
  /// frame has one from the pool.
  GpuTexture? kept;

  /// Which squares of [kept] hold a map, by their bits.
  int held = 0;

  /// Frames drawn, to take turns by.
  int turn = 0;
}

/// The sun's shadow maps: placing the cascades, gathering what casts into
/// each, and drawing it — alpha-masked casters cut out as they are drawn.
extension _ShadowPass on Renderer3D {
  /// Places this frame's cascades ([_cascades] of [_sun]'s) for [surface]'s
  /// view and gathers the casters of those to draw.
  void _fitShadows(Render3DScene scene, Render3DView view, GpuSurface surface) {
    final sun = scene.sun;
    _cascades = 0;
    for (final list in _casters) {
      list.clear();
    }
    for (final list in _batchCasters) {
      list.clear();
    }
    if (!_depthMaps ||
        !shadows.enabled ||
        shadows.strength <= 0 ||
        !sun.enabled ||
        // Lines only: nothing to shadow.
        viewMode == Render3DViewMode.wireframe) {
      return;
    }
    final count = shadows.cascades.clamp(1, 4);
    // The far ones are drawn in turns, each view's own: so its atlas is
    // kept.
    final turns = count > 2 ? shadows.farFrames.clamp(1, 60) : 1;
    final maps = _sun = turns > 1
        ? (_keptSun[surface] ??= _SunMaps())
        : _sharedSun;
    if (turns == 1) _keptSun[surface] = null;
    final (across, down) = _sunSquares(count);
    final kept = maps.kept;
    if (kept != null &&
        (turns == 1 ||
            kept.desc.width != across * shadows.mapSize ||
            kept.desc.height != down * shadows.mapSize)) {
      maps
        ..kept = null
        ..held = 0;
    }
    maps
      ..fresh = 0
      ..turn += 1;
    final split = shadows.cascadeSplit.clamp(0.05, 0.95);
    var from = 0.0;
    final index = _indexOf(scene);
    for (var c = 0; c < count; c++) {
      final to = shadows.distance * math.pow(split, count - 1 - c);
      final far = turns > 1 && c >= 2;
      if (!_fitter.fit(
        view,
        sun.direction,
        shadows,
        _sunFit,
        from: from,
        to: to,
        spare: far ? 0.06 : 0,
      )) {
        break;
      }
      maps.ends[c] = to;
      _cascades = c + 1;
      from = to;
      if (far &&
          maps.held & (1 << c) != 0 &&
          (maps.turn + (c - 2) * (turns ~/ 2)) % turns != 0 &&
          maps.fits[c].covers(_sunFit)) {
        continue;
      }
      maps
        ..fits[c].setFrom(_sunFit)
        ..fresh |= 1 << c;
      stats.shadowCascades++;
      // What is smaller than its texels makes no shadow out there.
      final least = c == 0 ? 0.0 : _sunFit.texelSize * 1.5;
      _collectCasters(scene, index, view, _sunFit, _casters[c], least: least);
      _collectBatchCasters(scene, index, view, _sunFit, _batchCasters[c]);
    }
  }

  /// Squares across and down an atlas of [count] cascades.
  static (int, int) _sunSquares(int count) => switch (count) {
    1 => (1, 1),
    2 => (2, 1),
    _ => (2, 2),
  };

  /// The instances casting into [fit]'s shadow map, into [casters]:
  /// visible casters inside its box (what the scene's index finds there)
  /// at least [least] metres big, not skinned ones unless [posed] nor what
  /// moved within the last [rested] frames, by pipeline, then (masked casters)
  /// material, then mesh, so each run is one draw.
  void _collectCasters(
    Render3DScene scene,
    _SceneIndex index,
    Render3DView view,
    ShadowFit fit,
    _DrawQueue casters, {
    double least = 0,
    bool posed = true,
    int rested = 0,
    bool ground = false,
  }) {
    casters.clear();
    // Hands drawn through their own lens would cast from where the world's
    // lens never puts them: they are not in the index.
    void visit(MeshInstance instance, int _, bool inside) {
      if (!instance.visible) return;
      if (!instance.castShadows &&
          !(ground && _liesBelow(instance.bounds, view.cameraPosition.y))) {
        return;
      }
      if (!posed && _skinned(instance)) return;
      if (_lodFrame - instance.indexMoved < rested) return;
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
      if (least > 0) {
        final a = instance.bounds.min, b = instance.bounds.max;
        if (b.x - a.x < least && b.y - a.y < least && b.z - a.z < least) return;
      }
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

  /// Whether what fills [bounds] is ground to an eye at [height] (down): it
  /// lies flat and reaches below it. A dome of sky and a ceiling are not.
  static bool _liesBelow(Aabb3 bounds, double height) {
    final a = bounds.min, b = bounds.max;
    final wide = math.min(b.x - a.x, b.z - a.z);
    return b.y > height && b.y - a.y <= wide * 0.25;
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

  /// A depth buffer for one pass.
  GpuTexture _transientDepth(int width, int height) => targets.acquire(
    GpuTextureDesc(
      width: width,
      height: height,
      format: device.caps.depthFormat,
      storage: GpuStorage.transient,
      renderTarget: true,
      shaderRead: false,
    ),
  );

  /// Draws the cascades due this frame into the sun's atlas, and returns
  /// it.
  GpuTexture _sunShadowPass(GpuCommands commands, GpuTexture? joints) {
    final maps = _sun;
    final size = shadows.mapSize;
    final (across, down) = _sunSquares(_cascades);
    final keep = !identical(maps, _sharedSun);
    final desc = GpuTextureDesc(
      width: across * size,
      height: down * size,
      format: GpuFormat.r32f,
      renderTarget: true,
      kept: keep,
    );
    final atlas = keep
        ? maps.kept ??= device.createTexture(desc)
        : targets.acquire(desc);
    if (maps.fresh == 0) return atlas;
    final pass = commands.beginPass(
      GpuRenderTargets([
        GpuColorTarget(
          atlas,
          load: keep ? GpuLoad.load : GpuLoad.clear,
          clear: (1, 1, 1, 1),
        ),
      ], depth: GpuDepthTarget(_transientDepth(desc.width, desc.height))),
    );
    for (var c = 0; c < _cascades; c++) {
      if (maps.fresh & (1 << c) == 0) continue;
      final fit = maps.fits[c];
      pass.setRegion((c & 1) * size, (c >> 1) * size, size, size);
      if (keep) _wipeRegion(pass);
      ClipFixup.flipY(fit.projection, _gpuShadowProjection);
      _gpuShadowViewProjection.setProduct(_gpuShadowProjection, fit.view);
      _drawCasters(
        pass,
        joints,
        _gpuShadowViewProjection,
        _casters[c],
        _batchCasters[c],
        shadow: true,
      );
    }
    maps.held |= maps.fresh;
    return atlas;
  }

  /// Sets [pass]'s region as far as can be: nothing in it yet.
  void _wipeRegion(GpuPass pass) {
    pass
      ..setPipeline(_pipelines[Renderer3DPipelines.far])
      ..setVertexBuffer(0, _fullscreen.view())
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none)
      ..setBlend(GpuBlend.off)
      ..draw(3);
    stats
      ..drawCalls += 1
      ..shadowDrawCalls += 1;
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
    required Matrix4 view,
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
    final pass = commands.beginPass(
      GpuRenderTargets([
        GpuColorTarget(map, clear: (Renderer3D._farDepth, 0, 0, 1)),
      ], depth: GpuDepthTarget(_transientDepth(w, h), clearDepth: 0)),
    );
    _drawCasters(
      pass,
      joints,
      _gpuViewProjection,
      casters,
      batches,
      shadow: false,
      view: view,
    );
    return map;
  }

  /// Draws [casters] and [batchCasters] into [pass], seen through
  /// [viewProjection], each fragment's depth in its red channel: clip z in
  /// a shadow map, or metres along [view] ([shadow] false, reversed depth);
  /// or its dot with [written].
  void _drawCasters(
    GpuPass pass,
    GpuTexture? joints,
    Matrix4 viewProjection,
    _DrawQueue casters,
    List<_BatchDraw> batchCasters, {
    required bool shadow,
    Matrix4? view,
  }) {
    if (casters.isEmpty && batchCasters.isEmpty) return;
    final block = _pipelines[Renderer3DPipelines.shadow].uniformBlock(
      'Shadow',
    )!;
    final row = (view ?? viewProjection).storage;
    final w = _writers.of(block)
      ..matrix4(block.offsetOf('light_view_projection')!, viewProjection)
      ..vec4(block.offsetOf('depth')!, row[2], row[6], row[10], row[14]);
    _writeWind(w, block.offsetOf('wind')!, _wind);
    final shadowUniforms = device.frameData(w.bytes);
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
        ..setDepth(compare: shadow ? GpuCompare.less : GpuCompare.greater)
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
