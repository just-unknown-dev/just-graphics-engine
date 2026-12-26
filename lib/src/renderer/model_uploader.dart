part of 'gpu_model.dart';

/// 1×1 textures standing in for a material's missing maps: white (base
/// colour, metal-rough, occlusion, emissive — so factors apply alone) and a
/// flat normal.
final class DefaultTextures {
  /// Creates them on [device].
  DefaultTextures(GpuDevice device)
    : whiteSrgb = _solid(device, [255, 255, 255, 255], GpuFormat.rgba8Srgb),
      white = _solid(device, [255, 255, 255, 255], GpuFormat.rgba8),
      black = _solid(device, [0, 0, 0, 255], GpuFormat.rgba8),
      flatNormal = _solid(device, [128, 128, 255, 255], GpuFormat.rgba8),
      blackCube = _cube(device);

  /// White, sRGB.
  final GpuTexture whiteSrgb;

  /// White, linear.
  final GpuTexture white;

  /// Black, linear: no bloom.
  final GpuTexture black;

  /// (0, 0, 1) in tangent space.
  final GpuTexture flatNormal;

  /// A black cube: bound where there is no environment map.
  final GpuTexture blackCube;

  static GpuTexture _cube(GpuDevice device) {
    final t = device.createTexture(
      const GpuTextureDesc(
        width: 1,
        height: 1,
        format: GpuFormat.rgba8,
        storage: GpuStorage.host,
        cube: true,
      ),
    );
    for (var face = 0; face < 6; face++) {
      t.upload(
        Uint8List.fromList([0, 0, 0, 255]).buffer.asByteData(),
        slice: face,
      );
    }
    return t;
  }

  static GpuTexture _solid(GpuDevice device, List<int> rgba, GpuFormat format) {
    final t = device.createTexture(
      GpuTextureDesc(
        width: 1,
        height: 1,
        format: format,
        storage: GpuStorage.host,
      ),
    );
    t.upload(Uint8List.fromList(rgba).buffer.asByteData());
    return t;
  }
}

/// Uploads [ModelData] to a [GpuDevice].
final class ModelUploader {
  /// An uploader filling missing maps from [defaults].
  ModelUploader(this.device, this.defaults);

  /// Where buffers and textures are created.
  final GpuDevice device;

  /// Stand-ins for missing maps.
  final DefaultTextures defaults;

  /// Whether each primitive keeps its edges ([GpuPrimitive.edges]) for
  /// lines drawn over the scene: on in an editor, off in a game, which
  /// never draws them.
  bool keepEdges = false;

  /// Whether primitives keep their vertices and indices on the CPU
  /// ([GpuPrimitive.data]), for decals to be cut from. On by default: a
  /// model's are the arrays its `ModelData` holds anyway; a shape's or a
  /// provider's cost their size again.
  bool keepGeometry = true;

  /// Whether textures are decoded and uploaded. Off where nothing is drawn
  /// (a null device standing in for a GPU that isn't there): every map is
  /// then its 1×1 default, and no image is decoded or mipped.
  bool decodeTextures = true;

  /// Texture mip streaming, the renderer's: while it is on, a model
  /// uploaded with a `reload` has its big maps uploaded small, their big
  /// levels read again when seen.
  TextureStreaming? streaming;

  /// Uploads [data]: buffers now, then each texture it uses, decoded once
  /// per image and colour space, with a full mip chain when its sampler
  /// mipmaps. The model keeps [data] without its images' pixels.
  ///
  /// With [reload] (the model read again) and [streaming] on, a map bigger
  /// than its start size is uploaded from that size down, its bigger
  /// levels read through [reload] when it is seen big enough to need them.
  Future<GpuModel> upload(
    ModelData data, {
    Future<ModelData?> Function()? reload,
  }) async {
    final meshes = [
      for (final mesh in data.meshes)
        [for (final p in mesh.primitives) _primitive(p)],
    ];
    final stream = streaming;
    final streams = stream != null && stream.enabled && reload != null && decodeTextures;
    final cache = <(int, bool), Future<(GpuTexture?, StreamedTexture?)>>{};
    Future<((GpuTexture, GpuSampler), StreamedTexture?)> texture(
      TextureRef? ref,
      GpuTexture fallback, {
      required bool srgb,
    }) async {
      if (ref == null || ref.texture >= data.textures.length) {
        return ((fallback, GpuSampler.linearRepeat), null);
      }
      final index = ref.texture;
      final tex = data.textures[index];
      final (gpu, streamed) = await (cache[(index, srgb)] ??= () async {
        final levels = await _levelsOf(data, tex, srgb);
        if (levels == null) return (null, null);
        final top = math.max(levels.first.width, levels.first.height);
        if (!streams || levels.length < 2 || top <= stream.startSize) {
          return (textureOf(levels, srgb: srgb), null);
        }
        var first = 0;
        while (first < levels.length - 1 && math.max(levels[first].width, levels[first].height) > stream.startSize) {
          first++;
        }
        final small = textureOf(levels.sublist(first), srgb: srgb);
        final streamed = StreamedTexture(
          small: small,
          fullSize: top,
          levels: levels.length,
          format: srgb ? GpuFormat.rgba8Srgb : GpuFormat.rgba8,
          load: () async {
            final again = await reload();
            if (again == null || index >= again.textures.length) return null;
            return _levelsOf(again, again.textures[index], srgb);
          },
        );
        stream.add(streamed);
        return (small, streamed);
      }());
      return ((gpu ?? fallback, _sampler(tex.sampler)), streamed);
    }

    final materials = <GpuMaterial>[];
    for (final m in data.materials) {
      final maps = [
        await texture(m.baseColorTexture, defaults.whiteSrgb, srgb: true),
        await texture(
          m.metallicRoughnessTexture,
          defaults.white,
          srgb: false,
        ),
        await texture(m.normalTexture, defaults.flatNormal, srgb: false),
        await texture(m.occlusionTexture, defaults.white, srgb: false),
        await texture(m.emissiveTexture, defaults.whiteSrgb, srgb: true),
      ];
      final material = GpuMaterial._(m, [for (final (t, _) in maps) t]);
      for (var slot = 0; slot < maps.length; slot++) {
        final streamed = maps[slot].$2;
        if (streamed == null) continue;
        streamed.users.add((material, slot));
        (material.streamed ??= []).add(streamed);
      }
      materials.add(material);
    }
    final fallback = GpuMaterial._(Material3DData.fallback, [
      (defaults.whiteSrgb, GpuSampler.linearRepeat),
      (defaults.white, GpuSampler.linearRepeat),
      (defaults.flatNormal, GpuSampler.linearRepeat),
      (defaults.white, GpuSampler.linearRepeat),
      (defaults.whiteSrgb, GpuSampler.linearRepeat),
    ]);
    return GpuModel._(
      data.withoutImages(),
      meshes,
      materials,
      fallback,
      device,
    );
  }

