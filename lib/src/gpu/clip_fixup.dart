import 'package:just_dart/just_dart.dart';

import 'gpu_formats.dart';

/// The one place the engine's clip space meets Flutter GPU's.
///
/// The renderer's projections put y **down** in clip space
/// (`Matrix4Transforms.setPerspectiveYDown`), the way a 2-D canvas works. Flutter GPU puts clip-space +Y at the **top** of the image
/// (measured; see ARCHITECTURE.md). The renderer multiplies every projection
/// by a y flip once, here, instead of every shader knowing about it.
///
/// Flipping y mirrors the image, so a triangle's winding as seen on screen
/// flips too: front faces are chosen with [frontFaceIsClockwise].
abstract final class ClipFixup {
  /// Writes [projection] with clip-space y negated into [out]. [out] may be
  /// [projection] itself.
  static void flipY(Matrix4 projection, Matrix4 out) {
    if (!identical(out, projection)) out.setFrom(projection);
    final s = out.storage;
    // Column-major: row 1 (clip y) is elements 1, 5, 9 and 13.
    s[1] = -s[1];
    s[5] = -s[5];
    s[9] = -s[9];
    s[13] = -s[13];
  }

  /// Turns [projection]'s depth round in place: 1 at the near plane, 0 at
  /// the far one. A float has most of its precision near 0, and a
  /// perspective view needs it far away: with [GpuFormat.depth32fStencil8]
  /// two surfaces centimetres apart are told apart 2 km off, which 0..1
  /// takes metres for. What is nearer is then greater ([GpuCompare]), and a
  /// pass clears its depth to 0.
  static void reverseDepth(Matrix4 projection) {
    final s = projection.storage;
    // Row 2 (clip z) is elements 2, 6, 10 and 14; row 3 is clip w.
    for (var c = 0; c < 16; c += 4) {
      s[c + 2] = s[c + 3] - s[c + 2];
    }
  }

  /// Whether, after [flipY], a triangle the engine considers front-facing
  /// (counter-clockwise around a normal pointing at the camera, as glTF
  /// winds them) has to be declared clockwise to Flutter GPU. It does not:
  /// `test/gpu/device_test.dart` ("back-face culling keeps a triangle that
  /// faces the camera") checks this.
  static const bool frontFaceIsClockwise = false;
}
