import 'dart:math' as math;

import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import 'render_3d_view.dart';

/// How shadow edges are smoothed.
enum ShadowFilter {
  /// Nine texels, each lit or not: the cheapest, its steps seen close by.
  quick,

  /// Sixteen texels weighed by where the point is between them: an even
  /// edge three texels wide.
  soft,

  /// Sharp where a thing touches what it shadows, wider the further it is
  /// from it ([ShadowSettings.softness]), as real sunlight. Up to 32 texels
  /// a pixel: for desktops. Point and spot lights' shadows are [soft].
  contact,
}

/// How the sun's shadows are drawn.
final class ShadowSettings {
  /// Whether the sun casts shadows.
  bool enabled = true;

  /// Texels along each side of a cascade's shadow map.
  int mapSize = 2048;

  /// How far from the camera shadows reach, in metres; over the last tenth
  /// of it they fade out.
  double distance = 40;

  /// Shadow maps over that distance, 1 to 4: a sharp one near the camera
  /// and each further one wider ([cascadeSplit]). Two do for 40 m, four
  /// for 200 m and more. Each costs a shadow pass.
  int cascades = 2;

  /// Where a cascade ends as a share of where the next one does; the last
  /// ends at [distance]. Four over 240 m at 0.25 end at 3.75, 15, 60 and
  /// 240 m.
  double cascadeSplit = 0.25;

  /// The third and fourth cascades are drawn again every so many frames, in
  /// turns: 2 draws one of them each frame. What moves out there has a
  /// shadow a frame old; the camera moving past what a map holds has it
  /// drawn at once. 1: every frame.
  int farFrames = 2;

  /// How edges are smoothed, the point and spot lights' too.
  ShadowFilter filter = ShadowFilter.quick;

  /// With [ShadowFilter.contact], how fast a shadow blurs: metres of blur
  /// for each metre behind the caster. The real sun's is about 0.01.
  double softness = 0.02;

  /// With [ShadowFilter.contact], the widest blur, metres.
  double maxBlur = 0.6;

  /// How dark shadows are: 0 none, 1 full.
  double strength = 1;

  /// How far behind the shadowed region, towards the sun, casters still
  /// count (a tall building out of view still shades the street), metres.
  double casterReach = 60;

  /// Receivers are pushed this many shadow-map texels along their normal
  /// before the test, against self-shadowing acne.
  double normalOffsetTexels = 1.5;

  /// Depth bias, metres.
  double depthBias = 0.02;
}

/// A sun shadow map's placement for one frame.
final class ShadowFit {
  /// World to the sun's view (rotation only; the box is in [projection]).
  final Matrix4 view = Matrix4.identity();

  /// The sun's box to the engine's clip space (x, y in -1..1, y down, depth
  /// 0..1).
  final Matrix4 projection = Matrix4.identity();

  /// `projection · view`.
  final Matrix4 viewProjection = Matrix4.identity();

  /// The box's half-width, metres.
  double radius = 0;

  /// One shadow-map texel, metres.
  double texelSize = 0;

  /// Depth covered from near to far, metres.
  double depthRange = 1;

  /// What the box holds, for culling casters.
  final Frustum frustum = Frustum();

  // The middle of what it was placed round and how far that reaches, on
  // the sun's plane.
  double _centreX = 0, _centreY = 0, _reach = 0;

  /// Whether this map, drawn some frames ago, still holds what [now] (the
  /// same cascade placed for this frame) is for.
  bool covers(ShadowFit now) {
    final a = view.storage, b = now.view.storage;
    // The sun's direction, to about half a degree.
    if (a[2] * b[2] + a[6] * b[6] + a[10] * b[10] < 0.99996) return false;
    final x = now._centreX - _centreX, y = now._centreY - _centreY;
    return math.sqrt(x * x + y * y) + now._reach <= radius;
  }

  /// Takes what [other] holds.
  void setFrom(ShadowFit other) {
    view.setFrom(other.view);
    projection.setFrom(other.projection);
    viewProjection.setFrom(other.viewProjection);
    frustum.setFromViewProjection(viewProjection);
    radius = other.radius;
    texelSize = other.texelSize;
    depthRange = other.depthRange;
    _centreX = other._centreX;
    _centreY = other._centreY;
    _reach = other._reach;
  }
}

/// Places sun shadow maps ([fit]); its scratch is its own, so fitting
/// allocates nothing. A renderer owns one.
final class ShadowFitter {
  final Matrix4 _inverse = Matrix4.identity();
  final Matrix4 _viewProjection = Matrix4.identity();
  final List<Vector3> _corners = [for (var i = 0; i < 8; i++) Vector3.zero()];
  final Vector3 _centre = Vector3.zero();
  final Vector3 _point = Vector3.zero();

  // The view frustum's corners in clip space: near (z = 0) then far (z = 1).
  static const List<double> _depths = [0.0, 1.0];
  static const List<double> _sides = [-1.0, 1.0];

