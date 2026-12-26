import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_dart/just_dart.dart' show Vector3;

import '../assets/model_data.dart' show Light3DKind;
import 'lighting_3d.dart';
import 'render_3d_view.dart';

/// Which lights reach which part of a view: the view cut into cells, 16
/// across, 9 down and 24 deep (deeper the further off they are), each
/// listing the lights whose reach meets it. The lit shaders
/// (`shaders/core/lights.glsl`) find a surface's cell and go through its
/// list alone, so what a light costs goes by how much of the picture it
/// reaches, not by how many there are.
///
/// Built anew each frame; its arrays are kept, so building makes nothing to
/// collect.
final class LightGrid {
  /// Cells across, down and deep.
  static const int columns = 16, rows = 9, slices = 24;

  /// Cells in all.
  static const int cells = columns * rows * slices;

  /// The most lights a cell can list: what the packing leaves room for.
  static const int mostPerCell = 63;

  /// Everything nearer than this is in the first slice, metres.
  static const double nearest = 1;

  /// How many lights each cell lists.
  final Uint8List counts = Uint8List(cells);

  /// Where each cell's list starts in [list].
  final Uint32List firsts = Uint32List(cells);

  /// The cells' lists, one after another: indices of the lights built from.
  Uint16List list = Uint16List(1024);

  /// How much of [list] is used.
  int length = 0;

  /// The slice a depth is in: `log2(depth) * sliceScale + sliceBias`.
  double sliceScale = 0, sliceBias = 0;

  /// Lights left out of a cell that was full, summed over the cells.
  int dropped = 0;

  // What each light covers of each slice it reaches: the light, the slice
  // and the first and last column and row, four numbers each.
  Int32List _spans = Int32List(4 * 256);
  int _spanCount = 0;

  /// Lists [lights] (the first [count]) for [view]. A light's index is its
  /// place in [lights]; those first are kept where a cell has more than
  /// [perCell], or where all the lists would pass [mostEntries]. Every one
  /// has a range.
  void build(
    Render3DView view,
    List<Punctual3DLight> lights,
    int count, {
    int perCell = 32,
    int mostEntries = 32768,
  }) {
    final v = view.view.storage, p = view.projection.storage;
    // How far off the slices have to reach.
    var far = nearest * 4;
    for (var i = 0; i < count; i++) {
      final s = lights[i];
      far = math.max(far, _depth(v, s.reachCentre) + s.reachRadius);
    }
    sliceScale = slices / (math.log(far / nearest) / math.ln2);
    sliceBias = -math.log(nearest) / math.ln2 * sliceScale;

    _spanCount = 0;
    for (var i = 0; i < count; i++) {
      _cover(i, lights[i], v, p);
    }

    var most = perCell.clamp(1, mostPerCell);
    while (true) {
      _count(most);
      if (length <= mostEntries || most == 1) break;
      most = math.max(1, most ~/ 2);
    }
    _fill(most);
  }

  /// The cell a point is in, as the shaders work it out: (column, row,
  /// slice).
  (int, int, int) cellOf(Render3DView view, Vector3 point) {
    final v = view.view.storage, p = view.projection.storage;
    final x = v[0] * point.x + v[4] * point.y + v[8] * point.z + v[12];
    final y = v[1] * point.x + v[5] * point.y + v[9] * point.z + v[13];
    final z = _depth(v, point);
    final w = math.max(p[11] * z + p[15], 1e-4);
    final nx = (p[0] * x + p[8] * z + p[12]) / w;
    final ny = (p[5] * y + p[9] * z + p[13]) / w;
    return (
      ((nx * 0.5 + 0.5) * columns).floor().clamp(0, columns - 1),
      ((ny * 0.5 + 0.5) * rows).floor().clamp(0, rows - 1),
      _sliceOf(z),
    );
  }

  /// The lights cell (column, row, slice) lists.
  List<int> lightsOf(int column, int row, int slice) {
    final cell = (slice * rows + row) * columns + column;
    return [for (var i = 0; i < counts[cell]; i++) list[firsts[cell] + i]];
  }

  static double _depth(List<double> v, Vector3 p) =>
      v[2] * p.x + v[6] * p.y + v[10] * p.z + v[14];

  int _sliceOf(double depth) =>
      (math.log(math.max(depth, 1e-4)) / math.ln2 * sliceScale + sliceBias)
          .floor()
          .clamp(0, slices - 1);

  /// The depth [slice] starts at.
  double _startOf(int slice) =>
      math.pow(2, (slice - sliceBias) / sliceScale).toDouble();

