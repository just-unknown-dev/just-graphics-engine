import 'dart:typed_data';

import 'glb_writer.dart';

/// A 1 m square face in the XY plane (normals +Z), node `Face`, with four
/// morph targets (glTF axes):
///
/// - `smile` (a sparse accessor): vertex 0 up 0.5 m.
/// - `open`: vertices 2 and 3 down 0.25 m, vertex 2's normal turned
///   toward +X.
/// - `blinkL` and `blinkR`: vertex 1 0.1 m along +X, and along -X.
///
/// At rest `open` is at 0.25 (`mesh.weights`). One animation, `talk`:
/// `smile` and `open` from 0 to 1 over 1 s (LINEAR), the blinks held at 0.
Uint8List morphFaceGlb() {
  final w = GlbWriter();
  final positions = w.addFloats(
    [
      0, 0, 0, //
      1, 0, 0,
      1, 1, 0,
      0, 1, 0,
    ],
    'VEC3',
    withBounds: true,
  );
  final normals = w.addFloats([
    0, 0, 1, //
    0, 0, 1,
    0, 0, 1,
    0, 0, 1,
  ], 'VEC3');
  final indices = w.addInts([0, 1, 2, 0, 2, 3], 'SCALAR', 5123, indices: true);
  final smile = w.addSparse(4, 'VEC3', [0], [0, 0.5, 0]);
  final open = w.addFloats([
    0, 0, 0, //
    0, 0, 0,
    0, -0.25, 0,
    0, -0.25, 0,
  ], 'VEC3');
  final openNormals = w.addFloats([
    0, 0, 0, //
    0, 0, 0,
    1, 0, 0,
    0, 0, 0,
  ], 'VEC3');
  List<double> one(double x) => [0, 0, 0, x, 0, 0, 0, 0, 0, 0, 0, 0];
  final blinkL = w.addFloats(one(0.1), 'VEC3');
  final blinkR = w.addFloats(one(-0.1), 'VEC3');
  final mesh = w.addMesh([
    {
      'attributes': {'POSITION': positions, 'NORMAL': normals},
      'indices': indices,
      'targets': [
        {'POSITION': smile},
        {'POSITION': open, 'NORMAL': openNormals},
        {'POSITION': blinkL},
        {'POSITION': blinkR},
      ],
    },
  ], name: 'Face');
  (w.json['meshes'] as List)[mesh]
    ..['weights'] = [0, 0.25, 0, 0]
    ..['extras'] = {
      'targetNames': ['smile', 'open', 'blinkL', 'blinkR'],
    };
  final face = w.addNode({'name': 'Face', 'mesh': mesh});
  w.setScene([face]);
  final times = w.addFloats([0, 1], 'SCALAR');
  final weights = w.addFloats([
    0, 0, 0, 0, //
    1, 1, 0, 0,
  ], 'SCALAR');
  w.addAnimation({
    'name': 'talk',
    'samplers': [
      {'input': times, 'output': weights, 'interpolation': 'LINEAR'},
    ],
    'channels': [
      {
        'sampler': 0,
        'target': {'node': face, 'path': 'weights'},
      },
    ],
  });
  return w.toGlb();
}
