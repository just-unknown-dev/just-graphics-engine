part of 'renderer_3d.dart';

/// One [UniformWriter] per uniform block, reused frame after frame: each
/// is cleared when taken, and what it holds is copied out (frame data, a
/// material's buffer) before it is taken again.
final class _UniformWriters {
  final Map<String, UniformWriter> _writers = {};

  /// A cleared writer for [block].
  UniformWriter of(GpuUniformBlock block) {
    var writer = _writers[block.name];
    if (writer == null || writer.sizeInBytes != block.sizeInBytes) {
      writer = _writers[block.name] = UniformWriter(block.sizeInBytes);
    } else {
      writer.clear();
    }
    return writer;
  }
}

/// The texture transform a material's maps share (`KHR_texture_transform`):
/// the base colour's, or the first map that has one; none otherwise.
TextureRef _textureTransformOf(Material3DData m) {
  if (m.baseColorTexture case final r? when r.hasTransform) return r;
  if (m.metallicRoughnessTexture case final r? when r.hasTransform) return r;
  if (m.normalTexture case final r? when r.hasTransform) return r;
  if (m.occlusionTexture case final r? when r.hasTransform) return r;
  if (m.emissiveTexture case final r? when r.hasTransform) return r;
  return const TextureRef(0);
}

/// The uniform blocks: per frame (`Frame`, `Lights`, `Sky`), per material
/// (`Material`, built once) and per skinned draw (`Skin`).
extension _FrameUniforms on Renderer3D {
  ByteData _frameBlock(
    Render3DScene scene,
    Render3DView view, {
    required bool toDisplay,
    required bool shadowed,
    Matrix4? viewProjection,
    _ViewPast? past,
    bool held = false,
  }) {
    final block = _pipelines[Renderer3DPipelines.lit].uniformBlock('Frame')!;
    final w = _writers.of(block);
    int at(String member) => block.offsetOf(member)!;
    final sun = scene.sun;
    final env = scene.environment;
    w
      ..matrix4(at('view_projection'), viewProjection ?? _gpuViewProjection)
      ..vector3(at('camera_position'), view.cameraPosition, 1)
      ..vec4(
        at('sun_direction'),
        sun.direction.x,
        sun.direction.y,
        sun.direction.z,
        sun.enabled ? 1 : 0,
      )
      ..vec4(
        at('sun_color'),
        sun.color.$1 * sun.intensity,
        sun.color.$2 * sun.intensity,
        sun.color.$3 * sun.intensity,
        0,
      )
      ..vec4(
        at('ambient_sky'),
        env.ambientSky.$1,
        env.ambientSky.$2,
        env.ambientSky.$3,
        0,
      )
      ..vec4(
        at('ambient_ground'),
        env.ambientGround.$1,
        env.ambientGround.$2,
        env.ambientGround.$3,
        0,
      )
      ..vec4(
        at('options'),
        env.exposure,
        toDisplay ? 1 : 0,
        viewMode == Render3DViewMode.unlit ? 1 : 0,
        0,
      );
    final shaded =
        contactShade.enabled &&
        past != null &&
        past.known &&
        past.contactKnown &&
        viewMode == Render3DViewMode.lit;
    if (shaded) {
      final f = past.forward;
      w
        ..matrix4(at('previous_view_projection'), past.viewProjection)
        ..vec4(at('previous_forward'), f[0], f[1], f[2], f[3]);
    }
    w.vec4(
      at('look'),
      toDisplay ? 0 : (held ? 2 : 1),
      _textureBias(view),
      shaded ? contactShade.strength.clamp(0.0, 8.0) : 0,
      0,
    );
    final clip = clipPlane;
    if (clip != null) {
      w.vec4(at('clip_plane'), clip.$1, clip.$2, clip.$3, clip.$4);
    }
    if (env.fogDensity > 0) {
      w
        ..vec4(
          at('fog'),
          env.fogColor.$1,
          env.fogColor.$2,
          env.fogColor.$3,
          env.fogDensity,
        )
        ..vec4(at('fog_params'), env.fogStart, 0, 0, 0);
    }
    final v = view.view.storage;
    w.vec4(at('camera_forward'), v[2], v[6], v[10], v[14]);
    final map = env.map;
    if (map != null) {
      // Level m was blurred for roughness m / maxLod: lod = roughness ·
      // maxLod, whatever count of levels the device kept.
      w.vec4(at('ibl'), env.reflections, map.maxLod, 1, 0);
      final sh = at('sh');
      for (var i = 0; i < 9; i++) {
        w.vec4(
          sh + i * 16,
          map.sh[i * 3],
          map.sh[i * 3 + 1],
          map.sh[i * 3 + 2],
          0,
        );
      }
    }
    // The filter goes for every light's shadows.
    w.vec4(
      at('shadow'),
      shadowed ? shadows.strength.clamp(0.0, 1.0) : 0,
      shadows.filter.index.toDouble(),
      shadows.softness,
      shadows.maxBlur,
    );
    if (shadowed) {
      final last = _cascades - 1;
      void each(String member, double Function(ShadowFit fit, int c) of) {
        double value(int c) => c > last ? 0 : of(_sun.fits[c], c);
        w.vec4(at(member), value(0), value(1), value(2), value(3));
      }

      final projections = at('cascade_projection');
      for (var c = 0; c <= last; c++) {
        w.matrix4(projections + c * 64, _sun.fits[c].viewProjection);
      }
      each('cascade_split', (_, c) => _sun.ends[c]);
      each(
        'cascade_offset',
        (fit, _) => shadows.normalOffsetTexels * fit.texelSize,
      );
      each('cascade_bias', (fit, _) => shadows.depthBias / fit.depthRange);
      each('cascade_width', (fit, _) => fit.radius * 2);
      each('cascade_depth', (fit, _) => fit.depthRange);
      final end = _sun.ends[last];
      w
        ..vec4(
          at('cascade_map'),
          shadows.mapSize.toDouble(),
          _cascades.toDouble(),
          0,
          0,
        )
        ..vec4(at('shadow_fade'), end * 0.9, 1 / (end * 0.1), 0, 0);
    }
    return w.bytes;
  }

