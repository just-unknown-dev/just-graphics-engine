import 'dart:math' as math;

import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import 'lod_group.dart';
import 'render_3d_scene.dart';

/// Hierarchical levels of detail: a group of still things (a 32 m cell of
/// a level, or a region of cells) drawn far away as one merged, simplified
/// mesh — its proxy, its materials baked into one atlas — instead of each
/// of them. `Render3DScene.hlodClusters`.
///
/// A cluster shows its [members] while it looks big, and its [proxy] once
/// it is smaller on screen than [screenSize] (by the bounding sphere of
/// [bounds], as a model's level of detail is picked), with a margin
/// against flicker, cross-fading the two (screen-door dithered) over
/// [fadeSeconds]. A cluster with a [parent] (a cell in a region) is not
/// drawn at all, members nor proxy, while the parent shows its own proxy.
///
/// The renderer decides once a frame, parents first, and tells each member
/// and proxy what to do: hidden, faded, or drawn as it is.
final class HlodCluster {
  /// A cluster whose [proxy] stands for [members] below [screenSize].
  HlodCluster({
    required this.proxy,
    required this.members,
    required this.bounds,
    required this.screenSize,
    this.parent,
    this.level = 1,
    this.fadeSeconds = 0.3,
  });

  /// What draws it from far away (its merged, simplified mesh).
  final List<MeshInstance> proxy;

  /// What it stands for: the instances drawn while it is near.
  final List<MeshInstance> members;

  /// Everything it holds, in the world.
  final Aabb3 bounds;

  /// Below this screen size (its bounding sphere's diameter as a share of
  /// the view's height) its proxy is drawn.
  double screenSize;

  /// The cluster whose proxy also stands for this one (a cell's region).
  final HlodCluster? parent;

  /// 1 for a cell, 2 for a region: for the debug view and stats.
  final int level;

  /// How long a switch fades.
  double fadeSeconds;

  /// Whether it is used at all (off: its members drawn as they are).
  bool enabled = true;

  // ── What the renderer decided ──

  /// How much of the proxy shows: 0 its members alone, 1 its proxy alone,
  /// between: both, dithered.
  double toward = 0;

  /// Whether its parent's proxy stands for it this frame (wholly: nothing
  /// of it is drawn).
  bool covered = false;

  /// How far, in the parent's fade, the parent's proxy has come (1: this
  /// cluster is not drawn at all).
  double coveredBy = 0;

  bool _far = false;
  int _pickedFrame = -1;
  double _time = 0;
  bool _placed = false;
  final Vector3 _centre = Vector3.zero();

  /// Decides for a frame ([frame], at [time] seconds) seen from [eye]
  /// through [projection]: whether it shows its proxy, and how far a fade
  /// has come. Parents first: a cluster asks its [parent].
  @internal
  void pick(int frame, Vector3 eye, Matrix4 projection, double time, LodSettings3D settings, {required bool fades}) {
    if (_pickedFrame == frame) return;
    _pickedFrame = frame;
    final p = parent;
    if (p != null) p.pick(frame, eye, projection, time, settings, fades: fades);
    final dt = _placed ? math.max(0.0, time - _time) : 0.0;
    _time = time;
    bounds.centerInto(_centre);
    final dx = bounds.max.x - bounds.min.x, dy = bounds.max.y - bounds.min.y, dz = bounds.max.z - bounds.min.z;
    final radius = 0.5 * math.sqrt(dx * dx + dy * dy + dz * dz);
    final d = _centre.distanceTo(eye);
    final ps = projection.storage;
    final size = ps[15] != 0 ? radius * ps[5] : (d <= radius ? double.infinity : radius * ps[5] / d);
    final s = size * settings.bias;
    // far: below its size (back once a margin bigger)
    if (!enabled || proxy.isEmpty) {
      _far = false;
    } else if (settings.forceLevel >= 0) {
      _far = settings.forceLevel >= level;
    } else {
      _far = _far ? s < screenSize * (1 + settings.hysteresis) : s < screenSize;
    }
    final target = _far ? 1.0 : 0.0;
    if (!fades || !_placed || fadeSeconds <= 0) {
      toward = target;
    } else {
      final step = dt / fadeSeconds;
      toward = target > toward ? math.min(target, toward + step) : math.max(target, toward - step);
    }
    _placed = true;
    // the parent's proxy over this one
    coveredBy = p == null ? 0 : math.max(p.toward, p.coveredBy);
    covered = coveredBy >= 1;
  }

  /// Starts it afresh: its next pick takes its state at once.
  void reset() {
    _placed = false;
    _far = false;
    toward = 0;
    covered = false;
    coveredBy = 0;
  }
}
