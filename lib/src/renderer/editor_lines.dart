part of 'renderer_3d.dart';

/// Lines over the scene, for an editor's views: a wireframe's every edge
/// and overlays (a selection's highlight). Skinned meshes' edges follow
/// their pose, as their faces do.
extension _EditorLines on Renderer3D {
  /// [Render3DViewMode.wireframe]: every visible thing's edges.
  void _drawWireframe(GpuPass pass, GpuTexture? joints) {
    for (final (_, _, instance) in _opaque) {
      _drawInstanceEdges(pass, instance, joints);
    }
    for (final (_, _, instance) in _transparent) {
      _drawInstanceEdges(pass, instance, joints);
    }
    for (final batch in _batches) {
      _drawEdges(
        pass,
        batch.primitive,
        _batchBuffer(batch),
        batch.count,
        wireColor,
        xray: true,
      );
    }
    pass.setTopology(GpuTopology.triangles);
  }

  void _drawInstanceEdges(
    GpuPass pass,
    MeshInstance instance,
    GpuTexture? joints,
  ) {
    final skin = _skinned(instance) ? instance.skin : null;
    _drawEdges(
      pass,
      instance.primitive,
      _oneInstance(instance.world, skin),
      1,
      wireColor,
      xray: true,
      skin: skin,
      joints: joints,
    );
  }

  /// The lines drawn over the scene.
  void _drawOverlays(
    GpuPass pass,
    List<OverlayDraw> overlays,
    GpuTexture? joints,
  ) {
    for (final o in overlays) {
      final skin = o.primitive.skin != null ? o.skin : null;
      _drawEdges(
        pass,
        o.primitive,
        _oneInstance(o.world, skin),
        1,
        o.color,
        xray: o.xray,
        skin: skin,
        joints: joints,
      );
    }
    pass.setTopology(GpuTopology.triangles);
  }

  /// One instance at [world] (posed by [skin], when given), as a frame's
  /// data.
  GpuBufferView _oneInstance(Matrix4 world, SkinPalette? skin) {
    _writeInstance(_single, 0, world, skin);
    final floats = skin == null ? kBatchInstanceFloats : kSkinnedInstanceFloats;
    return device.frameData(_single.buffer.asByteData(0, floats * 4));
  }

  /// Draws [primitive]'s edges, [count] times as [instances] place them;
  /// posed by [skin] (its palette in [joints], or in a uniform block) when
  /// given. Nothing without edges ([ModelUploader.keepEdges]).
  void _drawEdges(
    GpuPass pass,
    GpuPrimitive primitive,
    GpuBufferView instances,
    int count,
    (double, double, double, double) color, {
    required bool xray,
    SkinPalette? skin,
    GpuTexture? joints,
  }) {
    final edges = primitive.edges;
    if (edges == null || primitive.edgeIndexCount == 0) return;
    final uniformSkins = skinning == SkinningMode.uniforms;
    final wire =
        _pipelines[skin == null
            ? Renderer3DPipelines.wire
            : uniformSkins
            ? Renderer3DPipelines.wireSkinnedUniform
            : Renderer3DPipelines.wireSkinned];
    final block = wire.uniformBlock('Overlay')!;
    final w = _writers.of(block)
      ..matrix4(block.offsetOf('view_projection')!, _gpuViewProjection)
      ..vec4(block.offsetOf('color')!, color.$1, color.$2, color.$3, color.$4)
      // Pulled towards the eye so an edge wins over its own faces.
      ..vec4(block.offsetOf('options')!, xray ? 0 : 0.0004, 0, 0, 0);
    pass
      ..setPipeline(wire)
      ..setTopology(GpuTopology.lines)
      ..setUniforms('Overlay', device.frameData(w.bytes))
      ..setDepth(test: !xray, write: false, compare: GpuCompare.lessEqual)
      ..setCull(GpuCull.none)
      ..setBlend(GpuBlend.alpha)
      ..setVertexBuffer(0, primitive.vertices.view());
    if (skin == null) {
      pass.setVertexBuffer(1, instances);
    } else {
      pass
        ..setVertexBuffer(1, primitive.skin!.view())
        ..setVertexBuffer(2, instances);
      if (uniformSkins) {
        pass.setUniforms('Skin', device.frameData(_paletteBlock(skin)));
      } else {
        pass.setTexture(
          'joint_texture',
          joints!,
          sampler: GpuSampler.nearestClamp,
          vertexStage: true,
        );
      }
    }
    pass
      ..setIndexBuffer(edges.view(), GpuIndexType.uint32)
      ..drawIndexed(primitive.edgeIndexCount, instances: count);
    stats.drawCalls++;
  }
}