  ByteData _skyBlock(
    GpuPipeline sky,
    Render3DScene scene,
    Render3DView view, {
    required bool toDisplay,
  }) {
    final block = sky.uniformBlock('Sky')!;
    final w = _writers.of(block);
    int at(String member) => block.offsetOf(member)!;
    final env = scene.environment;
    _inverse.copyInverse(_gpuViewProjection);
    w
      ..matrix4(at('inverse_view_projection'), _inverse)
      ..vector3(at('camera_position'), view.cameraPosition, 1)
      ..vec4(at('zenith'), env.zenith.$1, env.zenith.$2, env.zenith.$3, 1)
      ..vec4(at('horizon'), env.horizon.$1, env.horizon.$2, env.horizon.$3, 1)
      ..vec4(at('ground'), env.ground.$1, env.ground.$2, env.ground.$3, 1)
      ..vec4(at('options'), env.exposure, toDisplay ? 1 : 0, 0, 0)
      // How far fog reaches into the sky: what it hides at 300 m.
      ..vec4(
        at('fog'),
        env.fogColor.$1,
        env.fogColor.$2,
        env.fogColor.$3,
        env.fogDensity > 0 ? 1 - math.exp(-env.fogDensity * 300) : 0,
      );
    final map = env.map;
    final skybox = env.skybox && map != null;
    w.vec4(
      at('skybox'),
      skybox ? 1 : 0,
      skybox ? env.skyboxBlur.clamp(0.0, 1.0) * map.maxLod : 0,
      toDisplay ? 1 : Renderer3D._farCode,
      0,
    );
    return w.bytes;
  }

  /// Added to the level textures are read at: sharper ones where the scene
  /// is drawn smaller than it is shown, or in parts of a pixel.
  double _textureBias(Render3DView view) {
    if (!_hdr || !temporal.enabled) return 0;
    return math.log(view.sceneScale.clamp(0.25, 1.0)) / math.ln2 - 0.3;
  }

  /// [material]'s `Material` block, in a buffer of its own: built once
  /// per material and kept. It flags the colour maps the shader decodes
  /// itself ([GpuDevice.srgbDecode]).
  GpuBuffer _materialBuffer(GpuPipeline lit, GpuMaterial material) {
    final m = material.data;
    final maps = material.textures;
    final rawLayers = m.layered && (_rawSrgb(maps[1].$1) || _rawSrgb(maps[2].$1) || _rawSrgb(maps[3].$1));
    final block = lit.uniformBlock('Material')!;
    final w = _writers.of(block);
    int at(String member) => block.offsetOf(member)!;
    final ref = _textureTransformOf(m);
    w
      ..vec4(
        at('base_color'),
        m.baseColor.$1,
        m.baseColor.$2,
        m.baseColor.$3,
        m.baseColor.$4,
      )
      ..vec4(
        at('emissive'),
        m.emissive.$1 * m.emissiveStrength,
        m.emissive.$2 * m.emissiveStrength,
        m.emissive.$3 * m.emissiveStrength,
        m.alphaCutoff,
      )
      ..vec4(
        at('params'),
        m.metallic,
        m.roughness,
        m.normalScale,
        m.occlusionStrength,
      )
      ..vec4(
        at('flags'),
        m.unlit ? 1 : 0,
        m.alphaMode.index.toDouble(),
        m.doubleSided ? 1 : 0,
        m.layered ? 2 : (m.uvMode == UvMode.world ? 1 : 0),
      )
      ..vec4(
        at('uv_transform'),
        ref.offset.$1,
        ref.offset.$2,
        ref.scale.$1,
        ref.scale.$2,
      )
      ..vec4(
        at('uv_rotation'),
        ref.rotation,
        _rawSrgb(maps[0].$1) ? 1 : 0,
        _rawSrgb(maps[4].$1) ? 1 : 0,
        rawLayers ? 1 : 0,
      )
      ..vec4(
        at('layers'),
        m.layerTiling.$1,
        m.layerTiling.$2,
        m.layerTiling.$3,
        m.layerTiling.$4,
      );
    final buffer = device.createHostBuffer(w.sizeInBytes);
    buffer.write(w.bytes);
    return buffer;
  }

  /// One palette as the `Skin` uniform block (at most [kMaxUniformJoints]
  /// joints).
  ByteData _paletteBlock(SkinPalette palette) {
    final block = _pipelines[Renderer3DPipelines.litSkinnedUniform]
        .uniformBlock('Skin')!;
    final w = _writers.of(block);
    final rows = palette.rows;
    final n = math.min(rows.length, kMaxUniformJoints * kPaletteFloats);
    final at = block.offsetOf('rows') ?? 0;
    for (var i = 0; i < n; i++) {
      w.float(at + i * 4, rows[i]);
    }
    stats.joints += math.min(palette.jointCount, kMaxUniformJoints);
    return w.bytes;
  }
}
