part of 'renderer_3d.dart';

/// Projected decals ([Render3DScene.projectedDecals]): after the cut
/// decals, the back faces of their boxes in one instanced call, each
/// fragment rebuilding the point the scene drew there from its depth
/// (`_sceneDepthPass`, drawn at full size for them) and, where it lies in
/// a box, multiplying the decal's colour into what is there.
extension _ProjectedDecalPass on Renderer3D {
  /// Packs [scene]'s projected decals in view into [_projectedData]
  /// ([_projectedCount] of them) and widens the rectangle the scene's
  /// depth is drawn in ([_softX0] … [_softY1], clip space's −1..1) to hold
  /// them — starting it afresh unless [widen]. Whether there are any.
  bool _collectProjectedDecals(Render3DScene scene, {required bool widen}) {
    _projectedCount = 0;
    final m = _engineViewProjection.storage;
    var x0 = widen ? _softX0 : double.infinity;
    var y0 = widen ? _softY0 : double.infinity;
    var x1 = widen ? _softX1 : -double.infinity;
    var y1 = widen ? _softY1 : -double.infinity;
    var whole = false;
    for (final decal in scene.projectedDecals) {
      if (!decal.visible || decal.opacity <= 0) continue;
      if (!_frustum.intersectsAabb(decal.bounds)) continue;
      final need = (_projectedCount + 1) * kProjectedDecalFloats;
      if (_projectedData.length < need) {
        _projectedData = Float32List(need * 2)..setAll(0, _projectedData);
      }
      decal.writeInto(_projectedData, _projectedCount * kProjectedDecalFloats);
      _projectedCount++;
      if (whole) continue;
      // Where its box's corners land on screen.
      final b = decal.box.storage;
      for (var k = 0; k < 8; k++) {
        final sx = (k & 1) == 0 ? -0.5 : 0.5;
        final sy = (k & 2) == 0 ? -0.5 : 0.5;
        final sz = (k & 4) == 0 ? -0.5 : 0.5;
        final x = b[0] * sx + b[4] * sy + b[8] * sz + b[12];
        final y = b[1] * sx + b[5] * sy + b[9] * sz + b[13];
        final z = b[2] * sx + b[6] * sy + b[10] * sz + b[14];
        final cw = m[3] * x + m[7] * y + m[11] * z + m[15];
        if (cw <= 1e-4) {
          // Round the camera: anywhere on screen.
          whole = true;
          break;
        }
        final nx = (m[0] * x + m[4] * y + m[8] * z + m[12]) / cw;
        final ny = (m[1] * x + m[5] * y + m[9] * z + m[13]) / cw;
        x0 = math.min(x0, nx);
        x1 = math.max(x1, nx);
        y0 = math.min(y0, ny);
        y1 = math.max(y1, ny);
      }
    }
    if (_projectedCount == 0) return false;
    if (whole) {
      _softX0 = _softY0 = -1;
      _softX1 = _softY1 = 1;
      return true;
    }
    _softX0 = x0.clamp(-1.0, 1.0);
    _softX1 = x1.clamp(-1.0, 1.0);
    _softY0 = y0.clamp(-1.0, 1.0);
    _softY1 = y1.clamp(-1.0, 1.0);
    if (_softX1 <= _softX0 || _softY1 <= _softY0) {
      _projectedCount = 0;
      return false;
    }
    return true;
  }

  void _drawProjectedDecals(GpuPass pass, GpuTexture sceneDepth) {
    final count = _projectedCount;
    if (count == 0) return;
    final pipeline = _pipelines[Renderer3DPipelines.projectedDecal];
    final block = pipeline.uniformBlock('ProjectedDecals')!;
    _projectedInverse.setFrom(_gpuViewProjection);
    if (_projectedInverse.invert() == 0) return;
    final colour = decalTextures().$1;
    final v = _viewForParticles.storage;
    final w = _writers.of(block)
      ..matrix4(block.offsetOf('view_projection')!, _gpuViewProjection)
      ..matrix4(block.offsetOf('inverse_view_projection')!, _projectedInverse)
      ..vec4(block.offsetOf('options')!, _rawSrgb(colour) ? 1 : 0, 0, 0, 0)
      ..vec4(block.offsetOf('depth')!, v[2], v[6], v[10], v[14]);
    pass
      ..setPipeline(pipeline)
      ..setUniforms('ProjectedDecals', device.frameData(w.bytes))
      ..setTexture(
        'decal_texture',
        colour,
        sampler: GpuSampler.linearClamp,
      )
      ..setTexture('scene_depth', sceneDepth, sampler: GpuSampler.nearestClamp)
      // The boxes' far sides, whatever is in front of them: the camera
      // may stand inside one, and the depth read decides what is covered.
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.front, frontClockwise: ClipFixup.frontFaceIsClockwise)
      ..setBlend(GpuBlend.multiply)
      ..setVertexBuffer(0, _projectedBoxBuffer().view())
      ..setVertexBuffer(
        1,
        device.frameData(
          _projectedData.buffer.asByteData(
            0,
            count * kProjectedDecalFloats * 4,
          ),
        ),
      )
      ..draw(36, instances: count);
    stats
      ..drawCalls += 1
      ..projectedDecals += count;
  }

  /// The unit cube's 12 triangles, wound counter-clockwise seen from
  /// outside (as meshes are).
  GpuBuffer _projectedBoxBuffer() {
    final made = _projectedBox;
    if (made != null) return made;
    final out = Float32List(36 * 3);
    var o = 0;
    const ccw = [(-1, -1), (1, -1), (1, 1), (-1, -1), (1, 1), (-1, 1)];
    const cw = [(-1, -1), (1, 1), (1, -1), (-1, -1), (-1, 1), (1, 1)];
    for (var axis = 0; axis < 3; axis++) {
      // Axes i and j with i × j along this one.
      final i = (axis + 1) % 3, j = (axis + 2) % 3;
      for (final side in const [-1, 1]) {
        for (final (a, b) in side > 0 ? ccw : cw) {
          out[o + axis] = 0.5 * side;
          out[o + i] = 0.5 * a;
          out[o + j] = 0.5 * b;
          o += 3;
        }
      }
    }
    return _projectedBox = device.createBuffer(out.buffer.asByteData());
  }
}
