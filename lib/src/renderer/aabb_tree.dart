import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';

/// A 3-D spatial index: a bounding volume hierarchy of axis-aligned boxes,
/// each leaf an item ([T]) and its box, each branch the box round its two
/// children — so a query skips every branch its region misses.
///
/// It changes as the world does, never rebuilt whole: an item is put in
/// ([insert]) beside the leaf that grows the tree's boxes least (their
/// surface area), moved ([move]) only when its box leaves the slightly
/// larger box kept for it ([margin], so something walking is reinserted
/// every few steps, not every one), and taken out ([remove]); branches are
/// turned along the path a change takes whenever one side is more than a
/// level deeper than the other (as Box2D's dynamic tree does), which keeps
/// it near the depth of a balanced tree. Queries:
/// what is in a box ([queryBox]), a frustum ([queryFrustum], whole
/// branches inside it taken without testing what is in them), a sphere
/// ([querySphere]); what a ray meets first ([raycast]); and the nearest
/// items to a point ([nearest]).
///
/// Its nodes live in typed arrays, made larger as needed and reused as
/// items come and go: steady state allocates nothing.
final class AabbTree<T> {
  /// An empty tree keeping each item's box [margin] metres wider each way,
  /// and a [marginRatio] of its size more.
  AabbTree({this.margin = 0.1, this.marginRatio = 0.1}) {
    _grow(16);
  }

  /// How much wider each item's kept box is than its box, in metres.
  final double margin;

  /// ... and as a share of its size along each axis.
  final double marginRatio;

  static const int _null = -1;

  // Each node's box (min x, y, z, max x, y, z), parent, children (-1 for a
  // leaf's first) and height (0 for a leaf), and a leaf's item.
  Float64List _box = Float64List(0);
  Int32List _parent = Int32List(0);
  Int32List _child1 = Int32List(0);
  Int32List _child2 = Int32List(0);
  Int32List _height = Int32List(0);
  List<T?> _items = [];
  int _capacity = 0;
  int _free = _null;
  int _root = _null;
  int _leaves = 0;

  // Traversal stacks, kept.
  Int32List _stack = Int32List(64);
  Int32List _masks = Int32List(64);

  /// Items held.
  int get length => _leaves;

  /// Whether it holds nothing.
  bool get isEmpty => _leaves == 0;

  /// Levels from the root to its deepest leaf (0 when it holds one item or
  /// none).
  int get height => _root == _null ? 0 : _height[_root];

  /// The item at [proxy] (what [insert] gave).
  T itemOf(int proxy) => _items[proxy] as T;

  /// The box kept for [proxy] (a little larger than its own), into [out].
  void boxOf(int proxy, Aabb3 out) {
    final o = proxy * 6;
    out.min.setValues(_box[o], _box[o + 1], _box[o + 2]);
    out.max.setValues(_box[o + 3], _box[o + 4], _box[o + 5]);
  }

  /// Puts [item] in, at [box]: its proxy, for [move] and [remove].
  int insert(Aabb3 box, T item) {
    final leaf = _allocate();
    _setFat(leaf, box);
    _items[leaf] = item;
    _height[leaf] = 0;
    _insertLeaf(leaf);
    _leaves++;
    return leaf;
  }

  /// Takes [proxy]'s item out.
  void remove(int proxy) {
    _removeLeaf(proxy);
    _items[proxy] = null;
    _release(proxy);
    _leaves--;
  }

  /// [proxy]'s item is now at [box]: put back in the tree only when it has
  /// left the box kept for it. Whether it was.
  bool move(int proxy, Aabb3 box) {
    final o = proxy * 6;
    final b = _box;
    if (box.min.x >= b[o] &&
        box.min.y >= b[o + 1] &&
        box.min.z >= b[o + 2] &&
        box.max.x <= b[o + 3] &&
        box.max.y <= b[o + 4] &&
        box.max.z <= b[o + 5]) {
      return false;
    }
    _removeLeaf(proxy);
    _setFat(proxy, box);
    _insertLeaf(proxy);
    return true;
  }

