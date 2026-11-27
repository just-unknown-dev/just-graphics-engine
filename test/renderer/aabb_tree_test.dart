// The 3-D spatial index: every query answers as a look at every item
// would, through thousands of items put in, moved and taken out; it stays
// balanced; a frustum query of a large world is far quicker than testing
// everything.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/renderer.dart';

Aabb3 _box(math.Random r, {double spread = 500, double size = 4}) {
  final x = r.nextDouble() * spread - spread / 2, y = r.nextDouble() * 40 - 20, z = r.nextDouble() * spread - spread / 2;
  final s = 0.2 + r.nextDouble() * size;
  return Aabb3.minMax(Vector3(x, y, z), Vector3(x + s, y + s * 2, z + s));
}

bool _overlap(Aabb3 a, Aabb3 b) =>
    a.min.x <= b.max.x && a.max.x >= b.min.x && a.min.y <= b.max.y && a.max.y >= b.min.y && a.min.z <= b.max.z && a.max.z >= b.min.z;

void main() {
  test('put in, moved and taken out: still balanced, every box held', () {
    final r = math.Random(1);
    final tree = AabbTree<int>();
    final boxes = <int, Aabb3>{}, proxies = <int, int>{};
    for (var i = 0; i < 3000; i++) {
      final b = _box(r);
      boxes[i] = b;
      proxies[i] = tree.insert(b, i);
    }
    tree.validate();
    expect(tree.length, 3000);
    expect(tree.height, lessThan(30), reason: 'about 1.44 log2 n at worst');
    for (var round = 0; round < 3; round++) {
      for (var i = 0; i < 3000; i += 3) {
        final b = boxes[i];
        if (b == null) continue; // taken out in an earlier round
        final dx = r.nextDouble() * 2 - 1;
        final moved = Aabb3.minMax(b.min + Vector3(dx, 0, dx), b.max + Vector3(dx, 0, dx));
        boxes[i] = moved;
        tree.move(proxies[i]!, moved);
      }
      for (var i = round; i < 3000; i += 7) {
        if (!proxies.containsKey(i)) continue;
        tree.remove(proxies.remove(i)!);
        boxes.remove(i);
      }
      tree.validate();
    }
    expect(tree.length, boxes.length);
    // each item's kept box holds its box
    final kept = Aabb3();
    for (final MapEntry(key: i, value: b) in boxes.entries) {
      tree.boxOf(proxies[i]!, kept);
      expect(
        kept.min.x <= b.min.x && kept.min.y <= b.min.y && kept.min.z <= b.min.z &&
            kept.max.x >= b.max.x && kept.max.y >= b.max.y && kept.max.z >= b.max.z,
        isTrue,
      );
    }
  });

  test('a box, a sphere, a frustum, a ray and the nearest, as testing everything finds', () {
    final r = math.Random(2);
    final tree = AabbTree<int>(margin: 0, marginRatio: 0);
    final boxes = [for (var i = 0; i < 2000; i++) _box(r)];
    for (var i = 0; i < boxes.length; i++) {
      tree.insert(boxes[i], i);
    }
    for (var q = 0; q < 20; q++) {
      final region = _box(r, size: 60);
      final found = <int>{};
      tree.queryBox(region, (i, _) => found.add(i));
      expect(found, {for (var i = 0; i < boxes.length; i++) if (_overlap(boxes[i], region)) i});

      final c = Vector3(r.nextDouble() * 400 - 200, 0, r.nextDouble() * 400 - 200);
      final near = <int>{};
      tree.querySphere(c, 30, (i, _) => near.add(i));
      double gap(Aabb3 b) {
        double g(double v, double lo, double hi) => v < lo ? lo - v : (v > hi ? v - hi : 0);
        final x = g(c.x, b.min.x, b.max.x), y = g(c.y, b.min.y, b.max.y), z = g(c.z, b.min.z, b.max.z);
        return math.sqrt(x * x + y * y + z * z);
      }

      expect(near, {for (var i = 0; i < boxes.length; i++) if (gap(boxes[i]) <= 30) i});

      final nearest = <int>[];
      tree.nearest(c, 5, nearest);
      final sorted = [for (var i = 0; i < boxes.length; i++) i]..sort((a, b) => gap(boxes[a]).compareTo(gap(boxes[b])));
      expect([for (final i in nearest) gap(boxes[i])], [for (final i in sorted.take(5)) closeTo(gap(boxes[i]), 1e-9)]);
    }

    // a frustum: every item it may see, and those surely inside are
    final view = Render3DView()
      ..width = 640
      ..height = 360;
    view.lookAt(Vector3(0, -5, -260), Vector3(30, 0, 0));
    view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 400);
    final frustum = Frustum()..setFromViewProjection(Matrix4.identity()..setProduct(view.projection, view.view));
    final seen = <int>{};
    tree.queryFrustum(frustum, (i, _, inside) {
      seen.add(i);
      if (inside) expect(frustum.intersectsAabb(boxes[i]), isTrue);
    });
    expect(seen, {for (var i = 0; i < boxes.length; i++) if (frustum.intersectsAabb(boxes[i])) i});

    // a ray: the first box it enters
    for (var q = 0; q < 20; q++) {
      final ray = Ray3D()
        ..origin.setValues(r.nextDouble() * 400 - 200, -2, -300)
        ..direction.setValues(r.nextDouble() * 0.4 - 0.2, 0.01, 1);
      ray.direction.normalize();
      double? enter(Aabb3 b) {
        var t0 = 0.0, t1 = double.infinity;
        double at(Vector3 v, int k) => k == 0 ? v.x : (k == 1 ? v.y : v.z);
        for (var k = 0; k < 3; k++) {
          final o = at(ray.origin, k), d = at(ray.direction, k);
          var lo = (at(b.min, k) - o) / d, hi = (at(b.max, k) - o) / d;
          if (lo > hi) (lo, hi) = (hi, lo);
          t0 = math.max(t0, lo);
          t1 = math.min(t1, hi);
        }
        return t0 <= t1 ? t0 : null;
      }

      final hit = tree.raycast(ray, null);
      double? best;
      for (final b in boxes) {
        final t = enter(b);
        if (t != null && (best == null || t < best)) best = t;
      }
      if (best == null) {
        expect(hit, isNull);
      } else {
        expect(hit!.$2, closeTo(best, 1e-9));
      }
    }
  });

  test('a frustum of a large world is quicker than testing everything', () {
    final r = math.Random(3);
    final tree = AabbTree<int>();
    final boxes = [for (var i = 0; i < 20000; i++) _box(r, spread: 4000)];
    for (var i = 0; i < boxes.length; i++) {
      tree.insert(boxes[i], i);
    }
    final view = Render3DView()
      ..width = 640
      ..height = 360;
    view.lookAt(Vector3(0, -5, 0), Vector3(100, 0, 100));
    view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 300);
    final frustum = Frustum()..setFromViewProjection(Matrix4.identity()..setProduct(view.projection, view.view));
    var a = 0, b = 0;
    final clock = Stopwatch()..start();
    for (var k = 0; k < 20; k++) {
      tree.queryFrustum(frustum, (_, _, _) => a++);
    }
    final tree20 = clock.elapsedMicroseconds;
    clock.reset();
    for (var k = 0; k < 20; k++) {
      for (final box in boxes) {
        if (frustum.intersectsAabb(box)) b++;
      }
    }
    final all20 = clock.elapsedMicroseconds;
    // ignore: avoid_print
    print('frustum of 20000: tree ${tree20 / 20} µs, everything ${all20 / 20} µs, seen ${a ~/ 20}');
    expect(a, greaterThanOrEqualTo(b), reason: 'kept boxes may let a few more through');
    expect(tree20, lessThan(all20));
  });
}
