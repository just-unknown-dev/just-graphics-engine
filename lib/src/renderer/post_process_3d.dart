part of 'renderer_3d.dart';

/// After the scene, in HDR: bloom, tonemapping to the display, and FXAA.
extension _PostProcess on Renderer3D {
  /// Tonemaps [hdr] (with its bloom) into [target]; with [Renderer3D.fxaa]
  /// first into an image of its own, then smoothed into [target].
  void _postProcess(
    GpuCommands commands,
    GpuSurfaceFrame target,
    GpuTexture hdr,
    Environment env,
    int width,
    int height,
  ) {
    final glow = bloom.enabled && bloom.intensity > 0
        ? _bloom(commands, hdr, width, height)
        : null;
    final smooth = fxaa;
    final surfaceEncodes = target.texture.desc.format.isSrgb;
    // With FXAA, tonemap into a display-encoded image first.
    final toned = smooth
        ? targets.acquire(
            GpuTextureDesc(width: width, height: height, renderTarget: true),
          )
        : target.texture;
    final tonemap = _pipelines[Renderer3DPipelines.tonemap];
    final block = tonemap.uniformBlock('Tonemap')!;
    final w = _writers.of(block)
      ..vec4(
        block.offsetOf('options')!,
        env.exposure,
        smooth || !surfaceEncodes ? 1 : 0,
        glow == null ? 0 : bloom.intensity,
        0,
      );
    commands.beginPass(
        GpuRenderTargets([GpuColorTarget(toned, load: GpuLoad.dontCare)]),
      )
      ..setPipeline(tonemap)
      ..setUniforms('Tonemap', device.frameData(w.bytes))
      ..setTexture('hdr_texture', hdr, sampler: GpuSampler.nearestClamp)
      ..setTexture(
        'bloom_texture',
        glow ?? defaults.black,
        sampler: GpuSampler.linearClamp,
      )
      ..setVertexBuffer(0, _fullscreen.view())
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none)
      ..draw(3);
    stats.drawCalls++;
    if (!smooth) return;
    final fx = _pipelines[Renderer3DPipelines.fxaa];
    final fb = fx.uniformBlock('Fxaa')!;
    final f = _writers.of(fb)
      ..vec4(
        fb.offsetOf('texel')!,
        1 / width,
        1 / height,
        surfaceEncodes ? 1 : 0,
        0,
      );
    commands.beginPass(
        GpuRenderTargets([
          GpuColorTarget(target.texture, load: GpuLoad.dontCare),
        ]),
      )
      ..setPipeline(fx)
      ..setUniforms('Fxaa', device.frameData(f.bytes))
      ..setTexture('source', toned, sampler: GpuSampler.linearClamp)
      ..setVertexBuffer(0, _fullscreen.view())
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none)
      ..draw(3);
    stats.drawCalls++;
  }

  /// The bloom of [hdr]: a bright pass halving it, more halvings, then
  /// back up, each level added onto the one above. Returns the
  /// half-resolution result. Separate targets per level: OpenGL ES can't
  /// render into mip levels.
  GpuTexture _bloom(
    GpuCommands commands,
    GpuTexture hdr,
    int width,
    int height,
  ) {
    final down = _pipelines[Renderer3DPipelines.bloomDown];
    final up = _pipelines[Renderer3DPipelines.bloomUp];
    final downBlock = down.uniformBlock('BloomDown')!;
    final upBlock = up.uniformBlock('BloomUp')!;
    final levels = _bloomLevels..clear();
    var source = hdr;
    var w = width, h = height;
    final count = bloom.levels.clamp(1, 8);
    for (var i = 0; i < count; i++) {
      final sw = w, sh = h;
      w = math.max(1, w ~/ 2);
      h = math.max(1, h ~/ 2);
      final target = targets.acquire(
        GpuTextureDesc(
          width: w,
          height: h,
          format: GpuFormat.rgba16f,
          renderTarget: true,
          // The next smaller one is added to it on the way back up.
          kept: true,
        ),
      );
      final u = _writers.of(downBlock)
        ..vec4(downBlock.offsetOf('texel')!, 1 / sw, 1 / sh, 0, 0)
        ..vec4(
          downBlock.offsetOf('options')!,
          bloom.threshold,
          bloom.knee,
          i == 0 ? 1 : 0,
          0,
        );
      commands.beginPass(
          GpuRenderTargets([GpuColorTarget(target, load: GpuLoad.load)]),
        )
        ..setPipeline(down)
        ..setUniforms('BloomDown', device.frameData(u.bytes))
        ..setTexture('source', source, sampler: GpuSampler.linearClamp)
        ..setVertexBuffer(0, _fullscreen.view())
        ..setDepth(test: false, write: false)
        ..setCull(GpuCull.none)
        ..draw(3);
      stats.drawCalls++;
      levels.add(target);
      source = target;
      if (w == 1 && h == 1) break;
    }
    for (var i = levels.length - 1; i > 0; i--) {
      final small = levels[i], large = levels[i - 1];
      final u = _writers.of(upBlock)
        ..vec4(
          upBlock.offsetOf('texel')!,
          1 / small.desc.width,
          1 / small.desc.height,
          0,
          0,
        )
        ..vec4(upBlock.offsetOf('options')!, 1, 1, 0, 0);
      commands.beginPass(
          GpuRenderTargets([GpuColorTarget(large, load: GpuLoad.load)]),
        )
        ..setPipeline(up)
        ..setUniforms('BloomUp', device.frameData(u.bytes))
        ..setTexture('source', small, sampler: GpuSampler.linearClamp)
        ..setVertexBuffer(0, _fullscreen.view())
        ..setDepth(test: false, write: false)
        ..setCull(GpuCull.none)
        ..setBlend(GpuBlend.additive)
        ..draw(3);
      stats.drawCalls++;
    }
    return levels.first;
  }
}
