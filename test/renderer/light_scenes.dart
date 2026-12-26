// What the light and shadow tests build their scenes of.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

/// A box a metre each way round its middle, matt and white, facing out in
/// the engine's axes.
Uint8List unitBoxGlb() {
  final w = GlbWriter();
  final p = <double>[], n = <double>[], idx = <int>[];
  for (var axis = 0; axis < 3; axis++) {
    for (final side in [-1.0, 1.0]) {
      final first = p.length ~/ 3;
      for (final (a, b) in [(-1, -1), (1, -1), (1, 1), (-1, 1)]) {
        final v = [0.0, 0.0, 0.0], out = [0.0, 0.0, 0.0];
        v[axis] = side / 2;
        v[(axis + 1) % 3] = a / 2;
        v[(axis + 2) % 3] = b / 2;
        out[axis] = side;
        p.addAll(v);
        n.addAll(out);
      }
      idx.addAll(
        side > 0
            ? [first, first + 1, first + 2, first, first + 2, first + 3]
            : [first, first + 2, first + 1, first, first + 3, first + 2],
      );
    }
  }
  final mesh = w.addMesh([
    {
      'attributes': {
        'POSITION': w.addFloats(p, 'VEC3', withBounds: true),
        'NORMAL': w.addFloats(n, 'VEC3'),
      },
      'indices': w.addInts(idx, 'SCALAR', 5123, indices: true),
      'material': w.addMaterial({
        'doubleSided': true,
        'pbrMetallicRoughness': {
          'baseColorFactor': [1, 1, 1, 1],
          'metallicFactor': 0,
          'roughnessFactor': 1,
        },
      }),
    },
  ]);
  w.setScene([
    w.addNode({'mesh': mesh}),
  ]);
  return w.toGlb();
}

/// A box from the middle [at], [size] metres each way.
Matrix4 box(Vector3 at, Vector3 size) => Matrix4.identity()
  ..setTranslationRaw(at.x, at.y, at.z)
  ..multiply(Matrix4.diagonal3Values(size.x, size.y, size.z));

/// A dark scene: no sun, no sky, no ambient light.
Render3DScene night() {
  final scene = Render3DScene();
  scene.sun.enabled = false;
  scene.environment
    ..ambientSky = (0.0, 0.0, 0.0)
    ..ambientGround = (0.0, 0.0, 0.0)
    ..sky = false;
  return scene;
}

/// A view of [target] from [eye].
Render3DView viewOf(
  Vector3 eye,
  Vector3 target, {
  int width = 128,
  int height = 128,
  double fov = math.pi / 3,
  double far = 500,
}) {
  final view = Render3DView()
    ..width = width
    ..height = height;
  view.lookAt(eye, target);
  view.projection.setPerspectiveYDown(fov, width / height, 0.1, far);
  return view;
}

/// Where [point] is in [view]'s picture, 0..1 from its top left.
(double, double) inPicture(Render3DView view, Vector3 point) {
  final m = Matrix4.identity()..setProduct(view.projection, view.view);
  final s = m.storage;
  final w = s[3] * point.x + s[7] * point.y + s[11] * point.z + s[15];
  final x = s[0] * point.x + s[4] * point.y + s[8] * point.z + s[12];
  final y = s[1] * point.x + s[5] * point.y + s[9] * point.z + s[13];
  return (x / w * 0.5 + 0.5, y / w * 0.5 + 0.5);
}
