part of 'renderer_3d.dart';

/// What moved between two frames: the instances that did, and the pass
/// that draws them once more to tell how far.
extension _VelocityPass on Renderer3D {
  /// Notes where every instance in view that may move is, and picks those
  /// that moved enough since the frame before to be seen to.
  void _findMovers(Render3DView view, _ViewPast past, int height) {
    _movers.clear();
    final drawn = _movesFrame;
    final eye = view.cameraPosition;
    // Pixels a metre covers a metre away.
    final focal = view.projection.storage[5].abs() * height * 0.5;
    final tell = past.known && past.sameWorld;
    for (var i = 0; i < _opaque.length; i++) {
      final instance = _opaque[i];
      if (instance.stillOwner != null) continue;
      final motion = instance.motion ??= InstanceMotion();
      final skin = _skinned(instance) ? instance.skin : null;
      skin?.noteMotion(drawn);
      motion.note(instance, drawn);
      if (!tell) continue;
      if (skin == null && !motion.moved) continue;
      final box = instance.bounds;
      final dx = box.max.x - box.min.x;
      final dy = box.max.y - box.min.y;
      final dz = box.max.z - box.min.z;
      final radius = math.sqrt(dx * dx + dy * dy + dz * dz) / 2;
      box.centerInto(_centre);
      final away = math.max(
        math.sqrt(_centre.distanceToSquared(eye)) - radius,
        0.3,
      );
      if (skin != null && radius * focal / away > 12) {
        _movers.add(instance);
      } else if (motion.travel(radius) * focal / away > 0.3) {
        _movers.add(instance);
      }
    }
  }

  /// Draws [_movers] into a picture of how each pixel moved, [width] ×
  /// [height]; null when nothing did.
  GpuTexture? _velocityPass(
    GpuCommands commands,
    Render3DView view,
    _ViewPast past,
    GpuTexture? joints,
    int width,
    int height,
  ) {
    if (_movers.isEmpty) return null;
    final picture = targets.acquire(
      GpuTextureDesc(
        width: width,
        height: height,
        format: GpuFormat.rgba16f,
        renderTarget: true,
      ),
    );
    final pass = commands.beginPass(
      GpuRenderTargets(
        [GpuColorTarget(picture, clear: (0, 0, 0, 0))],
        depth: GpuDepthTarget(_transientDepth(width, height), clearDepth: 0),
      ),
    );
    final plainPipeline = _pipelines[Renderer3DPipelines.velocity];
    final block = plainPipeline.uniformBlock('Velocity')!;
    final v = view.view.storage;
    final uniforms = device.frameData(
      (_writers.of(block)
            ..matrix4(block.offsetOf('view_projection')!, _gpuViewProjection)
            ..matrix4(block.offsetOf('now')!, _engineViewProjection)
            ..matrix4(block.offsetOf('before')!, past.viewProjection)
            ..vec4(block.offsetOf('depth')!, v[2], v[6], v[10], v[14]))
          .bytes,
    );
    // Palettes in a uniform block: only the whole body's movement is told.
    final posed = skinning == SkinningMode.texture;
    bool? bound;
    var start = 0;
    while (start < _movers.length) {
      final first = _movers[start];
      final primitive = first.lodDrawn ?? first.primitive;
      final skinned = posed && _skinned(first);
      if (!posed && _skinned(first)) {
        start++;
        continue;
      }
      var end = start + 1;
      while (end < _movers.length &&
          identical(
            _movers[end].lodDrawn ?? _movers[end].primitive,
            primitive,
          ) &&
          (posed && _skinned(_movers[end])) == skinned) {
        end++;
      }
      final count = end - start;
      final floats = skinned ? kSkinnedVelocityFloats : kVelocityFloats;
      if (_velocityData.length < count * floats) {
        _velocityData = Float32List(count * floats * 2);
      }
      for (var i = 0; i < count; i++) {
        final instance = _movers[start + i];
        final o = i * floats;
        _velocityData
          ..setRange(o, o + 16, instance.world.storage)
          ..setRange(o + 16, o + 32, instance.motion!.before.storage);
        if (skinned) {
          final skin = instance.skin!;
          final now = _paletteTexels[skin] ?? 0;
          _velocityData[o + 32] = now.toDouble();
          _velocityData[o + 33] = (_previousTexels[skin] ?? now).toDouble();
          _velocityData[o + 34] = _velocityData[o + 35] = 0;
        }
      }
      if (bound != skinned) {
        bound = skinned;
        pass
          ..setPipeline(
            skinned
                ? _pipelines[Renderer3DPipelines.velocitySkinned]
                : plainPipeline,
          )
          ..setUniforms('Velocity', uniforms)
          ..setDepth(compare: GpuCompare.greater)
          ..setCull(GpuCull.none)
          ..setBlend(GpuBlend.off);
        if (skinned) {
          pass.setTexture(
            'joint_texture',
            joints!,
            sampler: GpuSampler.nearestClamp,
            vertexStage: true,
          );
        }
      }
      final data = device.frameData(
        _velocityData.buffer.asByteData(0, count * floats * 4),
      );
      pass.setVertexBuffer(0, primitive.vertices.view());
      if (skinned) {
        pass
          ..setVertexBuffer(1, primitive.skin!.view())
          ..setVertexBuffer(2, data);
      } else {
        pass.setVertexBuffer(1, data);
      }
      pass
        ..setIndexBuffer(primitive.indices.view(), primitive.indexType)
        ..drawIndexed(primitive.indexCount, instances: count);
      stats
        ..drawCalls += 1
        ..velocityDrawCalls += 1;
      start = end;
    }
    return picture;
  }
}
