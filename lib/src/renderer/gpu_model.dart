import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import '../assets/block_compression.dart';
import '../assets/ktx2.dart';
import '../assets/model_clip_set.dart';
import '../assets/model_data.dart';
import '../assets/texture_decode.dart';
import '../assets/texture_image.dart';
import '../assets/vertex_packing.dart';
import '../gpu/gpu_device.dart';
import '../gpu/gpu_formats.dart';
import 'skinning.dart';
import 'texture_streaming.dart';

part 'model_uploader.dart';

/// A model uploaded to the GPU: its primitives' buffers, its materials'
/// textures, and the [data] it came from (without its images' pixels, which
/// live on the GPU now).
final class GpuModel {
  GpuModel._(
    this.data,
    this.meshes,
    this.materials,
    this.fallbackMaterial, [
    this.device,
  ]);

  /// Where its buffers live: where a posed copy's morphed vertices are
  /// made. Null for a model put together without one.
  final GpuDevice? device;

  /// The CPU model: meshes, nodes, skins, animations and materials. Its
  /// images are empty ([ModelData.withoutImages]).
  final ModelData data;

  /// Primitives, by mesh index then primitive.
  final List<List<GpuPrimitive>> meshes;

  /// Materials, by material index.
  final List<GpuMaterial> materials;

  /// The material for primitives that name none.
  final GpuMaterial fallbackMaterial;

  /// Its node tree, for posing it.
  late final Skeleton skeleton = Skeleton(data);

  /// About how much memory it holds, in bytes: its geometry twice (the
  /// GPU's buffers and the CPU copy [data] keeps), its levels' indices,
  /// and its textures as they are packed, with their mips — what a
  /// memory budget counts.
  late final int memoryBytes = () {
    var bytes = 0;
    for (final mesh in data.meshes) {
      for (final p in mesh.primitives) {
        // On the CPU as the model holds it; on the GPU packed, with 16-bit
        // indices where they fit.
        final vertices = p.vertices.lengthInBytes + (p.skin?.lengthInBytes ?? 0);
        var indices = p.indices.lengthInBytes;
        for (final l in p.lods) {
          indices += l.indices.lengthInBytes;
        }
        bytes += vertices + vertices ~/ 2 + indices + (p.vertexCount <= 65535 ? indices ~/ 2 : indices);
      }
    }
    final textures = <GpuTexture>{};
    for (final m in [...materials, fallbackMaterial]) {
      for (final (t, _) in m.textures) {
        if (t.desc.width > 1 || t.desc.height > 1) textures.add(t);
      }
    }
    for (final t in textures) {
      bytes += t.desc.bytes;
    }
    return bytes;
  }();

  /// This model with its materials' values replaced by [values] (one per
  /// material, in order), sharing its buffers and textures: what a
  /// material preview shows while the values change, uploading nothing.
  GpuModel withMaterialValues(List<Material3DData> values) {
    if (values.length != materials.length) {
      throw ArgumentError.value(
        values.length,
        'values',
        'expected ${materials.length} materials',
      );
    }
    return GpuModel._(
      data,
      meshes,
      [
        for (var i = 0; i < values.length; i++)
          GpuMaterial._(values[i], materials[i].textures),
      ],
      fallbackMaterial,
      device,
    );
  }

  /// Its animations, by name (a later one with the same name wins), and
  /// clips added for it from elsewhere — another model file's, bound to
  /// its skeleton — under keys of their own.
  late final ModelClipSet clips = ModelClipSet(data.animations);

  /// The material of [primitive].
  GpuMaterial materialOf(GpuPrimitive primitive) =>
      primitive.material == null || primitive.material! >= materials.length
      ? fallbackMaterial
      : materials[primitive.material!];
}

/// One primitive's vertex and index buffers.
final class GpuPrimitive {
  GpuPrimitive._(
    this.vertices,
    this.indices,
    this.indexCount,
    this.indexType,
    this.material,
    this.bounds,
    this.skin, {
    this.edges,
    this.edgeIndexCount = 0,
    this.data,
    this.lods = const [],
  });

  /// Its number in the frame [sortFrame], for sorting draws.
  @internal
  int sortId = 0;

  /// The frame [sortId] is of.
  @internal
  int sortFrame = -1;

  /// Its vertices as the GPU reads them, 32 bytes each (`VertexPacking`).
  final GpuBuffer vertices;

  /// Indices of [indexType].
  final GpuBuffer indices;

  /// How many indices to draw.
  final int indexCount;

  /// 16-bit when every index fits.
  final GpuIndexType indexType;

