import 'dart:typed_data';

import 'block_compression.dart';

/// One mip level of a texture, as the GPU takes it: plain pixels
/// ([RgbaImage]) or blocks ([PackedImage]).
sealed class LevelImage {
  const LevelImage();

  /// Width in pixels.
  int get width;

  /// Height in pixels.
  int get height;

  /// What is uploaded.
  Uint8List get data;

  /// How it is packed; null for plain pixels.
  BlockFormat? get packing;

  /// Whether a texture can start at it: a packed one's largest level is
  /// whole blocks, 4 pixels each way.
  bool get canBeTop => packing == null || (width % 4 == 0 && height % 4 == 0);

  /// Its pixels: itself, or its blocks unpacked (a device that can't sample
  /// them, a tool that reads them).
  RgbaImage unpacked();
}

/// An image as RGBA8 pixels.
final class RgbaImage extends LevelImage {
  /// [width] × [height] pixels in [pixels], rows top to bottom.
  const RgbaImage(this.width, this.height, this.pixels);

  @override
  final int width;

  @override
  final int height;

  /// Four bytes per pixel.
  final Uint8List pixels;

  @override
  Uint8List get data => pixels;

  @override
  BlockFormat? get packing => null;

  @override
  RgbaImage unpacked() => this;
}

/// An image packed in a GPU's 4 × 4 blocks: an eighth ([BlockFormat.etc2Rgb])
/// or a quarter of its size, on disk and in the GPU's memory.
final class PackedImage extends LevelImage {
  /// [width] × [height] pixels as [format]'s [blocks], row by row.
  const PackedImage(this.width, this.height, this.format, this.blocks);

  /// [image] packed.
  factory PackedImage.of(
    RgbaImage image,
    BlockFormat format, {
    bool perceptual = true,
  }) => PackedImage(
    image.width,
    image.height,
    format,
    BlockCompression.encode(
      image.pixels,
      image.width,
      image.height,
      format,
      perceptual: perceptual,
    ),
  );

  @override
  final int width;

  @override
  final int height;

  /// How it is packed.
  final BlockFormat format;

  /// The blocks.
  final Uint8List blocks;

  @override
  Uint8List get data => blocks;

  @override
  BlockFormat? get packing => format;

  @override
  RgbaImage unpacked() => RgbaImage(
    width,
    height,
    BlockCompression.decode(blocks, width, height, format),
  );
}