  /// Every item moved back by [by]: the boxes kept, moved with them.
  void shift(Vector3 by) {
    final b = _box;
    for (var i = 0; i < _capacity; i++) {
      final o = i * 6;
      b[o] -= by.x;
      b[o + 1] -= by.y;
      b[o + 2] -= by.z;
      b[o + 3] -= by.x;
      b[o + 4] -= by.y;
      b[o + 5] -= by.z;
    }
  }

  /// Takes every item out.
  void clear() {
    for (var i = 0; i < _capacity; i++) {
      _items[i] = null;
    }
    _root = _null;
    _leaves = 0;
    _free = _null;
    for (var i = _capacity - 1; i >= 0; i--) {
      _parent[i] = _free;
      _height[i] = -1;
      _free = i;
    }
  }

  // ── Queries ──

  /// Every item whose kept box overlaps [region], to [visit] (its proxy
  /// too). Kept boxes are a little larger than items' own: test those
  /// where it matters.
  void queryBox(Aabb3 region, void Function(T item, int proxy) visit) {
    if (_root == _null || region.isEmpty) return;
    final b = _box;
    final x0 = region.min.x, y0 = region.min.y, z0 = region.min.z;
    final x1 = region.max.x, y1 = region.max.y, z1 = region.max.z;
    var top = 0;
    _stack[top++] = _root;
    while (top > 0) {
      final node = _stack[--top];
      final o = node * 6;
      if (b[o] > x1 || b[o + 1] > y1 || b[o + 2] > z1 || b[o + 3] < x0 || b[o + 4] < y0 || b[o + 5] < z0) {
        continue;
      }
      if (_child1[node] == _null) {
        visit(_items[node] as T, node);
      } else {
        _push2(top, _child1[node], _child2[node]);
        top += 2;
      }
    }
  }

  /// Every item whose kept box may be inside [frustum], to [visit], with
  /// whether it surely is (its kept box inside every plane): a branch
  /// inside a plane is not tested against it again, and one inside all of
  /// them hands over all it holds untested.
  void queryFrustum(Frustum frustum, void Function(T item, int proxy, bool inside) visit) {
    if (_root == _null) return;
    final planes = frustum.planes;
    final nx = Float64List(6), ny = Float64List(6), nz = Float64List(6), d = Float64List(6);
    for (var i = 0; i < 6; i++) {
      nx[i] = planes[i].normal.x;
      ny[i] = planes[i].normal.y;
      nz[i] = planes[i].normal.z;
      d[i] = planes[i].constant;
    }
    final b = _box;
    var top = 0;
    _stack[top] = _root;
    _masks[top++] = 63;
    while (top > 0) {
      top--;
      final node = _stack[top];
      var mask = _masks[top];
      if (mask != 0) {
        final o = node * 6;
        final x0 = b[o], y0 = b[o + 1], z0 = b[o + 2];
        final x1 = b[o + 3], y1 = b[o + 4], z1 = b[o + 5];
        var outside = false;
        for (var i = 0; i < 6; i++) {
          final bit = 1 << i;
          if (mask & bit == 0) continue;
          final a = nx[i], c = ny[i], e = nz[i];
          // the corner furthest along the normal, then the nearest
          final far = a * (a >= 0 ? x1 : x0) + c * (c >= 0 ? y1 : y0) + e * (e >= 0 ? z1 : z0) + d[i];
          if (far < 0) {
            outside = true;
            break;
          }
          final near = a * (a >= 0 ? x0 : x1) + c * (c >= 0 ? y0 : y1) + e * (e >= 0 ? z0 : z1) + d[i];
          if (near >= 0) mask &= ~bit;
        }
        if (outside) continue;
      }
      if (_child1[node] == _null) {
        visit(_items[node] as T, node, mask == 0);
      } else {
        _ensureStack(top + 2);
        _stack[top] = _child1[node];
        _masks[top++] = mask;
        _stack[top] = _child2[node];
        _masks[top++] = mask;
      }
    }
  }

