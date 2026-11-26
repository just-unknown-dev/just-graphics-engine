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

    for (final (_, _, instance) in _opaque) {
      take(instance.skin, instance.primitive);
    }
    for (final (_, _, instance) in _transparent) {
      take(instance.skin, instance.primitive);
    }
    for (final (_, _, instance) in _viewmodelOpaque) {
      take(instance.skin, instance.primitive);
    }
    for (final (_, _, instance) in _viewmodelTransparent) {
      take(instance.skin, instance.primitive);
    }
    for (final casters in _casters) {
      for (final (_, _, instance) in casters) {
        take(instance.skin, instance.primitive);
      }
    }
    for (final overlay in scene.overlays) {
      take(overlay.skin, overlay.primitive);
    }
    // Decals on a skinned body share its palette.
    for (final (_, _, instance) in _decals) {
      take(instance.skin, instance.primitive);
    }
    if (_palettes.isEmpty) return null;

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
    GpuTexture? texture;
    while (texture == null && _spareJoints.isNotEmpty) {
      final spare = _spareJoints.removeLast();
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
    texture.upload(_jointData.buffer.asByteData(0, floats * 4));
    return texture;
  }

  /// [joints] is free to write again: the GPU has finished with it, or
  /// never got it.
  void _returnJoints(GpuTexture joints) {
    if (_spareJoints.length < 4) _spareJoints.add(joints);
  }
}