  /// Uploads one primitive's buffers: a mesh made in code (a shape).
  GpuPrimitive uploadPrimitive(PrimitiveData primitive) =>
      _primitive(primitive);

  /// [primitive] with other [indices] (triangles over the same vertices),
  /// sharing its vertices on the GPU: parts of a merged mesh taken out of
  /// it. No levels of detail of its own.
  GpuPrimitive withIndices(GpuPrimitive primitive, Uint32List indices) {
    final small = primitive.indexType == GpuIndexType.uint16;
    final edges = keepEdges ? GpuPrimitive.edgesOf(indices) : null;
    final data = primitive.data;
    return GpuPrimitive._(
      primitive.vertices,
      device.createBuffer(
        small
            ? Uint16List.fromList(indices).buffer.asByteData()
            : ByteData.sublistView(indices),
      ),
      indices.length,
      primitive.indexType,
      primitive.material,
      primitive.bounds,
      primitive.skin,
      edges: edges == null || edges.isEmpty
          ? null
          : device.createBuffer(edges.buffer.asByteData()),
      edgeIndexCount: edges?.length ?? 0,
      data: data == null
          ? null
          : PrimitiveData(
              vertices: data.vertices,
              indices: indices,
              material: data.material,
              bounds: data.bounds,
              hasTangents: data.hasTangents,
              skin: data.skin,
            ),
    );
  }

  /// A material of [data] drawing [baseColor] (its texture and sampler)
  /// where it has one, and the default maps everywhere else: a material
  /// made in code (a shape's), sharing textures it was given.
  ///
  /// [maps] gives any of the five — base colour, metal-rough, normal,
  /// occlusion, emissive, in that order; a null one is the default — and
  /// wins over [baseColor]. A layered material ([Material3DData.layered])
  /// passes its four colour layers as the first four.
  GpuMaterial material(
    Material3DData data, {
    (GpuTexture, GpuSampler)? baseColor,
    List<(GpuTexture, GpuSampler)?>? maps,
  }) {
    (GpuTexture, GpuSampler) at(int i, (GpuTexture, GpuSampler) fallback) =>
        (maps != null && i < maps.length ? maps[i] : null) ?? fallback;
    // A layer missing from a layered material is plain white, not a
    // normal map's flat blue.
    final layered = data.layered;
    return GpuMaterial._(data, [
      at(0, baseColor ?? (defaults.whiteSrgb, GpuSampler.linearRepeat)),
      at(1, (defaults.white, GpuSampler.linearRepeat)),
      at(2, (
        layered ? defaults.whiteSrgb : defaults.flatNormal,
        GpuSampler.linearRepeat,
      )),
      at(3, (defaults.white, GpuSampler.linearRepeat)),
      at(4, (defaults.whiteSrgb, GpuSampler.linearRepeat)),
    ]);
  }

  /// Decodes the encoded image [bytes] (PNG, JPEG, …) and uploads it with
  /// a full chain of mips, as a colour ([srgb]) or a data map; null when
  /// it cannot be decoded, or [decodeTextures] is off.
  Future<GpuTexture?> uploadImage(Uint8List bytes, {bool srgb = true}) =>
      _texture(
        ModelData(
          name: 'image',
          meshes: const [],
          materials: const [],
          textures: const [TextureData(0, SamplerData())],
          images: [ImageData(bytes, null, 'image')],
          nodes: const [],
          roots: const [],
          lights: const [],
          bounds: Aabb3(),
        ),
        const TextureData(0, SamplerData()),
        srgb,
      );

