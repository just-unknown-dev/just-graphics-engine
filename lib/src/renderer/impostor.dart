import 'package:just_dart/just_dart.dart';

import '../gpu/gpu_device.dart';
import 'gpu_model.dart';

/// How a model's impostor is made: `Renderer3D.impostorOf`.
final class ImpostorSettings {
  /// Pictures [frames] a side over the hemisphere above the model, each
  /// [framePixels] across.
  const ImpostorSettings({this.frames = 8, this.framePixels = 128});

  /// A phone's: 8 × 8 pictures of 64 pixels (512 × 512, about 2 MB).
  static const ImpostorSettings phone = ImpostorSettings(framePixels: 64);

  /// A desktop's: 8 × 8 pictures of 128 pixels (1024 × 1024, about 8 MB).
  static const ImpostorSettings desktop = ImpostorSettings();

  /// Pictures a side of the atlas (an octahedral grid over the hemisphere
  /// above the model, the horizon at its edge).
  final int frames;

  /// Pixels across one picture.
  final int framePixels;

  /// Pixels across the atlas.
  int get atlasPixels => frames * framePixels;

  @override
  bool operator ==(Object other) =>
      other is ImpostorSettings &&
      other.frames == frames &&
      other.framePixels == framePixels;

  @override
  int get hashCode => Object.hash(frames, framePixels);
}

/// A model's impostor: pictures of it taken from all around and above (an
/// octahedral grid of directions over the hemisphere above it), its
/// colours in one atlas and its surface's facing in another, drawn far
/// away as one card turned to the camera — the three pictures nearest the
/// way it is seen blended, lit like the model by the sun, the lights and
/// the sky.
final class GpuImpostor {
  /// An impostor of [frames] × [frames] pictures.
  GpuImpostor({
    required this.albedo,
    required this.normals,
    required this.frames,
    required this.centre,
    required this.radius,
    required this.quad,
  });

  /// Each picture's colour, premultiplied by how much of the pixel the
  /// model covers (alpha).
  final GpuTexture albedo;

  /// Each picture's surface facing, in the model's own space (xyz, 0..1),
  /// and roughness (w).
  final GpuTexture normals;

  /// Pictures a side.
  final int frames;

  /// The middle of the model's bounding sphere, in its own space: the
  /// card's middle.
  final Vector3 centre;

  /// The sphere's radius: half the card's side.
  final double radius;

  /// The card: two triangles, corners at ±1.
  final GpuPrimitive quad;
}

/// Where a model's impostor will be once it is made (a moment after it is
/// asked for: it is drawn on the GPU, then read back for mipmaps).
final class ImpostorSlot {
  /// A slot to be filled.
  ImpostorSlot();

  /// The impostor, once made.
  GpuImpostor? impostor;

  /// Why it could not be made, if it could not.
  Object? error;

  /// Bumped when [impostor] arrives: what a provider's revision can watch.
  int revision = 0;
}