  /// Every item whose kept box comes within [radius] of [centre], to
  /// [visit].
  void querySphere(Vector3 centre, double radius, void Function(T item, int proxy) visit) {
    if (_root == _null) return;
    final b = _box;
    final r2 = radius * radius;
    var top = 0;
    _stack[top++] = _root;
    while (top > 0) {
      final node = _stack[--top];
      if (_distance2(node * 6, centre.x, centre.y, centre.z, b) > r2) continue;
      if (_child1[node] == _null) {
        visit(_items[node] as T, node);
      } else {
        _push2(top, _child1[node], _child2[node]);
        top += 2;
      }
    }
  }

  /// The first item along [ray] within [maxDistance]: [hit] says how far
  /// along the ray each candidate (whose kept box it enters) is truly hit,
  /// or null for a miss; candidates are offered nearest box first, and
  /// none whose box starts beyond the best hit so far. The item and how
  /// far, or null.
  (T, double)? raycast(Ray3D ray, double? Function(T item, double enter)? hit, {double maxDistance = double.infinity}) {
    if (_root == _null) return null;
    final o = ray.origin, dir = ray.direction;
    final ix = 1 / dir.x, iy = 1 / dir.y, iz = 1 / dir.z;
    final b = _box;
    var best = maxDistance;
    late T found;
    var any = false;
    // where the ray enters node's box, or infinity when it misses it
    // before the best hit so far
    double enter(int node) {
      final k = node * 6;
      var t0 = 0.0, t1 = best;
      double lo, hi;
      lo = (b[k] - o.x) * ix;
      hi = (b[k + 3] - o.x) * ix;
      if (lo > hi) (lo, hi) = (hi, lo);
      if (lo.isNaN) lo = double.negativeInfinity;
      if (hi.isNaN) hi = double.infinity;
      t0 = math.max(t0, lo);
      t1 = math.min(t1, hi);
      lo = (b[k + 1] - o.y) * iy;
      hi = (b[k + 4] - o.y) * iy;
      if (lo > hi) (lo, hi) = (hi, lo);
      if (lo.isNaN) lo = double.negativeInfinity;
      if (hi.isNaN) hi = double.infinity;
      t0 = math.max(t0, lo);
      t1 = math.min(t1, hi);
      lo = (b[k + 2] - o.z) * iz;
      hi = (b[k + 5] - o.z) * iz;
      if (lo > hi) (lo, hi) = (hi, lo);
      if (lo.isNaN) lo = double.negativeInfinity;
      if (hi.isNaN) hi = double.infinity;
      t0 = math.max(t0, lo);
      t1 = math.min(t1, hi);
      return t0 <= t1 ? t0 : double.infinity;
    }

    var top = 0;
    _stack[top++] = _root;
    while (top > 0) {
      final node = _stack[--top];
      // beyond the best hit so far (the box test is clipped to it), or missed
      final t = enter(node);
      if (t == double.infinity) continue;
      if (_child1[node] == _null) {
        final item = _items[node] as T;
        final at = hit == null ? t : hit(item, t);
        if (at != null && at >= 0 && at < best) {
          best = at;
          found = item;
          any = true;
        }
        continue;
      }
      // the nearer child last, so it is looked at first
      final a = _child1[node], c = _child2[node];
      final ta = enter(a), tc = enter(c);
      _ensureStack(top + 2);
      if (ta <= tc) {
        if (tc < best) _stack[top++] = c;
        if (ta < best) _stack[top++] = a;
      } else {
        if (ta < best) _stack[top++] = a;
        if (tc < best) _stack[top++] = c;
      }
    }
    return any ? (found, best) : null;
  }

