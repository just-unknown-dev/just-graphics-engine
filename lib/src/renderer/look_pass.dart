part of 'renderer_3d.dart';

/// The passes over the scene's picture that need to know how far away what
/// it shows is, read from its alpha: contact shade (for the next frame),
/// temporal anti-aliasing, depth of field, motion blur, and auto-exposure.
extension _LookPass on Renderer3D {
  /// One triangle over [target] through [spec]; [bind] sets what it reads.
  void _over(
    GpuCommands commands,
    PipelineSpec spec,
    GpuTexture target,
    void Function(GpuPass pass, GpuPipeline pipeline) bind,
  ) {
    final pipeline = _pipelines[spec];
    final pass = commands.beginPass(
      GpuRenderTargets([
        GpuColorTarget(
          target,
          load: target.desc.kept ? GpuLoad.load : GpuLoad.dontCare,
        ),
      ]),
    )..setPipeline(pipeline);
    bind(pass, pipeline);
    pass
      ..setVertexBuffer(0, _fullscreen.view())
      ..setDepth(test: false, write: false)
      ..setCull(GpuCull.none)
      ..draw(3);
    stats.drawCalls++;
  }

  GpuTexture _picture(int width, int height) => targets.acquire(
    GpuTextureDesc(
      width: math.max(1, width),
      height: math.max(1, height),
      format: GpuFormat.rgba16f,
      renderTarget: true,
    ),
  );

  /// The lens of [view] as view_space.glsl takes it.
  void _writeLens(UniformWriter w, GpuUniformBlock block, Render3DView view) {
    final p = view.projection.storage;
    w
      ..vec4(block.offsetOf('lens')!, p[0], p[5], p[8], p[9])
      ..vec4(block.offsetOf('lens_offset')!, p[12], p[13], p[11], p[15]);
  }

  /// Finds the contact shade of [scene] (the scene's picture), kept in
  /// [past] for the frame after.
  void _contactPass(
    GpuCommands commands,
    Render3DView view,
    _ViewPast past,
    GpuTexture scene,
  ) {
    final width = math.max(1, scene.desc.width ~/ 2);
    final height = math.max(1, scene.desc.height ~/ 2);
    final raw = _picture(width, height);
    _over(commands, Renderer3DPipelines.contactShade, raw, (pass, pipeline) {
      final block = pipeline.uniformBlock('ContactShade')!;
      final w = _writers.of(block);
      _writeLens(w, block, view);
      w
        ..vec4(
          block.offsetOf('size')!,
          scene.desc.width.toDouble(),
          scene.desc.height.toDouble(),
          0,
          0,
        )
        ..vec4(
          block.offsetOf('options')!,
          math.max(contactShade.radius, 0.01),
          contactShade.distance.clamp(1.0, 5000.0),
          0,
          0,
        );
      pass
        ..setUniforms('ContactShade', device.frameData(w.bytes))
        ..setTexture('scene', scene, sampler: GpuSampler.nearestClamp);
    });
    final contact = past.contactFor(device, width, height);
    _over(commands, Renderer3DPipelines.contactBlur, contact, (pass, _) {
      pass.setTexture('source', raw, sampler: GpuSampler.nearestClamp);
    });
    past.contactKnown = true;
  }

  /// What motion.glsl reads: from this view's points to the frame before's
  /// screen, and [velocity].
  void _bindMotion(
    GpuPass pass,
    GpuPipeline pipeline,
    Render3DView view,
    _ViewPast past,
    GpuTexture? velocity,
  ) {
    final block = pipeline.uniformBlock('Motion')!;
    final w = _writers.of(block);
    _writeLens(w, block, view);
    _inverse.copyInverse(view.view);
    _reproject
      ..setFrom(past.known ? past.viewProjection : _engineViewProjection)
      ..multiply(_inverse);
    w
      ..matrix4(block.offsetOf('reproject')!, _reproject)
      ..vec4(block.offsetOf('options')!, velocity == null ? 0 : 1, 0, 0, 0);
    pass
      ..setUniforms('Motion', device.frameData(w.bytes))
      ..setTexture(
        'velocity_texture',
        velocity ?? defaults.black,
        sampler: GpuSampler.nearestClamp,
      );
  }

  /// [scene] laid over the frames before, [width] × [height].
  GpuTexture _temporalPass(
    GpuCommands commands,
    Render3DView view,
    _ViewPast past,
    GpuTexture scene,
    GpuTexture? velocity,
    double exposure,
    int width,
    int height,
  ) {
    var history = past.picture;
    if (history != null &&
        !past.known) {
      history = null;
    }
    final target = past.nextPicture(device, width, height);
    if (identical(history, target)) history = null;
    _over(commands, Renderer3DPipelines.temporal, target, (pass, pipeline) {
      _bindMotion(pass, pipeline, view, past, velocity);
      final block = pipeline.uniformBlock('Temporal')!;
      final w = _writers.of(block)
        ..vec4(
          block.offsetOf('size')!,
          scene.desc.width.toDouble(),
          scene.desc.height.toDouble(),
          width.toDouble(),
          height.toDouble(),
        )
        ..vec4(
          block.offsetOf('options')!,
          temporal.share.clamp(0.02, 1.0),
          history == null ? 0 : 1,
          math.max(exposure, 1e-3),
          0,
        )
        ..vec4(block.offsetOf('jitter')!, _jitterX, _jitterY, 0, 0);
      pass
        ..setUniforms('Temporal', device.frameData(w.bytes))
        ..setTexture('scene', scene, sampler: GpuSampler.nearestClamp)
        ..setTexture(
          'history',
          history ?? defaults.black,
          sampler: GpuSampler.linearClamp,
        );
    });
    past.pictureKnown = true;
    return target;
  }

