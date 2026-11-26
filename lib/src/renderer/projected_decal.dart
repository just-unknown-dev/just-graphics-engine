import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';

/// Floats a projected decal takes in the instance data its pass uploads:
///
/// | Floats | What |
/// |---|---|
/// | 0–15 | its box: world from the unit cube (−0.5..0.5), by columns |
/// | 16–27 | world into the box: the first three rows of the inverse |
/// | 28–31 | the texture's rectangle: u0, v0, u1, v1 |
/// | 32–35 | its tint (linear RGB), then how much shows (0–1) |
/// | 36–39 | the way it faces out of what it lies on (unit, world), then from what share of its half-depth it fades |
/// | 40–43 | the cosines it is wholly shown above and gone below, then two unused |
const int kProjectedDecalFloats = 44;

/// A decal projected onto whatever is drawn inside its box, each frame:
/// the scene's depth is read where the box covers the screen, and what lies
/// in the box is darkened by the decal's texture (its colour multiplied in
/// as far as its alpha says).
///
/// Unlike a decal cut from a surface's triangles it needs no geometry of
/// what it lies on — instance batches, terrain, a mesh of a million
/// triangles alike — and costs nothing to place; but it only darkens, it
/// is drawn onto whatever passes through its box (a character walking by
/// too), and it needs the scene's depth, drawn again for it each frame.
/// The renderer draws [Render3DScene.projectedDecals] after the cut decals,
/// all in one call, while [Renderer3D.projectedDecals] is on.
final class ProjectedDecal3D {
  /// A decal in [box] (world from the unit cube: its axes are its width,
  /// height and depth, its third axis pointing out of what it lies on).
  ProjectedDecal3D(
    Matrix4 box, {
    this.uv = const (0, 0, 1, 1),
    this.tint = (1, 1, 1),
    this.opacity = 1,
    this.cosStart = 0.42,
    this.cosEnd = 0.09,
    this.depthFade = 0.6,
  }) {
    setBox(box);
  }

  /// World from the unit cube.
  final Matrix4 box = Matrix4.identity();
  final Matrix4 _inverse = Matrix4.identity();
  final Aabb3 _bounds = Aabb3();

  /// (u0, v0, u1, v1) on the texture: the built-in decals' colour atlas.
  (double, double, double, double) uv;

  /// Linear RGB.
  (double, double, double) tint;

  /// How much shows, 0–1.
  double opacity;

  /// Wholly shown on surfaces facing within this cosine of its way out;
  /// gone below [cosEnd].
  double cosStart, cosEnd;

  /// From this share of its half-depth out from its middle it fades.
  double depthFade;

  /// Whether it is drawn.
  bool visible = true;

  /// Moves it to [m] (world from the unit cube).
  void setBox(Matrix4 m) {
    box.setFrom(m);
    _inverse
      ..setFrom(m)
      ..invert();
    (Aabb3()..setValues(-0.5, -0.5, -0.5, 0.5, 0.5, 0.5)).transformInto(
      m,
      _bounds,
    );
  }

  /// The world box holding it.
  Aabb3 get bounds => _bounds;

  /// Writes it at [o] in [out] ([kProjectedDecalFloats] floats).
  void writeInto(Float32List out, int o) {
    final b = box.storage, i = _inverse.storage;
    for (var k = 0; k < 16; k++) {
      out[o + k] = b[k];
    }
    // The inverse's rows (it is stored by columns).
    for (var r = 0; r < 3; r++) {
      out[o + 16 + r * 4] = i[r];
      out[o + 16 + r * 4 + 1] = i[4 + r];
      out[o + 16 + r * 4 + 2] = i[8 + r];
      out[o + 16 + r * 4 + 3] = i[12 + r];
    }
    // Its way out: the box's third axis.
    var ox = b[8], oy = b[9], oz = b[10];
    final l = ox * ox + oy * oy + oz * oz;
    if (l > 1e-24) {
      final s = 1 / math.sqrt(l);
      ox *= s;
      oy *= s;
      oz *= s;
    }
    out
      ..[o + 28] = uv.$1
      ..[o + 29] = uv.$2
      ..[o + 30] = uv.$3
      ..[o + 31] = uv.$4
      ..[o + 32] = tint.$1
      ..[o + 33] = tint.$2
      ..[o + 34] = tint.$3
      ..[o + 35] = opacity
      ..[o + 36] = ox
      ..[o + 37] = oy
      ..[o + 38] = oz
      ..[o + 39] = depthFade
      ..[o + 40] = cosStart
      ..[o + 41] = cosEnd
      ..[o + 42] = 0
      ..[o + 43] = 0;
  }
}