  /// The cells light [index]'s reach may meet, a slice at a time.
  void _cover(
    int index,
    Punctual3DLight light,
    List<double> v,
    List<double> p,
  ) {
    final c = light.reachCentre;
    final r = light.reachRadius;
    final cx = v[0] * c.x + v[4] * c.y + v[8] * c.z + v[12];
    final cy = v[1] * c.x + v[5] * c.y + v[9] * c.z + v[13];
    final cz = _depth(v, c);
    if (cz + r <= 0) return;
    final from = _sliceOf(cz - r), to = _sliceOf(cz + r);
    for (var slice = from; slice <= to; slice++) {
      // The sphere's part between the slice's two depths.
      final lo = math.max(slice == 0 ? 0.0 : _startOf(slice), cz - r);
      final hi = slice == slices - 1
          ? cz + r
          : math.min(_startOf(slice + 1), cz + r);
      final away = cz < lo ? lo - cz : (cz > hi ? cz - hi : 0.0);
      final across = math.sqrt(math.max(0, r * r - away * away));
      final near = math.max(lo, 0.01), deep = math.max(hi, near);
      final x0 = _low((cx - across) * p[0] + p[12], p[8], near, deep, p);
      final x1 = _high((cx + across) * p[0] + p[12], p[8], near, deep, p);
      if (x0 > 1 || x1 < -1) continue;
      final y0 = _low((cy - across) * p[5] + p[13], p[9], near, deep, p);
      final y1 = _high((cy + across) * p[5] + p[13], p[9], near, deep, p);
      if (y0 > 1 || y1 < -1) continue;
      final at = _spanCount * 4;
      if (at + 4 > _spans.length) {
        _spans = Int32List(_spans.length * 2)..setAll(0, _spans);
      }
      _spans[at] = index;
      _spans[at + 1] = slice;
      _spans[at + 2] = _cell(x0, columns) << 8 | _cell(x1, columns);
      _spans[at + 3] = _cell(y0, rows) << 8 | _cell(y1, rows);
      _spanCount++;
    }
  }

  // The least and most of (side + z * skew) / w over depths near..deep.
  static double _low(
    double side,
    double skew,
    double near,
    double deep,
    List<double> p,
  ) => math.min(
    (side + near * skew) / (p[11] * near + p[15]),
    (side + deep * skew) / (p[11] * deep + p[15]),
  );

  static double _high(
    double side,
    double skew,
    double near,
    double deep,
    List<double> p,
  ) => math.max(
    (side + near * skew) / (p[11] * near + p[15]),
    (side + deep * skew) / (p[11] * deep + p[15]),
  );

  static int _cell(double ndc, int across) =>
      ((ndc.clamp(-1.0, 1.0) * 0.5 + 0.5) * across).floor().clamp(
        0,
        across - 1,
      );

  void _count(int most) {
    counts.fillRange(0, cells, 0);
    dropped = 0;
    var total = 0;
    for (var s = 0; s < _spanCount * 4; s += 4) {
      final slice = _spans[s + 1];
      final x0 = _spans[s + 2] >> 8, x1 = _spans[s + 2] & 255;
      final y0 = _spans[s + 3] >> 8, y1 = _spans[s + 3] & 255;
      for (var y = y0; y <= y1; y++) {
        final row = (slice * rows + y) * columns;
        for (var cell = row + x0; cell <= row + x1; cell++) {
          if (counts[cell] == most) {
            dropped++;
          } else {
            counts[cell]++;
            total++;
          }
        }
      }
    }
    length = total;
  }

  void _fill(int most) {
    if (list.length < length) {
      var room = list.length;
      while (room < length) {
        room *= 2;
      }
      list = Uint16List(room);
    }
    var at = 0;
    for (var cell = 0; cell < cells; cell++) {
      firsts[cell] = at;
      at += counts[cell];
    }
    // The same order again, so a full cell keeps the same ones.
    counts.fillRange(0, cells, 0);
    for (var s = 0; s < _spanCount * 4; s += 4) {
      final light = _spans[s], slice = _spans[s + 1];
      final x0 = _spans[s + 2] >> 8, x1 = _spans[s + 2] & 255;
      final y0 = _spans[s + 3] >> 8, y1 = _spans[s + 3] & 255;
      for (var y = y0; y <= y1; y++) {
        final row = (slice * rows + y) * columns;
        for (var cell = row + x0; cell <= row + x1; cell++) {
          final n = counts[cell];
          if (n == most) continue;
          list[firsts[cell] + n] = light;
          counts[cell] = n + 1;
        }
      }
    }
  }
}

/// The sphere a light's reach fits in, put on the light
/// ([Punctual3DLight.reachCentre], [Punctual3DLight.reachRadius]): round a
/// point light, its range; round a spot light's cone, less.
void placeReach(Punctual3DLight light) {
  final range = light.range!;
  final c = light.reachCentre..setFrom(light.position);
  if (light.kind != Light3DKind.spot || light.outerConeAngle >= math.pi / 2) {
    light.reachRadius = range;
    return;
  }
  final cos = math.cos(light.outerConeAngle);
  final d = light.direction;
  // Wider than 45°: round the rim. Narrower: through the tip and the rim.
  final along = light.outerConeAngle > math.pi / 4
      ? cos * range
      : range / (2 * cos);
  light.reachRadius = light.outerConeAngle > math.pi / 4
      ? math.sin(light.outerConeAngle) * range
      : along;
  c.setValues(c.x + d.x * along, c.y + d.y * along, c.z + d.z * along);
}