  GpuTexture _motionBlurPass(
    GpuCommands commands,
    Render3DView view,
    _ViewPast past,
    GpuTexture picture,
    GpuTexture? velocity,
    double amount,
    int width,
    int height,
  ) {
    final target = _picture(width, height);
    _over(commands, Renderer3DPipelines.motionBlur, target, (pass, pipeline) {
      _bindMotion(pass, pipeline, view, past, velocity);
      final block = pipeline.uniformBlock('MotionBlur')!;
      final w = _writers.of(block)
        ..vec4(
          block.offsetOf('options')!,
          amount.clamp(0.0, 1.0),
          0.05,
          width / height,
          0,
        )
        ..vec4(
          block.offsetOf('size')!,
          (velocity?.desc.width ?? 1).toDouble(),
          (velocity?.desc.height ?? 1).toDouble(),
          0,
          0,
        );
      pass
        ..setUniforms('MotionBlur', device.frameData(w.bytes))
        ..setTexture('source', picture, sampler: GpuSampler.linearClamp);
    });
    return target;
  }

  GpuTexture _focusPass(
    GpuCommands commands,
    PostSettings3D post,
    GpuTexture picture,
    int width,
    int height,
  ) {
    late final GpuBufferView uniforms;
    var written = false;
    void focus(GpuPass pass, GpuPipeline pipeline) {
      if (!written) {
        written = true;
        final block = pipeline.uniformBlock('Focus')!;
        final w = _writers.of(block)
          ..vec4(
            block.offsetOf('range')!,
            post.focusDistance,
            post.focusRange,
            post.focusNear,
            post.focusFar,
          )
          ..vec4(
            block.offsetOf('blur')!,
            post.focusSize,
            width / height,
            post.focusBlur.clamp(0.0, 1.0),
            0,
          );
        uniforms = device.frameData(w.bytes);
      }
      pass.setUniforms('Focus', uniforms);
    }

    final half = _picture(width ~/ 2, height ~/ 2);
    _over(commands, Renderer3DPipelines.focusDown, half, (pass, pipeline) {
      focus(pass, pipeline);
      pass.setTexture('source', picture, sampler: GpuSampler.nearestClamp);
    });
    final blurred = _picture(width ~/ 2, height ~/ 2);
    _over(commands, Renderer3DPipelines.focusBlur, blurred, (pass, pipeline) {
      focus(pass, pipeline);
      pass.setTexture('source', half, sampler: GpuSampler.nearestClamp);
    });
    final target = _picture(width, height);
    _over(commands, Renderer3DPipelines.focusMix, target, (pass, pipeline) {
      focus(pass, pipeline);
      pass
        ..setTexture('source', picture, sampler: GpuSampler.nearestClamp)
        ..setTexture('blurred', blurred, sampler: GpuSampler.nearestClamp)
        ..setTexture('reduced', half, sampler: GpuSampler.nearestClamp);
    });
    return target;
  }

  /// The exposure an eye looking at [picture] has now, one pixel.
  GpuTexture _exposurePass(
    GpuCommands commands,
    PostSettings3D post,
    _ViewPast past,
    GpuTexture picture,
  ) {
    final cells = _picture(16, 16);
    _over(commands, Renderer3DPipelines.luminance, cells, (pass, _) {
      pass.setTexture('source', picture, sampler: GpuSampler.linearClamp);
    });
    final before = past.exposure;
    final target = past.nextExposure(device);
    _over(commands, Renderer3DPipelines.exposure, target, (pass, pipeline) {
      final block = pipeline.uniformBlock('Exposure')!;
      double share(double speed) =>
          1 - math.exp(-math.max(speed, 0) * past.elapsed);
      final least = math.max(post.autoMin, 1e-3);
      final w = _writers.of(block)
        ..vec4(
          block.offsetOf('range')!,
          math.max(post.autoGrey, 1e-3),
          least,
          math.max(post.autoMax, least),
          post.autoAmount.clamp(0.0, 1.0),
        )
        ..vec4(
          block.offsetOf('speed')!,
          share(post.autoSpeedDown),
          share(post.autoSpeedUp),
          before == null ? 1 : 0,
          0,
        );
      pass
        ..setUniforms('Exposure', device.frameData(w.bytes))
        ..setTexture('source', cells, sampler: GpuSampler.nearestClamp)
        ..setTexture(
          'previous',
          before ?? defaults.white,
          sampler: GpuSampler.nearestClamp,
        );
    });
    past.exposureKnown = true;
    return target;
  }
}
