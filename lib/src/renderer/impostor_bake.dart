part of 'renderer_3d.dart';

/// A model asked for as an impostor, its pictures not yet taken.
final class _PendingImpostor {
  _PendingImpostor(this.slot, this.parts, this.settings);

  final ImpostorSlot slot;
  final List<(GpuPrimitive, GpuMaterial, Matrix4)> parts;
  final ImpostorSettings settings;
}

/// Impostors: taking a model's pictures at the start of a frame (each mip
/// level drawn as itself, so no picture is read back), and drawing the
/// copies that show them.
extension _Impostors on Renderer3D {
  /// Takes the pictures of every impostor asked for since the last frame,
  /// in a command list of their own submitted before the frame's.
  void _bakePendingImpostors() {
    if (_pendingImpostors.isEmpty) return;
    final pending = List.of(_pendingImpostors);
    _pendingImpostors.clear();
    for (final p in pending) {
      try {
        p.slot
          ..impostor = _bakeImpostor(p.slot, p.parts, p.settings)
          ..revision += 1;
      } on Object catch (error) {
        p.slot.error = error;
      }
    }
  }

  /// Takes [parts]' pictures into a new impostor for [slot]: each mip level
  /// drawn as itself where a texture's levels can be drawn into; elsewhere
  /// (OpenGL ES) the full size only, its smaller levels made a moment later
  /// from it read back (the slot's impostor replaced then).
  GpuImpostor _bakeImpostor(
    ImpostorSlot slot,
    List<(GpuPrimitive, GpuMaterial, Matrix4)> parts,
    ImpostorSettings settings,
  ) {
    // The model's bounding sphere, a texel wider so nothing touches a
    // picture's edge.
    final box = Aabb3(), one = Aabb3();
    for (final (primitive, _, local) in parts) {
      primitive.bounds.transformInto(local, one);
      box.addBox(one);
    }
    if (box.isEmpty) throw StateError('an impostor of nothing');
    final centre = Vector3.zero();
    box.centerInto(centre);
    final n = math.max(2, settings.frames);
    final px = math.max(4, settings.framePixels);
    final radius = 0.5 * (box.max - box.min).length * (1 + 2 / px);
    var chain = 1;
    while ((px >> chain) >= 4) {
      chain++;
    }
    final direct = device.caps.renderToMipLevel && !impostorMipsByReadback;
    final levels = direct ? chain : 1;
    final size = n * px;
    GpuTexture atlas() => device.createTexture(
      GpuTextureDesc(width: size, height: size, mipLevels: levels, renderTarget: true),
    );
    final albedo = atlas(), facing = atlas();

    // Each part's copies, one a picture: the part into its picture's square.
    final right = Vector3.zero(), up = Vector3.zero();
    final engine = Matrix4.identity(), gpu = Matrix4.identity(), m = Matrix4.identity();
    final copies = <ByteData>[];
    for (final (_, _, local) in parts) {
      final data = Float32List(n * n * kBatchInstanceFloats);
      for (var j = 0; j < n; j++) {
        for (var i = 0; i < n; i++) {
          final d = impostorDirection(i, j, n);
          impostorBasis(d, right, up);
          final s = engine.storage;
          final k = radius * n;
          final cx = -1 + (2 * i + 1) / n, cy = -1 + (2 * j + 1) / n;
          s
            ..[0] = right.x / k
            ..[4] = right.y / k
            ..[8] = right.z / k
            ..[12] = cx - right.dot(centre) / k
            ..[1] = -up.x / k
            ..[5] = -up.y / k
            ..[9] = -up.z / k
            ..[13] = cy + up.dot(centre) / k
            ..[2] = -d.x / (2 * radius)
            ..[6] = -d.y / (2 * radius)
            ..[10] = -d.z / (2 * radius)
            ..[14] = 0.5 + d.dot(centre) / (2 * radius)
            ..[3] = 0
            ..[7] = 0
            ..[11] = 0
            ..[15] = 1;
          ClipFixup.flipY(engine, gpu);
          m.setProduct(gpu, local);
          final o = (j * n + i) * kBatchInstanceFloats;
          // the part's own normal matrix, then its whole way to the square
          InstanceBatch.writeInstance(data, o, local);
          data.setRange(o, o + 16, m.storage);
        }
      }
      copies.add(data.buffer.asByteData());
    }

    final pipeline = _pipelines[Renderer3DPipelines.impostorBake];
    final lit = _pipelines[Renderer3DPipelines.lit];
    final bake = pipeline.uniformBlock('Bake')!;
    final commands = device.commands();
    for (var level = 0; level < levels; level++) {
      final side = size >> level;
      final depth = device.createTexture(
        GpuTextureDesc(
          width: side,
          height: side,
          format: device.caps.depthFormat,
          storage: GpuStorage.transient,
          renderTarget: true,
          shaderRead: false,
        ),
      );
      for (var mode = 0; mode < 2; mode++) {
        final pass = commands.beginPass(
          GpuRenderTargets([
            GpuColorTarget(mode == 0 ? albedo : facing, mipLevel: level),
          ], depth: GpuDepthTarget(depth)),
        );
        pass
          ..setPipeline(pipeline)
          ..setDepth()
          ..setBlend(GpuBlend.off)
          ..setUniforms(
            'Bake',
            device.frameData(
              (_writers.of(bake)
                    ..vec4(bake.offsetOf('mode')!, mode.toDouble(), 0, 0, 0))
                  .bytes,
            ),
          );
        for (var p = 0; p < parts.length; p++) {
          final (primitive, material, local) = parts[p];
          final uniforms = _materialUniforms[material] ??= _materialBuffer(
            lit,
            material,
          );
          final (base, baseSampler) = material.textures[0];
          final (mr, mrSampler) = material.textures[1];
          pass
            ..setUniforms('Material', uniforms.view())
            ..setTexture('base_color_texture', base, sampler: baseSampler)
            ..setTexture('metallic_roughness_texture', mr, sampler: mrSampler)
            ..setCull(
              GpuCull.none,
              frontClockwise:
                  ClipFixup.frontFaceIsClockwise != InstanceBatch.isMirrored(local),
            )
            ..setVertexBuffer(0, primitive.vertices.view())
            ..setVertexBuffer(1, device.frameData(copies[p]))
            ..setIndexBuffer(primitive.indices.view(), primitive.indexType)
            ..drawIndexed(primitive.indexCount, instances: n * n);
        }
      }
    }
    final done = commands.submit();
    final made = GpuImpostor(
      albedo: albedo,
      normals: facing,
      frames: n,
      centre: centre,
      radius: radius,
      quad: _impostorQuad ??= uploader.uploadPrimitive(
        PrimitiveData(
          vertices: Float32List.fromList([
            for (final (x, y) in const [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)])
              ...[x, y, 0, 0, 0, -1, 1, 0, 0, 1, (x + 1) / 2, (y + 1) / 2, 1, 1, 1, 1],
          ]),
          indices: Uint32List.fromList([0, 1, 2, 2, 1, 3]),
          material: 0,
          bounds: Aabb3.minMax(Vector3(-1, -1, 0), Vector3(1, 1, 0)),
          hasTangents: true,
        ),
      ),
    );
    if (!direct && chain > 1 && device.caps.manualMipLevels) {
      unawaited(
        done
            .then((_) => _mipsByReadback(slot, made, chain))
            .catchError((Object error) {
              // drawn without smaller levels: sharper, a little shimmer
              slot.error = error;
            }),
      );
    } else {
      unawaited(done.then((_) {}, onError: (_) {}));
    }
    return made;
  }

  /// [made]'s pictures read back once drawn, [levels] mip levels made from
  /// them on another isolate, and uploaded: the slot's impostor then.
  Future<void> _mipsByReadback(
    ImpostorSlot slot,
    GpuImpostor made,
    int levels,
  ) async {
    Future<Uint8List> read(GpuTexture texture) async {
      final pixels = await readBack(texture);
      if (pixels == null) throw StateError('an impostor read back empty');
      return pixels;
    }

    final size = made.albedo.desc.width;
    final albedo = await read(made.albedo);
    final facing = await read(made.normals);
    final (albedoChain, facingChain) = await compute(
      _impostorMips,
      (albedo, facing, size, levels),
    );
    GpuTexture upload(List<Uint8List> chain) {
      final texture = device.createTexture(
        GpuTextureDesc(
          width: size,
          height: size,
          storage: GpuStorage.host,
          mipLevels: chain.length,
        ),
      );
      for (var level = 0; level < chain.length; level++) {
        final pixels = chain[level];
        texture.upload(
          pixels.buffer.asByteData(pixels.offsetInBytes, pixels.lengthInBytes),
          mipLevel: level,
        );
      }
      return texture;
    }

    slot
      ..impostor = GpuImpostor(
        albedo: upload(albedoChain),
        normals: upload(facingChain),
        frames: made.frames,
        centre: made.centre,
        radius: made.radius,
        quad: made.quad,
      )
      ..revision += 1;
  }

  /// Draws this frame's impostors: each batch's (or level share's) copies
  /// as cards, lit as lit meshes are.
  void _drawImpostors(GpuPass pass, _LitBindings b) {
    if (_impostorDraws.isEmpty) return;
    final pipeline = _pipelines[Renderer3DPipelines.impostor];
    pass
      ..setPipeline(pipeline)
      ..setUniforms('Frame', b.frame)
      ..setUniforms('Lights', b.lights)
      ..setTexture(
        'shadow_texture',
        b.shadowMap,
        sampler: GpuSampler.nearestClamp,
      )
      ..setTexture(
        'light_shadow_texture',
        b.lightShadowMap,
        sampler: GpuSampler.nearestClamp,
      )
      ..setTexture('light_data', b.lightData, sampler: GpuSampler.nearestClamp)
      ..setTexture(
        'contact_texture',
        b.contact,
        sampler: GpuSampler.nearestClamp,
      )
      ..setTexture(
        'environment_texture',
        b.environment,
        sampler: GpuSampler.linearClamp,
      )
      ..setDepth(compare: GpuCompare.greater)
      ..setBlend(GpuBlend.off)
      ..setCull(GpuCull.none);
    final block = pipeline.uniformBlock('Impostor')!;
    final debug = lod.debugView;
    GpuImpostor? bound;
    for (final draw in _impostorDraws) {
      final impostor = draw.batch.lod!.impostor!.impostor!;
      if (!identical(bound, impostor)) {
        bound = impostor;
        final c = impostor.centre;
        final pixels = impostor.albedo.desc.width / impostor.frames;
        final w = _writers.of(block)
          ..vec4(
            block.offsetOf('params')!,
            impostor.frames.toDouble(),
            impostor.radius,
            1.5 / pixels,
            0,
          )
          ..vec4(block.offsetOf('centre')!, c.x, c.y, c.z, 0);
        if (debug) {
          w.vec4(block.offsetOf('tint')!, 0.6, 0.25, 0.85, 1);
        } else {
          w.vec4(block.offsetOf('tint')!, 1, 1, 1, 1);
        }
        pass
          ..setUniforms('Impostor', device.frameData(w.bytes))
          ..setTexture('albedo_texture', impostor.albedo, sampler: GpuSampler.linearClamp)
          ..setTexture('facing_texture', impostor.normals, sampler: GpuSampler.linearClamp);
      }
      final quad = impostor.quad;
      pass
        ..setVertexBuffer(0, quad.vertices.view())
        ..setVertexBuffer(1, _drawBuffer(draw))
        ..setIndexBuffer(quad.indices.view(), quad.indexType)
        ..drawIndexed(quad.indexCount, instances: draw.count);
      stats
        ..drawCalls += 1
        ..instances += draw.count
        ..triangles += 2 * draw.count;
    }
  }
}

