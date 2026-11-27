import 'dart:math' as math;

import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import 'impostor.dart';
import 'lod_group.dart';

/// Levels of detail for an `InstanceBatch`: each copy (a tree, a rock, a
/// tuft of grass) drawn at the level its own size on screen picks — the
/// batch's primitive's levels (`GpuPrimitive.atLevel`), then, far enough,
/// an impostor — rather than the whole batch at one.
///
/// Nothing is kept from frame to frame: a copy near the line between two
/// levels is drawn at both, screen-door dithered by how far across the
/// line it is ([fadeBand]), so moving the camera slides it from one to the
/// other with no pop and no flicker; one near its cull size or the batch's
/// reach fades out the same way.
///
/// The parts of one model are batches of their own sharing the model's
/// [centre] and [radius] (each in its batch's copy space), so every part
/// of a copy switches together; the impostor is a batch of its own too
/// ([impostorBatch]).
final class BatchLod {
  /// Levels for copies whose bounding sphere is [centre] and [radius] in
  /// their own space.
  BatchLod({
    required this.centre,
    required this.radius,
    this.screenSizes = const [],
    this.cullScreenSize = 0,
    this.fadeBand = 0.1,
    this.shadowLevelOffset = 1,
    this.impostor,
    this.impostorScreenSize = 0,
    this.impostorBatch = false,
  });

  /// The middle of a copy's bounding sphere, in its own space.
  final Vector3 centre;

  /// The sphere's radius, in a copy's own space.
  final double radius;

  /// The screen size below which each mesh level after the first is drawn,
  /// falling (as a model's `ModelLodInfo.screenSizes`).
  final List<double> screenSizes;

  /// Below this screen size a copy is not drawn (it fades out just above
  /// it); 0: the renderer's (`LodSettings3D.cullScreenSize`).
  final double cullScreenSize;

  /// How wide the fade across a line is, as a share of the line: 0.1 fades
  /// from 10% before it to 10% after.
  final double fadeBand;

  /// How many levels coarser a copy's shadow is drawn.
  final int shadowLevelOffset;

  /// The model's impostor, once it is made: copies smaller on screen than
  /// [impostorScreenSize] show it instead of a mesh (until then, the
  /// coarsest mesh).
  final ImpostorSlot? impostor;

  /// The screen size below which a copy is its [impostor]; 0 never.
  final double impostorScreenSize;

  /// Whether this batch draws the copies' impostor (its primitive unused)
  /// rather than a part of their mesh.
  final bool impostorBatch;

  /// Mesh levels, the model's own included.
  int get meshLevels => screenSizes.length + 1;

  /// The level an impostor is.
  int get impostorLevel => meshLevels;

  /// Whether copies small enough are drawn as the impostor (it is made).
  bool get impostorReady =>
      impostorScreenSize > 0 && (impostor?.impostor != null);

  /// What a copy of screen size [s] (bias applied), [distance] metres
  /// away, is drawn as, into [out]: one level, or two while it crosses a
  /// line, each with its screen-door fade (the lit shaders' `normal_0.w`:
  /// above 0 the share drawn, below 0 the share left out, 0 whole); none
  /// when it is culled. [maxDistance] is the batch's reach.
  @internal
  void classify(
    double s,
    double distance,
    double maxDistance,
    LodSettings3D settings,
    LodPick out,
  ) {
    out
      ..levelA = -1
      ..fadeA = 0
      ..levelB = -1
      ..fadeB = 0;
    final w = math.max(fadeBand, 1e-3);
    final fade = settings.crossFade;
    // How much of it shows: faded out before its reach and its cull size.
    var presence = 1.0;
    if (maxDistance.isFinite) {
      if (distance >= maxDistance) return;
      final band = maxDistance * w;
      if (fade && distance > maxDistance - band) {
        presence = (maxDistance - distance) / band;
      }
    }
    final cull = cullScreenSize > 0 ? cullScreenSize : settings.cullScreenSize;
    if (cull > 0) {
      if (s <= cull) return;
      if (fade && s < cull * (1 + w)) {
        presence = math.min(presence, (s - cull) / (cull * w));
      }
    }
    final ready = impostorReady;
    final last = meshLevels - 1;
    // A level forced: that one, whole.
    final forced = settings.forceLevel;
    if (forced >= 0) {
      out
        ..levelA = forced >= meshLevels && ready
            ? impostorLevel
            : math.min(forced, math.min(last, settings.maxLevel))
        ..fadeA = presence < 1 ? math.max(presence, 1e-3) : 0;
      return;
    }
    // The lines it crosses, falling: each mesh level's, those under the
    // impostor's taken over by it.
    final imp = ready ? impostorScreenSize : 0.0;
    var level = 0, previous = 0, before = 0, after = 0;
    var line = -1.0;
    void cross(double t, int to) {
      if (s < t) level = to;
      if (fade && s > t * (1 - w) && s < t * (1 + w)) {
        line = t;
        before = previous;
        after = to;
      }
      previous = to;
    }

    for (var i = 0; i < screenSizes.length; i++) {
      final t = screenSizes[i];
      if (t <= imp) break;
      cross(t, math.min(i + 1, settings.maxLevel));
    }
    if (ready) cross(imp, impostorLevel);
    if (presence < 1) {
      // fading away: one level, a share of it
      out
        ..levelA = level
        ..fadeA = math.max(presence, 1e-3);
      return;
    }
    if (line > 0 && before != after) {
      // across a line: the coarser level's share grows as it shrinks
      final f = ((line * (1 + w) - s) / (2 * line * w)).clamp(1e-3, 1 - 1e-3);
      out
        ..levelA = before
        ..fadeA = -f
        ..levelB = after
        ..fadeB = f;
      return;
    }
    out.levelA = level;
  }

  /// The level a copy drawn at [level] casts its shadow at: [shadowLevelOffset]
  /// coarser, and a copy drawn as its impostor (a card turned to the camera,
  /// no shape to the sun) casts its coarsest mesh's, so its shadow does not
  /// go when it turns into one.
  @internal
  int shadowLevel(int level) =>
      math.min(level + shadowLevelOffset, meshLevels - 1);
}

/// What [BatchLod.classify] decided for one copy.
@internal
final class LodPick {
  /// The level drawn, -1 for none, and its fade.
  int levelA = -1;
  double fadeA = 0;

  /// The second level while it crosses a line, -1 for none, and its fade.
  int levelB = -1;
  double fadeB = 0;
}
