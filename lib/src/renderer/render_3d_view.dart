import 'package:just_dart/just_dart.dart';

import 'look_settings.dart';

/// The camera a frame is drawn from, in the renderer's conventions: +Y
/// down, clip y down, depth 0..1 (`Matrix4Transforms.setPerspectiveYDown`).
final class Render3DView {
  /// World → camera.
  final Matrix4 view = Matrix4.identity();

  /// Camera → clip.
  final Matrix4 projection = Matrix4.identity();

  /// Camera → clip for [MeshLayer.viewmodel] instances — first-person hands
  /// with their own field of view and near plane — or null to draw them
  /// through [projection]. Either way the renderer keeps their depth in
  /// the nearest [viewmodelDepth] of the depth range, so they are drawn
  /// over the world.
  Matrix4? viewmodelProjection;

  /// The share of the depth range (0..1) [MeshLayer.viewmodel] instances
  /// are drawn into, nearest first. World geometry closer than that is
  /// only what sits right at [projection]'s near plane (within 0.56 cm of
  /// one 5 cm away).
  ///
  /// The depth is kept reversed, so this share of it is where the buffer's
  /// numbers are coarsest: a thinner slice cannot tell a finger from the
  /// grip under it.
  static const double viewmodelDepth = 0.1;

  /// Where the camera is.
  final Vector3 cameraPosition = Vector3.zero();

  /// Pixels to render.
  int width = 1;

  /// Pixels to render.
  int height = 1;

  /// The share of [width] and [height] the scene itself is drawn at, 0.25..1;
  /// the picture is made up to full size after: from the frames before with
  /// [TemporalSettings.enabled], else plainly.
  double sceneScale = 1;

  /// What is done to this view's picture; null as the renderer's own
  /// settings say.
  PostSettings3D? post;

  /// Set when the camera jumps (a cut, another camera): the next frame goes
  /// on from nothing the last one left. A long jump or a sharp turn is seen
  /// without it.
  bool cut = false;

  /// Sets [view] to look from [eye] at [target], with [up] (default -Y,
  /// the engine's up).
  void lookAt(Vector3 eye, Vector3 target, {Vector3? up}) {
    final u = up ?? Vector3(0, -1, 0);
    // The engine's camera looks along +Z with +Y down: forward f, right r =
    // up × f... with +Y down, screen-down is -up.
    final f = (target - eye)..normalize();
    final down = Vector3(-u.x, -u.y, -u.z);
    // right = down × forward (x right, y down, z forward is right-handed).
    final r = down.cross(f)..normalize();
    final d = f.cross(r);
    final m = view.storage;
    m[0] = r.x;
    m[4] = r.y;
    m[8] = r.z;
    m[1] = d.x;
    m[5] = d.y;
    m[9] = d.z;
    m[2] = f.x;
    m[6] = f.y;
    m[10] = f.z;
    m[3] = 0;
    m[7] = 0;
    m[11] = 0;
    m[12] = -(r.x * eye.x + r.y * eye.y + r.z * eye.z);
    m[13] = -(d.x * eye.x + d.y * eye.y + d.z * eye.z);
    m[14] = -(f.x * eye.x + f.y * eye.y + f.z * eye.z);
    m[15] = 1;
    cameraPosition.setFrom(eye);
  }
}