/// Both atlases' mip chains (level 0 the pictures as read back), each
/// level a 2 × 2 box filter of the one before: the pictures hold colour
/// premultiplied by coverage, so averaging keeps edges clean, and the
/// pictures' squares stay apart (each a power of two pixels across).
(List<Uint8List>, List<Uint8List>) _impostorMips(
  (Uint8List, Uint8List, int, int) job,
) {
  final (albedo, facing, size, levels) = job;
  List<Uint8List> chain(Uint8List top) {
    final out = [top];
    var side = size;
    for (var level = 1; level < levels && side > 1; level++) {
      final from = out.last, half = side >> 1;
      final to = Uint8List(half * half * 4);
      for (var y = 0; y < half; y++) {
        for (var x = 0; x < half; x++) {
          final a = ((y * 2) * side + x * 2) * 4, b = a + side * 4;
          final o = (y * half + x) * 4;
          for (var c = 0; c < 4; c++) {
            to[o + c] = (from[a + c] + from[a + 4 + c] + from[b + c] + from[b + 4 + c] + 2) >> 2;
          }
        }
      }
      out.add(to);
      side = half;
    }
    return out;
  }

  return (chain(albedo), chain(facing));
}

/// The direction picture ([i], [j]) of an [n] × [n] impostor is taken
/// from (unit, own space, toward the camera; up is -Y): the point of the
/// hemi-octahedral square it stands for. As impostor.vert finds it.
@internal
Vector3 impostorDirection(int i, int j, int n) {
  final ex = i / (n - 1) * 2 - 1, ey = j / (n - 1) * 2 - 1;
  final tx = (ex + ey) * 0.5, ty = (ex - ey) * 0.5;
  final vz = 1 - tx.abs() - ty.abs();
  return Vector3(tx, -vz, ty)..normalize();
}

/// A picture's right and up seen from [d], into [right] and [up]: as
/// impostor.vert finds them.
@internal
void impostorBasis(Vector3 d, Vector3 right, Vector3 up) {
  final ref = d.y.abs() > 0.999 ? Vector3(0, 0, 1) : Vector3(0, -1, 0);
  right
    ..setFrom(ref.cross(d))
    ..normalize();
  up.setFrom(d.cross(right));
}
