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

/// The point and spot lights that matter most to a frame: the 8 brightest
/// for their distance to the camera, brightest first. Kept between frames
/// so ranking allocates nothing.
final class _LightRanking {
  static const int slots = 8;

  final List<Punctual3DLight?> lights = List.filled(slots, null);
  final Float64List _weights = Float64List(slots);
  int count = 0;

  void rank(List<Punctual3DLight> all, Vector3 eye) {
    count = 0;
    for (final light in all) {
      final weight =
          light.intensity / (1 + light.position.distanceToSquared(eye));
      if (count == slots && weight <= _weights[slots - 1]) continue;
      var i = count < slots ? count++ : slots - 1;
      while (i > 0 && _weights[i - 1] < weight) {
        _weights[i] = _weights[i - 1];
        lights[i] = lights[i - 1];
        i--;
      }
      _weights[i] = weight;
      lights[i] = light;
    }
    for (var i = count; i < slots; i++) {
      lights[i] = null;
    }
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
    w.vec4(at('camera_forward'), v[2], v[6], v[10], 0);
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
    if (shadowed) {
      final fit = _shadowFits[0];
      w
        ..matrix4(at('light_view_projection'), fit.viewProjection)
        ..vec4(
          at('shadow'),
          shadows.strength.clamp(0.0, 1.0),
          shadows.normalOffsetTexels * fit.texelSize,
          1 / shadows.mapSize,
          shadows.depthBias / fit.depthRange,
        );
      if (_cascades > 1) {
        final far = _shadowFits[1];
        w
          ..matrix4(at('light_view_projection_2'), far.viewProjection)
          ..vec4(
            at('cascade'),
            _cascadeSplit,
            2,
            shadows.normalOffsetTexels * far.texelSize,
            shadows.depthBias / far.depthRange,
          );
      } else {
        w.vec4(at('cascade'), 0, 1, 0, 0);
      }
    }
    return w.bytes;
  }

  ByteData _lightsBlock(Render3DScene scene, Render3DView view) {
    final block = _pipelines[Renderer3DPipelines.lit].uniformBlock('Lights')!;
    final w = _writers.of(block);
    int at(String member) => block.offsetOf(member)!;
    final ranking = _ranking..rank(scene.lights, view.cameraPosition);
    final used = ranking.count;
    stats.lights = used;
    final positions = at('position_range');
    final colors = at('color');
    final directions = at('direction');
    final cones = at('cone');
    w.vec4(at('count'), used.toDouble(), 0, 0, 0);
    for (var i = 0; i < used; i++) {
      final l = ranking.lights[i]!;
      w
        ..vec4(
          positions + i * 16,
          l.position.x,
          l.position.y,
          l.position.z,
          l.range ?? 0,
        )
        ..vec4(
          colors + i * 16,
          l.color.$1 * l.intensity,
          l.color.$2 * l.intensity,
          l.color.$3 * l.intensity,
          0,
        );
      final spot = l.kind == Light3DKind.spot;
      w.vec4(
        directions + i * 16,
        l.direction.x,
        l.direction.y,
        l.direction.z,
        spot ? 1 : 0,
      );
      if (spot) {
        final cosOuter = math.cos(l.outerConeAngle);
        final cosInner = math.cos(l.innerConeAngle);
        w.vec4(
          cones + i * 16,
          cosOuter,
          1 / math.max(1e-4, cosInner - cosOuter),
          0,
          0,
        );
      }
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
    if (env.skybox && map != null) {
      w.vec4(
        at('skybox'),
        1,
        env.skyboxBlur.clamp(0.0, 1.0) * map.maxLod,
        0,
        0,
      );
    }
    return w.bytes;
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