  /// Material index in its model, or null.
  final int? material;

  /// Local bounds.
  final Aabb3 bounds;

  /// Joints and weights of a skinned primitive, 16 bytes a vertex, else
  /// null.
  final GpuBuffer? skin;

  /// Its levels of detail after its own (level 1 on), each drawing these
  /// [vertices] with an index buffer of its own; null where the part is
  /// dropped at that level. Empty without levels of detail.
  final List<GpuPrimitive?> lods;

  /// What draws it at level of detail [level]: itself at 0 (and past its
  /// last level, its coarsest), null where it is dropped.
  GpuPrimitive? atLevel(int level) {
    if (level <= 0 || lods.isEmpty) return this;
    return lods[level > lods.length ? lods.length - 1 : level - 1];
  }

  /// This primitive drawing [vertices] — a morphed copy's — within
  /// [bounds], sharing its indices, skin and edges (and its levels of
  /// detail, drawing the same [vertices]).
  GpuPrimitive withVertices(GpuBuffer vertices, Aabb3 bounds) => GpuPrimitive._(
    vertices,
    indices,
    indexCount,
    indexType,
    material,
    bounds,
    skin,
    edges: edges,
    edgeIndexCount: edgeIndexCount,
    data: data,
    lods: [for (final l in lods) l?.withVertices(vertices, bounds)],
  );

  /// Its vertices and indices on the CPU, as uploaded (a model's are its
  /// `ModelData`'s own arrays, so keeping them costs nothing more): what
  /// decals are cut from. Null when the uploader was asked not to keep
  /// them ([ModelUploader.keepGeometry] off).
  final PrimitiveData? data;

  /// Its triangles' edges, each once, as pairs of 32-bit indices: what a
  /// wireframe or a selection's highlight draws. Kept only when the
  /// uploader was asked ([ModelUploader.keepEdges]); null otherwise.
  final GpuBuffer? edges;

  /// How many indices [edges] holds: two per edge.
  final int edgeIndexCount;

  /// The unique edges of the triangles in [indices], as index pairs: the
  /// lower index first, in the order the triangles come to them.
  ///
  /// The edges found so far are looked up in chained buckets, in typed
  /// arrays. A `Set` of both indices packed into one `int` took seconds for
  /// 100,000 triangles: such numbers' hashes collide.
  static Uint32List edgesOf(List<int> indices) {
    final list = indices is Uint32List ? indices : Uint32List.fromList(indices);
    final end = list.length - list.length % 3;
    var bits = 4;
    while (1 << bits < end >> 1) {
      bits++;
    }
    final mask = (1 << bits) - 1;
    // Edges are numbered from 1: 0 ends a chain.
    final first = Int32List(mask + 1), next = Int32List(end + 1);
    final out = Uint32List(end * 2);
    var count = 0;
    for (var t = 0; t < end; t += 3) {
      for (var k = 0; k < 3; k++) {
        final a = list[t + k], b = list[k == 2 ? t : t + k + 1];
        final lo = a < b ? a : b, hi = a < b ? b : a;
        // Vertices near each other fall into buckets near each other, and
        // the high bits folded in keep apart those of evenly spaced ones.
        final hash = lo * 31 + hi, bucket = (hash ^ (hash >> bits)) & mask;
        var edge = first[bucket];
        while (edge != 0 &&
            (out[2 * edge - 2] != lo || out[2 * edge - 1] != hi)) {
          edge = next[edge];
        }
        if (edge != 0) continue;
        out[2 * count] = lo;
        out[2 * count + 1] = hi;
        next[++count] = first[bucket];
        first[bucket] = count;
      }
    }
    return out.sublist(0, 2 * count);
  }
}

/// A material's textures and settings, ready to bind.
final class GpuMaterial {
  GpuMaterial._(this.data, this.textures);

  /// Its settings.
  final Material3DData data;

  /// Base colour, metal-rough, normal, occlusion, emissive — in that order;
  /// a missing one is a 1×1 default.
  final List<(GpuTexture, GpuSampler)> textures;

  /// Its number in the frame [sortFrame], for sorting draws.
  @internal
  int sortId = 0;

  /// The frame [sortId] is of.
  @internal
  int sortFrame = -1;

  /// Its maps whose big levels stream ([TextureStreaming]); null when
  /// none does.
  List<StreamedTexture>? streamed;

  /// The sampler uniform names, in [textures] order.
  static const List<String> textureNames = [
    'base_color_texture',
    'metallic_roughness_texture',
    'normal_texture',
    'occlusion_texture',
    'emissive_texture',
  ];
}
