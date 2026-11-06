import 'package:just_dart/just_dart.dart';

import 'gpu_model.dart';
import 'skinning.dart';

/// Lines drawn over the scene: a primitive's edges where [world] puts it,
/// in [color] — a selection's highlight, a wireframe.
///
/// Needs the edges the uploader keeps when asked (`ModelUploader.keepEdges`);
/// a primitive without them is skipped.
final class OverlayDraw {
  /// [primitive]'s edges, placed by [world], in [color] (straight RGBA);
  /// posed by [skin] when the primitive is skinned.
  OverlayDraw(
    this.primitive,
    Matrix4 world, {
    this.color = const (1.0, 0.6, 0.1, 1.0),
    this.xray = false,
    this.skin,
  }) {
    this.world.setFrom(world);
  }

  /// Whose edges.
  final GpuPrimitive primitive;

  /// World from local.
  final Matrix4 world = Matrix4.identity();

  /// Straight RGBA.
  final (double, double, double, double) color;

  /// Drawn through whatever is in front of it, as well as where seen.
  final bool xray;

  /// A skinned primitive's posed palette (its instance's
  /// `MeshInstance.skin`): the edges follow the pose. Without it a skinned
  /// primitive's edges show its bind pose.
  final SkinPalette? skin;
}