  GpuPrimitive _primitive(PrimitiveData p) {
    final small = p.vertexCount <= 65535;
    final ByteData indexBytes;
    if (small) {
      indexBytes = Uint16List.fromList(p.indices).buffer.asByteData();
    } else {
      indexBytes = Uint32List.fromList(p.indices).buffer.asByteData();
    }
    final edges = keepEdges ? GpuPrimitive.edgesOf(p.indices) : null;
    final vertices = device.createBuffer(
      p.vertices.buffer.asByteData(
        p.vertices.offsetInBytes,
        p.vertices.lengthInBytes,
      ),
    );
    final skin = p.skin == null
        ? null
        : device.createBuffer(
            p.skin!.buffer.asByteData(
              p.skin!.offsetInBytes,
              p.skin!.lengthInBytes,
            ),
          );
    final type = small ? GpuIndexType.uint16 : GpuIndexType.uint32;
    // Each level of detail: the same vertices (and skin), indices of its own.
    final lods = [
      for (final l in p.lods)
        l.isEmpty
            ? null
            : GpuPrimitive._(
                vertices,
                device.createBuffer(
                  small
                      ? Uint16List.fromList(l.indices).buffer.asByteData()
                      : Uint32List.fromList(l.indices).buffer.asByteData(),
                ),
                l.indices.length,
                type,
                p.material,
                p.bounds,
                skin,
                data: keepGeometry ? p : null,
              ),
    ];
    return GpuPrimitive._(
      vertices,
      device.createBuffer(indexBytes),
      p.indices.length,
      type,
      p.material,
      p.bounds,
      skin,
      edges: edges == null || edges.isEmpty
          ? null
          : device.createBuffer(edges.buffer.asByteData()),
      edgeIndexCount: edges?.length ?? 0,
      data: keepGeometry ? p : null,
      lods: lods,
    );
  }

  Future<GpuTexture?> _texture(
    ModelData data,
    TextureData tex,
    bool srgb,
  ) async {
    final levels = await _levelsOf(data, tex, srgb);
    return levels == null ? null : textureOf(levels, srgb: srgb);
  }

  /// [tex]'s levels, largest first: a cooked model's as cooked, else its
  /// image decoded and (when its sampler mipmaps) mipped. Null when there
  /// is none or [decodeTextures] is off.
  Future<List<RgbaImage>?> _levelsOf(
    ModelData data,
    TextureData tex,
    bool srgb,
  ) async {
    if (!decodeTextures) return null;
    final imageIndex = tex.image;
    if (imageIndex == null || imageIndex >= data.images.length) return null;
    final image = data.images[imageIndex];
    final mipmapped =
        tex.sampler.minFilter >= 9984 && tex.sampler.minFilter <= 9987;
    final cooked = image.levels;
    if (cooked != null && cooked.isNotEmpty) {
      // Cooked: decoded and mipped already.
      return mipmapped ? cooked.toList() : [cooked.first];
    }
    if (image.bytes.isEmpty) return null;
    final RgbaImage decoded;
    try {
      decoded = await decodeImage(image.bytes);
    } on Object {
      return null;
    }
    return mipmapped
        ? await buildMips(
            decoded,
            srgb: srgb,
            maxLevels: device.maxMipLevels(decoded.width, decoded.height),
          )
        : [decoded];
  }

  /// A texture of [levels] (largest first; as many as the device allows a
  /// texture that size), sRGB colour or ([srgb] false) data.
  GpuTexture textureOf(List<RgbaImage> levels, {required bool srgb}) {
    final top = levels.first;
    final count = math.min(levels.length, device.maxMipLevels(top.width, top.height));
    final texture = device.createTexture(
      GpuTextureDesc(
        width: top.width,
        height: top.height,
        format: srgb ? GpuFormat.rgba8Srgb : GpuFormat.rgba8,
        storage: GpuStorage.host,
        mipLevels: count,
      ),
    );
    for (var level = 0; level < count; level++) {
      texture.upload(
        levels[level].pixels.buffer.asByteData(
          levels[level].pixels.offsetInBytes,
          levels[level].pixels.lengthInBytes,
        ),
        mipLevel: level,
      );
    }
    return texture;
  }

  static GpuSampler _sampler(SamplerData s) {
    GpuAddress address(int wrap) => switch (wrap) {
      33071 => GpuAddress.clamp,
      33648 => GpuAddress.mirror,
      _ => GpuAddress.repeat,
    };
    final min = s.minFilter;
    return GpuSampler(
      magFilter: s.magFilter == 9728 ? GpuFilter.nearest : GpuFilter.linear,
      minFilter: (min == 9728 || min == 9984 || min == 9986)
          ? GpuFilter.nearest
          : GpuFilter.linear,
      mipFilter: (min == 9984 || min == 9985)
          ? GpuFilter.nearest
          : GpuFilter.linear,
      addressU: address(s.wrapS),
      addressV: address(s.wrapT),
    );
  }
}