  /// The [count] items whose kept boxes are nearest [point] (0 inside),
  /// nearest first, into [out] (cleared); none further than [maxDistance].
  void nearest(Vector3 point, int count, List<T> out, {double maxDistance = double.infinity}) {
    out.clear();
    if (_root == _null || count <= 0) return;
    final b = _box;
    // a heap of nodes by their box's distance, and of the best leaves
    final heap = _NodeHeap()..push(_root, _distance2(_root * 6, point.x, point.y, point.z, b));
    final limit = maxDistance * maxDistance;
    while (heap.isNotEmpty) {
      final (node, d2) = heap.pop();
      if (d2 > limit) break;
      if (_child1[node] == _null) {
        out.add(_items[node] as T);
        if (out.length == count) return;
        continue;
      }
      final a = _child1[node], c = _child2[node];
      heap
        ..push(a, _distance2(a * 6, point.x, point.y, point.z, b))
        ..push(c, _distance2(c * 6, point.x, point.y, point.z, b));
    }
  }

  /// Checks its structure (parents, heights, boxes round their children,
  /// the count): for tests.
  void validate() {
    if (_root == _null) return;
    assert(_parent[_root] == _null);
    var leaves = 0;
    void check(int node) {
      final c1 = _child1[node], c2 = _child2[node];
      if (c1 == _null) {
        leaves++;
        if (_height[node] != 0) throw StateError('leaf $node has height ${_height[node]}');
        return;
      }
      if (_parent[c1] != node || _parent[c2] != node) throw StateError('node $node: a child has another parent');
      final h = 1 + math.max(_height[c1], _height[c2]);
      if (_height[node] != h) throw StateError('node $node: height ${_height[node]}, not $h');
      for (var k = 0; k < 3; k++) {
        final lo = math.min(_box[c1 * 6 + k], _box[c2 * 6 + k]);
        final hi = math.max(_box[c1 * 6 + 3 + k], _box[c2 * 6 + 3 + k]);
        if (_box[node * 6 + k] != lo || _box[node * 6 + 3 + k] != hi) {
          throw StateError('node $node: its box is not its children\'s');
        }
      }
      check(c1);
      check(c2);
    }

    check(_root);
    if (leaves != _leaves) throw StateError('$leaves leaves, $_leaves counted');
  }

  // ── Building ──

  double _distance2(int o, double px, double py, double pz, Float64List b) {
    final dx = px < b[o] ? b[o] - px : (px > b[o + 3] ? px - b[o + 3] : 0.0);
    final dy = py < b[o + 1] ? b[o + 1] - py : (py > b[o + 4] ? py - b[o + 4] : 0.0);
    final dz = pz < b[o + 2] ? b[o + 2] - pz : (pz > b[o + 5] ? pz - b[o + 5] : 0.0);
    return dx * dx + dy * dy + dz * dz;
  }

  void _push2(int top, int a, int c) {
    _ensureStack(top + 2);
    _stack[top] = a;
    _stack[top + 1] = c;
  }

  void _ensureStack(int size) {
    if (size <= _stack.length) return;
    final grown = Int32List(_stack.length * 2)..setAll(0, _stack);
    final masks = Int32List(_masks.length * 2)..setAll(0, _masks);
    _stack = grown;
    _masks = masks;
  }

  void _setFat(int node, Aabb3 box) {
    final o = node * 6;
    final ex = margin + (box.max.x - box.min.x) * marginRatio;
    final ey = margin + (box.max.y - box.min.y) * marginRatio;
    final ez = margin + (box.max.z - box.min.z) * marginRatio;
    _box
      ..[o] = box.min.x - ex
      ..[o + 1] = box.min.y - ey
      ..[o + 2] = box.min.z - ez
      ..[o + 3] = box.max.x + ex
      ..[o + 4] = box.max.y + ey
      ..[o + 5] = box.max.z + ez;
  }

