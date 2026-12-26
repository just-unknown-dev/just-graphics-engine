part of 'renderer_3d.dart';

/// After the scene, in HDR: what the next frame needs of it, temporal
/// anti-aliasing, focus and motion blur, bloom, the exposure, tonemapping
/// and the grade to the display, and FXAA.
extension _PostProcess on Renderer3D {
  /// Finishes [scene]'s picture [drawn] as [view] asks into [target].
  void _postProcess(
    GpuCommands commands,
    GpuSurfaceFrame target,
    Render3DScene scene,
    Render3DView view,
    _ViewPast? past,
    GpuTexture? joints,
    GpuTexture drawn,
  ) {
    final env = scene.environment;
    final finish = _postOf(view);
    final width = target.texture.desc.width;
    final height = target.texture.desc.height;
    if (past != null &&
        contactShade.enabled &&
        viewMode == Render3DViewMode.lit) {
      _contactPass(commands, view, past, drawn);
    } else if (past != null && _world.waterSeen) {
      _sceneDepthForWater(commands, past, drawn);
    }
    final velocity = past == null || !past.known
        ? null
        : _velocityPass(
            commands,
            view,
            past,
            joints,
            drawn.desc.width,
            drawn.desc.height,
          );
    final brightness = env.exposure * math.pow(2, finish.exposure);
    var hdr = drawn;
    if (past != null && temporal.enabled) {
      hdr = _temporalPass(
        commands,
        view,
        past,
        hdr,
        velocity,
        brightness,
        width,
        height,
      );
    }
    if (finish.focusBlur > 0) {
      hdr = _focusPass(commands, finish, hdr, width, height);
    }
    if (past != null && past.known && finish.motionBlur > 0) {
      hdr = _motionBlurPass(
        commands,
        view,
        past,
        hdr,
        velocity,
        finish.motionBlur,
        width,
        height,
      );
    }
    final eye = past != null && finish.autoExposure
        ? _exposurePass(commands, finish, past, hdr)
        : null;
    final glowing = finish.bloom ?? bloom.intensity;
    final glow = bloom.enabled && glowing > 0
        ? _bloom(commands, hdr, eye, width, height)
        : null;
    final smooth = fxaa && !temporal.enabled;
    final surfaceEncodes = target.texture.desc.format.isSrgb;
    // With FXAA, tonemap into a display-encoded image first.
    final toned = smooth
        ? targets.acquire(
            GpuTextureDesc(width: width, height: height, renderTarget: true),
          )
        : target.texture;
    final sharpen = temporal.enabled ? temporal.sharpness.clamp(0.0, 1.0) : 0.0;
    final tonemap = _pipelines[Renderer3DPipelines.tonemap];
    final block = tonemap.uniformBlock('Tonemap')!;
    int at(String member) => block.offsetOf(member)!;
    final w = _writers.of(block)
      ..vec4(
        at('options'),
        brightness.toDouble(),
        smooth || !surfaceEncodes ? 1 : 0,
        glow == null ? 0 : glowing,
        sharpen,
      );
    final graded = finish.grades;
    final lut = finish.lut;
    if (graded) {
      final (r, g, b) = _balance(finish);
      w
        ..vec4(at('balance'), r, g, b, 1)
        ..vec4(
          at('lift'),
          finish.lift.$1,
          finish.lift.$2,
          finish.lift.$3,
          finish.saturation,
        )
        ..vec4(
          at('gamma'),
          1 / math.max(finish.gamma.$1, 0.01),
          1 / math.max(finish.gamma.$2, 0.01),
          1 / math.max(finish.gamma.$3, 0.01),
          finish.contrast,
        )
        ..vec4(
          at('gain'),
          finish.gain.$1,
          finish.gain.$2,
          finish.gain.$3,
          lut == null ? 0 : finish.lutStrength.clamp(0.0, 1.0),
        );
    }
    w
      ..vec4(
        at('lens'),
        finish.vignette.clamp(0.0, 1.0),
        finish.vignetteStart,
        math.max(1 - finish.vignetteStart, 0.05),
        width / height,
      )
      ..vec4(
        at('film'),
        math.max(finish.grain, 0),
        (_lodFrame % 64) * 5.588238,
        (lut?.desc.height ?? 1).toDouble(),
        0,
      );
    commands.beginPass(
        GpuRenderTargets([GpuColorTarget(toned, load: GpuLoad.dontCare)]),
      )
      ..setPipeline(tonemap)
      ..setUniforms('Tonemap', device.frameData(w.bytes))
      ..setTexture(
        'hdr_texture',
        hdr,
        // Drawn smaller, it is stretched here.
        sampler: hdr.desc.width == width && hdr.desc.height == height
            ? GpuSampler.nearestClamp
            : GpuSampler.linearClamp,
      )
      ..setTexture(
        'bloom_texture',
        glow ?? defaults.black,
        sampler: GpuSampler.linearClamp,
      )
      ..setTexture(
        'exposure_texture',
        eye ?? defaults.white,
        sampler: GpuSampler.nearestClamp,
      )
      ..setTexture(
        'lut_texture',
        lut ?? defaults.white,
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

  /// What the light is multiplied by for [post]'s warmth, tint and filter,
  /// a grey as bright as it was.
  static (double, double, double) _balance(PostSettings3D post) {
    final warm = post.temperature.clamp(-1.0, 1.0);
    final tint = post.tint.clamp(-1.0, 1.0);
    final r = math.exp(0.28 * warm + 0.08 * tint);
    final g = math.exp(0.02 * warm - 0.16 * tint);
    final b = math.exp(-0.42 * warm + 0.08 * tint);
    final grey = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    return (
      r / grey * post.filter.$1,
      g / grey * post.filter.$2,
      b / grey * post.filter.$3,
    );
  }

  /// The bloom of [hdr], as bright as [eye] (auto-exposure) sees it: a
  /// bright pass halving it, more halvings, then
  /// back up, each level added onto the one above. Returns the
  /// half-resolution result. Separate targets per level: OpenGL ES can't
  /// render into mip levels.
  GpuTexture _bloom(
    GpuCommands commands,
    GpuTexture hdr,
    GpuTexture? eye,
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
          eye == null ? 0 : 1,
        );
      commands.beginPass(
          GpuRenderTargets([GpuColorTarget(target, load: GpuLoad.load)]),
        )
        ..setPipeline(down)
        ..setUniforms('BloomDown', device.frameData(u.bytes))
        ..setTexture('source', source, sampler: GpuSampler.linearClamp)
        ..setTexture(
          'exposure_texture',
          eye ?? defaults.white,
          sampler: GpuSampler.nearestClamp,
        )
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
