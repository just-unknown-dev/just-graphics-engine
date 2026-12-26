part of 'renderer_3d.dart';

/// A frame's draws of one kind, in the order they are drawn: each one's
/// sort key, its distance and its instance, in arrays kept from frame to
/// frame, so that thousands of draws a frame leave nothing to collect.
final class _DrawQueue {
  Float64List _keys = Float64List(256);
  Float64List _distances = Float64List(256);
  Int32List _order = Int32List(256);
  final List<MeshInstance?> _items = [];
  int _length = 0;
  bool _anySkin = false;

  /// Whether anything in it follows a pose.
  bool get anySkin => _anySkin;

  int get length => _length;
  bool get isEmpty => _length == 0;
  bool get isNotEmpty => _length != 0;

  void clear() {
    // What it held is let go of; the room is kept.
    _items.fillRange(0, _length, null);
    _length = 0;
    _anySkin = false;
  }

  /// Adds [instance] as the last draw. [key] is a [SortKey] (under 2^52, so
  /// a double holds it exactly).
  void add(int key, double distance, MeshInstance instance) {
    final i = _length;
    if (i == _keys.length) {
      _keys = Float64List(i * 2)..setAll(0, _keys);
      _distances = Float64List(i * 2)..setAll(0, _distances);
      _order = Int32List(i * 2)..setAll(0, _order);
    }
    _keys[i] = key.toDouble();
    _distances[i] = distance;
    _order[i] = i;
    if (i == _items.length) {
      _items.add(instance);
    } else {
      _items[i] = instance;
    }
    _length = i + 1;
    if (instance.skin != null) _anySkin = true;
  }

  /// The [i]th draw's instance.
  MeshInstance operator [](int i) => _items[_order[i]]!;

  /// The [i]th draw's key without its depth ([SortKey.batchOf]): equal for
  /// opaque draws of one pipeline, material and mesh.
  double groupOf(int i) => (_keys[_order[i]] / 256).floorToDouble();

  /// Adds [from]'s [i]th draw as the last.
  void addFrom(_DrawQueue from, int i) {
    final o = from._order[i];
    add(from._keys[o].toInt(), from._distances[o], from._items[o]!);
  }

  /// Keeps only the draws [keep] says yes to, in their order.
  void retain(bool Function(int i) keep) {
    var kept = 0;
    for (var i = 0; i < _length; i++) {
      if (keep(i)) _order[kept++] = _order[i];
    }
    // The instances are in the order added: put those kept first.
    final items = [for (var i = 0; i < kept; i++) _items[_order[i]]!];
    final keys = [for (var i = 0; i < kept; i++) _keys[_order[i]]];
    final distances = [for (var i = 0; i < kept; i++) _distances[_order[i]]];
    clear();
    for (var i = 0; i < kept; i++) {
      add(keys[i].toInt(), distances[i], items[i]);
    }
  }

  /// Smallest key first.
  void sortByKey() => _sort(0, _length - 1, byDistance: false);

  /// Furthest first; as far, by key.
  void sortBackToFront() => _sort(0, _length - 1, byDistance: true);

  // Whether draw [a] goes before draw [b]; the one added first when nothing
  // else tells them apart, so equal draws keep one order.
  bool _before(int a, int b, bool byDistance) {
    if (byDistance) {
      final x = _distances[a], y = _distances[b];
      if (x != y) return x > y;
    }
    final x = _keys[a], y = _keys[b];
    if (x != y) return x < y;
    return a < b;
  }

  void _sort(int lo, int hi, {required bool byDistance}) {
    final order = _order;
    var from = lo, to = hi;
    while (to - from > 12) {
      // The middle of three as the pivot: a list nearly in order (as last
      // frame's was) is the common one.
      final mid = (from + to) >> 1;
      if (_before(order[mid], order[from], byDistance)) _swap(order, from, mid);
      if (_before(order[to], order[from], byDistance)) _swap(order, from, to);
      if (_before(order[to], order[mid], byDistance)) _swap(order, mid, to);
      final pivot = order[mid];
      var i = from, j = to;
      while (i <= j) {
        while (_before(order[i], pivot, byDistance)) {
          i++;
        }
        while (_before(pivot, order[j], byDistance)) {
          j--;
        }
        if (i <= j) {
          _swap(order, i, j);
          i++;
          j--;
        }
      }
      // The smaller side by a call, the larger in this loop.
      if (j - from < to - i) {
        _sort(from, j, byDistance: byDistance);
        from = i;
      } else {
        _sort(i, to, byDistance: byDistance);
        to = j;
      }
    }
    for (var i = from + 1; i <= to; i++) {
      final x = order[i];
      var j = i - 1;
      while (j >= from && _before(x, order[j], byDistance)) {
        order[j + 1] = order[j];
        j--;
      }
      order[j + 1] = x;
    }
  }

  static void _swap(Int32List a, int i, int j) {
    final x = a[i];
    a[i] = a[j];
    a[j] = x;
  }
}