  void _grow(int capacity) {
    final box = Float64List(capacity * 6)..setAll(0, _box);
    final parent = Int32List(capacity)..setAll(0, _parent);
    final child1 = Int32List(capacity)..setAll(0, _child1);
    final child2 = Int32List(capacity)..setAll(0, _child2);
    final height = Int32List(capacity)..setAll(0, _height);
    final items = List<T?>.filled(capacity, null)..setAll(0, _items);
    for (var i = capacity - 1; i >= _capacity; i--) {
      parent[i] = _free;
      height[i] = -1;
      _free = i;
    }
    _box = box;
    _parent = parent;
    _child1 = child1;
    _child2 = child2;
    _height = height;
    _items = items;
    _capacity = capacity;
  }

  int _allocate() {
    if (_free == _null) _grow(_capacity * 2);
    final node = _free;
    _free = _parent[node];
    _parent[node] = _null;
    _child1[node] = _null;
    _child2[node] = _null;
    _height[node] = 0;
    return node;
  }

  void _release(int node) {
    _parent[node] = _free;
    _height[node] = -1;
    _free = node;
  }

  /// Surface area of node [n]'s box (or of its box joined with [m]'s).
  double _area(int n, [int m = _null]) {
    final b = _box;
    final o = n * 6;
    double x0 = b[o], y0 = b[o + 1], z0 = b[o + 2], x1 = b[o + 3], y1 = b[o + 4], z1 = b[o + 5];
    if (m != _null) {
      final p = m * 6;
      x0 = math.min(x0, b[p]);
      y0 = math.min(y0, b[p + 1]);
      z0 = math.min(z0, b[p + 2]);
      x1 = math.max(x1, b[p + 3]);
      y1 = math.max(y1, b[p + 4]);
      z1 = math.max(z1, b[p + 5]);
    }
    final dx = x1 - x0, dy = y1 - y0, dz = z1 - z0;
    return 2 * (dx * dy + dy * dz + dz * dx);
  }

  void _join(int into, int a, int c) {
    final b = _box;
    final o = into * 6, p = a * 6, q = c * 6;
    for (var k = 0; k < 3; k++) {
      b[o + k] = math.min(b[p + k], b[q + k]);
      b[o + 3 + k] = math.max(b[p + 3 + k], b[q + 3 + k]);
    }
  }

  void _insertLeaf(int leaf) {
    if (_root == _null) {
      _root = leaf;
      _parent[leaf] = _null;
      return;
    }
    // The sibling that costs least: the area it adds, there and above.
    var index = _root;
    while (_child1[index] != _null) {
      final c1 = _child1[index], c2 = _child2[index];
      final area = _area(index);
      final combined = _area(index, leaf);
      final cost = 2 * combined;
      final inherited = 2 * (combined - area);
      double costOf(int child) => _child1[child] == _null
          ? _area(child, leaf) + inherited
          : _area(child, leaf) - _area(child) + inherited;
      final cost1 = costOf(c1), cost2 = costOf(c2);
      if (cost < cost1 && cost < cost2) break;
      index = cost1 < cost2 ? c1 : c2;
    }
    final sibling = index;
    final oldParent = _parent[sibling];
    final newParent = _allocate();
    _parent[newParent] = oldParent;
    _join(newParent, leaf, sibling);
    _height[newParent] = _height[sibling] + 1;
    if (oldParent != _null) {
      if (_child1[oldParent] == sibling) {
        _child1[oldParent] = newParent;
      } else {
        _child2[oldParent] = newParent;
      }
    } else {
      _root = newParent;
    }
    _child1[newParent] = sibling;
    _child2[newParent] = leaf;
    _parent[sibling] = newParent;
    _parent[leaf] = newParent;
    _refit(_parent[leaf]);
  }

  void _removeLeaf(int leaf) {
    if (leaf == _root) {
      _root = _null;
      return;
    }
    final parent = _parent[leaf];
    final grand = _parent[parent];
    final sibling = _child1[parent] == leaf ? _child2[parent] : _child1[parent];
    if (grand != _null) {
      if (_child1[grand] == parent) {
        _child1[grand] = sibling;
      } else {
        _child2[grand] = sibling;
      }
      _parent[sibling] = grand;
      _release(parent);
      _refit(grand);
    } else {
      _root = sibling;
      _parent[sibling] = _null;
      _release(parent);
    }
    _parent[leaf] = _null;
  }

