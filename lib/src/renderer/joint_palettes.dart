part of 'renderer_3d.dart';

/// The frame's joint texture: every palette a skinned draw reads, once.
extension _JointPalettes on Renderer3D {
  /// Gathers the palettes of every skinned instance and overlay drawn this
  /// frame into one joint texture (three texels per joint), one the GPU has
  /// finished with, so it never reads one being written. Where each starts
  /// is kept in [_paletteTexels].
  GpuTexture? _packPalettes(Render3DScene scene) {
    _palettes.clear();
    _paletteTexels.clear();
    _previousTexels.clear();
    var texels = 0;
    void take(SkinPalette? palette, GpuPrimitive primitive) {
      if (palette == null ||
          primitive.skin == null ||
          _paletteTexels.containsKey(palette)) {
        return;
      }
      _paletteTexels[palette] = texels;
      texels += palette.jointCount * 3;
      _palettes.add(palette);
    }

    void takeAll(_DrawQueue list) {
      if (!list.anySkin) return;
      for (var i = 0; i < list.length; i++) {
        final instance = list[i];
        take(instance.skin, instance.primitive);
      }
    }

    takeAll(_opaque);
    takeAll(_transparent);
    takeAll(_viewmodelOpaque);
    takeAll(_viewmodelTransparent);
    _casters.forEach(takeAll);
    for (var i = 0; i < _lightShadows.toDraw.length; i++) {
      takeAll(_faceCasters[i]);
    }
    for (final overlay in scene.overlays) {
      take(overlay.skin, overlay.primitive);
    }
    // Decals on a skinned body share its palette.
    takeAll(_decals);
    if (_palettes.isEmpty) return null;
    // What moved is also posed as it was.
    for (final instance in _movers) {
      final skin = instance.skin;
      if (skin == null || _previousTexels.containsKey(skin)) continue;
      _previousTexels[skin] = texels;
      texels += skin.jointCount * 3;
    }

    const width = Renderer3D.jointsPerRow * 3;
    final rows = (texels + width - 1) ~/ width;
    var height = 1;
    while (height < rows) {
      height *= 2;
    }
    final floats = width * height * 4;
    if (_jointData.length < floats) _jointData = Float32List(floats);
    for (final palette in _palettes) {
      _jointData.setAll(_paletteTexels[palette]! * 4, palette.rows);
      stats.joints += palette.jointCount;
    }
    _previousTexels.forEach((palette, texel) {
      _jointData.setAll(texel * 4, palette.rowsBefore);
      stats.joints += palette.jointCount;
    });
    return _floatTexture(_spareJoints, width, height, _jointData);
  }

  /// A [width] × [height] texture of the first floats of [data], one of
  /// [spares] where there is one that size.
  GpuTexture _floatTexture(
    List<GpuTexture> spares,
    int width,
    int height,
    Float32List data,
  ) {
    GpuTexture? texture;
    while (texture == null && spares.isNotEmpty) {
      final spare = spares.removeLast();
      if (spare.desc.height == height) texture = spare;
    }
    texture ??= device.createTexture(
      GpuTextureDesc(
        width: width,
        height: height,
        format: GpuFormat.rgba32f,
        storage: GpuStorage.host,
      ),
    );
    texture.upload(data.buffer.asByteData(0, width * height * 16));
    return texture;
  }

  /// The textures of a frame the GPU has finished with, or never got, are
  /// free to write again.
  void _returnFloats(GpuTexture? joints, GpuTexture? lightData) {
    if (joints != null && _spareJoints.length < 4) _spareJoints.add(joints);
    if (lightData != null && _spareLightData.length < 4) {
      _spareLightData.add(lightData);
    }
  }
}