  /// Places a shadow map for a sun shining along [direction] around what
  /// [view] sees from [from] to [to] metres along its direction (to
  /// [settings]' distance by default), into [out]. The box is the bounding
  /// sphere of that slice of the view (so it keeps its size as the camera
  /// turns) and moves in whole texels (so shadow edges don't crawl as the
  /// camera moves). With [spare], it is that share wider than it has to be,
  /// for a map kept while the camera moves on. False when there is nothing
  /// to fit.
  bool fit(
    Render3DView view,
    Vector3 direction,
    ShadowSettings settings,
    ShadowFit out, {
    double from = 0,
    double? to,
    double spare = 0,
  }) {
    if (direction.lengthSquared < 1e-12) return false;
    _viewProjection.setProduct(view.projection, view.view);
    if (_inverse.copyInverse(_viewProjection) == 0) return false;

    var i = 0;
    for (final z in _depths) {
      for (final y in _sides) {
        for (final x in _sides) {
          final corner = _corners[i++]..setValues(x, y, z);
          _inverse.transformPointInto(corner, corner);
        }
      }
    }
    // Cut the far corners at the shadow distance along the view direction.
    final v = view.view.storage;
    final fx = v[2], fy = v[6], fz = v[10];
    final eye = view.cameraPosition;
    double depthOf(Vector3 p) =>
        (p.x - eye.x) * fx + (p.y - eye.y) * fy + (p.z - eye.z) * fz;
    // A cascade covers [from]..[to] of that: its near corners move out too.
    final end = to ?? settings.distance;
    for (var c = 0; c < 4; c++) {
      final near = _corners[c], far = _corners[c + 4];
      final nx = near.x, ny = near.y, nz = near.z;
      final ex = far.x, ey = far.y, ez = far.z;
      final dn = depthOf(near), df = depthOf(far);
      final span = df - dn;
      double at(double depth) =>
          span > 1e-9 ? ((depth - dn) / span).clamp(0.0, 1.0) : 1.0;
      final tNear = at(math.max(from, dn)), tFar = at(math.min(end, df));
      near.setValues(
        nx + (ex - nx) * tNear,
        ny + (ey - ny) * tNear,
        nz + (ez - nz) * tNear,
      );
      far.setValues(
        nx + (ex - nx) * tFar,
        ny + (ey - ny) * tFar,
        nz + (ez - nz) * tFar,
      );
    }
    _centre.setZero();
    for (final p in _corners) {
      _centre.add(p);
    }
    _centre.scale(1 / 8);
    var radius = 0.0;
    for (final p in _corners) {
      radius = math.max(radius, p.distanceTo(_centre));
    }
    out._reach = radius;
    radius *= 1 + spare;
    // A size that only changes in sixteenths of a metre.
    radius = math.max(1 / 16, (radius * 16).ceilToDouble() / 16);

    lookAlong(direction, out.view);
    out.view.transformPointInto(_centre, _point);
    final texel = 2 * radius / settings.mapSize;
    final cx = (_point.x / texel).floorToDouble() * texel;
    final cy = (_point.y / texel).floorToDouble() * texel;
    final near = _point.z - radius - settings.casterReach;
    final far = _point.z + radius;
    out.projection.setOrthographicYDown(
      cx - radius,
      cx + radius,
      cy - radius,
      cy + radius,
      near,
      far,
    );
    out.viewProjection.setProduct(out.projection, out.view);
    out.frustum.setFromViewProjection(out.viewProjection);
    out
      .._centreX = _point.x
      .._centreY = _point.y
      ..radius = radius
      ..texelSize = texel
      ..depthRange = far - near;
    return true;
  }

  /// A view matrix (rotation only) looking along [direction], in the
  /// engine's camera convention (+X right, +Y down, +Z ahead).
  @internal
  static void lookAlong(Vector3 direction, Matrix4 out) {
    final length = direction.length;
    final fx = direction.x / length,
        fy = direction.y / length,
        fz = direction.z / length;
    // "Down" on the map: the world's down, unless the light falls straight
    // along it.
    final (dx, dy, dz) = fy.abs() > 0.99 ? (0.0, 0.0, 1.0) : (0.0, 1.0, 0.0);
    // right = down × forward, then down again = forward × right.
    var rx = dy * fz - dz * fy, ry = dz * fx - dx * fz, rz = dx * fy - dy * fx;
    final rl = math.sqrt(rx * rx + ry * ry + rz * rz);
    rx /= rl;
    ry /= rl;
    rz /= rl;
    final ux = fy * rz - fz * ry,
        uy = fz * rx - fx * rz,
        uz = fx * ry - fy * rx;
    final m = out.storage;
    m[0] = rx;
    m[4] = ry;
    m[8] = rz;
    m[1] = ux;
    m[5] = uy;
    m[9] = uz;
    m[2] = fx;
    m[6] = fy;
    m[10] = fz;
    m[3] = 0;
    m[7] = 0;
    m[11] = 0;
    m[12] = 0;
    m[13] = 0;
    m[14] = 0;
    m[15] = 1;
  }
}