  /// From [index] up: balanced, heights and boxes made again.
  void _refit(int index) {
    while (index != _null) {
      index = _balance(index);
      final c1 = _child1[index], c2 = _child2[index];
      _height[index] = 1 + math.max(_height[c1], _height[c2]);
      _join(index, c1, c2);
      index = _parent[index];
    }
  }

  /// Turns the branch at [a] when one side is more than a level deeper
  /// than the other; the node now where [a] was.
  int _balance(int a) {
    if (_child1[a] == _null || _height[a] < 2) return a;
    final b = _child1[a], c = _child2[a];
    final balance = _height[c] - _height[b];
    if (balance > 1) {
      // c comes up
      final f = _child1[c], g = _child2[c];
      _child1[c] = a;
      _parent[c] = _parent[a];
      _parent[a] = c;
      _replaceChild(_parent[c], a, c);
      if (_height[f] > _height[g]) {
        _child2[c] = f;
        _child2[a] = g;
        _parent[g] = a;
        _join(a, b, g);
        _join(c, a, f);
        _height[a] = 1 + math.max(_height[b], _height[g]);
        _height[c] = 1 + math.max(_height[a], _height[f]);
      } else {
        _child2[c] = g;
        _child2[a] = f;
        _parent[f] = a;
        _join(a, b, f);
        _join(c, a, g);
        _height[a] = 1 + math.max(_height[b], _height[f]);
        _height[c] = 1 + math.max(_height[a], _height[g]);
      }
      return c;
    }
    if (balance < -1) {
      // b comes up
      final d = _child1[b], e = _child2[b];
      _child1[b] = a;
      _parent[b] = _parent[a];
      _parent[a] = b;
      _replaceChild(_parent[b], a, b);
      if (_height[d] > _height[e]) {
        _child2[b] = d;
        _child1[a] = e;
        _parent[e] = a;
        _join(a, c, e);
        _join(b, a, d);
        _height[a] = 1 + math.max(_height[c], _height[e]);
        _height[b] = 1 + math.max(_height[a], _height[d]);
      } else {
        _child2[b] = e;
        _child1[a] = d;
        _parent[d] = a;
        _join(a, c, d);
        _join(b, a, e);
        _height[a] = 1 + math.max(_height[c], _height[d]);
        _height[b] = 1 + math.max(_height[a], _height[e]);
      }
      return b;
    }
    return a;
  }

  void _replaceChild(int parent, int from, int to) {
    if (parent == _null) {
      _root = to;
    } else if (_child1[parent] == from) {
      _child1[parent] = to;
    } else {
      _child2[parent] = to;
    }
  }
}

/// A binary min-heap of tree nodes by a distance.
final class _NodeHeap {
  final List<int> _nodes = [];
  final List<double> _keys = [];

  bool get isNotEmpty => _nodes.isNotEmpty;

  void push(int node, double key) {
    _nodes.add(node);
    _keys.add(key);
    var i = _nodes.length - 1;
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (_keys[p] <= _keys[i]) break;
      _swap(i, p);
      i = p;
    }
  }

  (int, double) pop() {
    final top = (_nodes.first, _keys.first);
    final last = _nodes.length - 1;
    _swap(0, last);
    _nodes.removeLast();
    _keys.removeLast();
    var i = 0;
    while (true) {
      final l = i * 2 + 1, r = l + 1;
      var m = i;
      if (l < _nodes.length && _keys[l] < _keys[m]) m = l;
      if (r < _nodes.length && _keys[r] < _keys[m]) m = r;
      if (m == i) break;
      _swap(i, m);
      i = m;
    }
    return top;
  }

  void _swap(int a, int b) {
    final n = _nodes[a];
    _nodes[a] = _nodes[b];
    _nodes[b] = n;
    final k = _keys[a];
    _keys[a] = _keys[b];
    _keys[b] = k;
  }
}
