part of 'renderer_3d.dart';

/// Particles ([Render3DScene.particles]) and their trails
/// ([Render3DScene.ribbons]): after the transparent meshes, the trails
/// first (one call each), then the particles (one instanced call of quads
/// built in the vertex shader each), blended premultiplied, tested against
/// the depth and not writing it. Soft particles fade against [sceneDepth]
/// when it is given (`_sceneDepthPass`).
extension _ParticlePass on Renderer3D {
  /// Whether [scene] has a soft particle to draw, one the scene's depth is
  /// drawn for — and where on screen they all are: the rectangle round
  /// them ([_softX0] … [_softY1], in clip space's −1..1), so the depth pass
  /// draws only what lies behind them.
  bool _wantsSceneDepth(Render3DScene scene, Render3DView view) {
    final m = _engineViewProjection.storage;
    final p = view.projection.storage;
    // How far a metre across reaches on screen, at one metre away (or
    // anywhere, looking straight on).
    final lens = math.max(p[0].abs(), p[5].abs());
    final perspective = p[11] != 0;
    var x0 = double.infinity, y0 = double.infinity;
    var x1 = -double.infinity, y1 = -double.infinity;
    var any = false;
    for (final draw in scene.particles) {
      if (!draw.soft || draw.count == 0) continue;
      final d = draw.data;
      for (var i = 0; i < draw.count; i++) {
        final o = i * kParticleFloats;
        if (d[o + 18] <= 0) continue;
        any = true;
        final x = d[o], y = d[o + 1], z = d[o + 2];
        // As far as its quad reaches from its centre, its tail too.
        var reach = 0.5 * (d[o + 3] + d[o + 7]);
        if (d[o + 17] > 0.5 && d[o + 17] < 1.5) {
          final ax = d[o + 4], ay = d[o + 5], az = d[o + 6];
          reach += math.sqrt(ax * ax + ay * ay + az * az);
        }
        final cx = m[0] * x + m[4] * y + m[8] * z + m[12];
        final cy = m[1] * x + m[5] * y + m[9] * z + m[13];
        final cw = m[3] * x + m[7] * y + m[11] * z + m[15];
        if (perspective && cw <= reach + 1e-3) {
          // Round the camera: anywhere on screen.
          _softX0 = _softY0 = -1;
          _softX1 = _softY1 = 1;
          return true;
        }
        final r = reach * lens / (perspective ? cw - reach : 1);
        final nx = cx / cw, ny = cy / cw;
        x0 = math.min(x0, nx - r);
        x1 = math.max(x1, nx + r);
        y0 = math.min(y0, ny - r);
        y1 = math.max(y1, ny + r);
      }
    }
    _softX0 = x0.clamp(-1.0, 1.0);
    _softX1 = x1.clamp(-1.0, 1.0);
    _softY0 = y0.clamp(-1.0, 1.0);
    _softY1 = y1.clamp(-1.0, 1.0);
    return any && _softX1 > _softX0 && _softY1 > _softY0;
  }

  void _drawParticles(
    GpuPass pass,
    Render3DScene scene,
    GpuBufferView frame,
    GpuTexture? sceneDepth,
  ) {
    var anyQuads = false, anyRibbons = false;
    for (final draw in scene.particles) {
      if (draw.count > 0) {
        anyQuads = true;
        break;
      }
    }
    for (final draw in scene.ribbons) {
      if (draw.vertexCount >= 3) {
        anyRibbons = true;
        break;
      }
    }
    if (!anyQuads && !anyRibbons) return;
    final atlas = _particleAtlasTexture();
    final block = _pipelines[Renderer3DPipelines.particle].uniformBlock(
      'Particles',
    )!;
    // The camera's x and y axes in the world: the view's rotation rows;
    // and how many metres along the view a unit of clip z is, for soft
    // particles (clip z grows with distance; the camera's forward is the
    // view's third row, either way round).
    final v = _viewForParticles.storage;
    final m = _gpuViewProjection.storage;
    final perMetre = (m[2] * v[2] + m[6] * v[6] + m[10] * v[10]).abs();
    final soft = sceneDepth != null && perMetre > 1e-12;
    final w = _writers.of(block)
      ..vec4(block.offsetOf('camera_right')!, v[0], v[4], v[8], 0)
      ..vec4(block.offsetOf('camera_y')!, v[1], v[5], v[9], 0)
      ..vec4(
        block.offsetOf('options')!,
        soft ? 1 : 0,
        soft ? 1 / perMetre : 0,
        0,
        0,
      );
    final particleUniforms = device.frameData(w.bytes);
    // the same for a texture the shader decodes itself, made when one is
    // drawn
    GpuBufferView? rawUniforms;
    GpuBufferView uniformsFor(GpuTexture texture) {
      if (!_rawSrgb(texture)) return particleUniforms;
      return rawUniforms ??= device.frameData(
        (_writers.of(block)
              ..vec4(block.offsetOf('camera_right')!, v[0], v[4], v[8], 0)
              ..vec4(block.offsetOf('camera_y')!, v[1], v[5], v[9], 0)
              ..vec4(
                block.offsetOf('options')!,
                soft ? 1 : 0,
                soft ? 1 / perMetre : 0,
                1,
                0,
              ))
            .bytes,
      );
    }

    final depth = sceneDepth ?? defaults.white;

    // Binds what both pipelines share once [pipeline] is set.
    void shared() {
      pass
        ..setUniforms('Frame', frame)
        ..setUniforms('Particles', particleUniforms)
        ..setTexture('scene_depth', depth, sampler: GpuSampler.nearestClamp)
        ..setDepth(write: false, compare: GpuCompare.lessEqual)
        ..setCull(GpuCull.none)
        ..setBlend(GpuBlend.premultiplied);
    }

    if (anyRibbons) {
      pass.setPipeline(_pipelines[Renderer3DPipelines.ribbon]);
      shared();
      for (final draw in scene.ribbons) {
        final vertices = draw.vertexCount - draw.vertexCount % 3;
        if (vertices < 3) continue;
        final texture = draw.texture ?? atlas;
        pass
          ..setUniforms('Particles', uniformsFor(texture))
          ..setTexture(
            'particle_texture',
            texture,
            sampler: GpuSampler.linearClamp,
          )
          ..setVertexBuffer(
            0,
            device.frameData(
              draw.data.buffer.asByteData(
                draw.data.offsetInBytes,
                vertices * kRibbonVertexFloats * 4,
              ),
            ),
          )
          ..draw(vertices);
        stats
          ..drawCalls += 1
          ..ribbonTriangles += vertices ~/ 3;
      }
    }

    if (!anyQuads) return;
    pass
      ..setPipeline(_pipelines[Renderer3DPipelines.particle])
      ..setVertexBuffer(0, _particleQuadBuffer().view());
    shared();
    for (final draw in scene.particles) {
      final count = draw.count;
      if (count <= 0) continue;
      final texture = draw.texture ?? atlas;
      pass
        ..setUniforms('Particles', uniformsFor(texture))
        ..setTexture(
          'particle_texture',
          texture,
          sampler: GpuSampler.linearClamp,
        )
        ..setVertexBuffer(
          1,
          device.frameData(
            draw.data.buffer.asByteData(
              draw.data.offsetInBytes,
              count * kParticleFloats * 4,
            ),
          ),
        )
        ..draw(6, instances: count);
      stats.drawCalls++;
      stats.particles += count;
    }
  }
}
