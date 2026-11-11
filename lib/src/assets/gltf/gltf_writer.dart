import 'dart:convert';
import 'dart:typed_data';

import '../model_data.dart';

/// [model]'s node tree and [animations] (keyed on its nodes) as one
/// `.glb` with no meshes: a file of clips that other models take from
/// (`clips.glb#walk`) — what a retargeting tool exports.
///
/// Nodes keep their names, rest transforms and children; the scene is
/// [ModelData.roots]. Each animation's keys are written as they are, in
/// their own interpolation.
Uint8List writeAnimationGlb(
  ModelData model,
  List<AnimationData> animations, {
  String generator = 'just_graphics_engine',
}) {
  final bin = BytesBuilder();
  final views = <Map<String, dynamic>>[];
  final accessors = <Map<String, dynamic>>[];

  int floats(Float32List data, String type, {bool bounds = false}) {
    while (bin.length % 4 != 0) {
      bin.addByte(0);
    }
    final offset = bin.length;
    bin.add(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    views.add({
      'buffer': 0,
      'byteOffset': offset,
      'byteLength': data.lengthInBytes,
    });
    final width = const {'SCALAR': 1, 'VEC3': 3, 'VEC4': 4}[type]!;
    final accessor = <String, dynamic>{
      'bufferView': views.length - 1,
      'componentType': 5126,
      'count': data.length ~/ width,
      'type': type,
    };
    if (bounds && data.isNotEmpty) {
      var min = data[0], max = data[0];
      for (final v in data) {
        if (v < min) min = v;
        if (v > max) max = v;
      }
      accessor['min'] = [min];
      accessor['max'] = [max];
    }
    accessors.add(accessor);
    return accessors.length - 1;
  }

  final nodes = [
    for (final node in model.nodes)
      {
        if (node.name != null) 'name': node.name,
        if (node.translation == null)
          'matrix': node.local.storage.toList()
        else ...{
          'translation': [
            node.translation!.x,
            node.translation!.y,
            node.translation!.z,
          ],
          'rotation': [
            node.rotation!.x,
            node.rotation!.y,
            node.rotation!.z,
            node.rotation!.w,
          ],
          'scale': [node.scale!.x, node.scale!.y, node.scale!.z],
        },
        if (node.children.isNotEmpty) 'children': node.children,
      },
  ];

  final written = <Map<String, dynamic>>[];
  for (final a in animations) {
    final inputs = <Float32List, int>{};
    final samplers = [
      for (final s in a.samplers)
        {
          'input': inputs[s.input] ??= floats(s.input, 'SCALAR', bounds: true),
          'output': floats(s.output, s.width == 4 ? 'VEC4' : 'VEC3'),
          'interpolation': switch (s.interpolation) {
            AnimationInterpolation.linear => 'LINEAR',
            AnimationInterpolation.step => 'STEP',
            AnimationInterpolation.cubicSpline => 'CUBICSPLINE',
          },
        },
    ];
    written.add({
      'name': a.name,
      'samplers': samplers,
      'channels': [
        for (final c in a.channels)
          {
            'sampler': c.sampler,
            'target': {
              'node': c.node,
              'path': switch (c.path) {
                AnimationPath.translation => 'translation',
                AnimationPath.rotation => 'rotation',
                AnimationPath.scale => 'scale',
                AnimationPath.weights => 'weights',
              },
            },
          },
      ],
    });
  }

  while (bin.length % 4 != 0) {
    bin.addByte(0);
  }
  final data = bin.toBytes();
  final json = {
    'asset': {'version': '2.0', 'generator': generator},
    'scene': 0,
    'scenes': [
      {'nodes': model.roots},
    ],
    'nodes': nodes,
    if (written.isNotEmpty) 'animations': written,
    if (accessors.isNotEmpty) 'accessors': accessors,
    if (views.isNotEmpty) 'bufferViews': views,
    if (data.isNotEmpty)
      'buffers': [
        {'byteLength': data.length},
      ],
  };
  var text = utf8.encode(jsonEncode(json));
  final pad = (4 - text.length % 4) % 4;
  text = Uint8List.fromList([...text, ...List.filled(pad, 0x20)]);
  final total = 12 + 8 + text.length + (data.isEmpty ? 0 : 8 + data.length);
  final out = BytesBuilder()
    ..add(_u32s([0x46546c67, 2, total]))
    ..add(_u32s([text.length, 0x4e4f534a]))
    ..add(text);
  if (data.isNotEmpty) {
    out
      ..add(_u32s([data.length, 0x004e4942]))
      ..add(data);
  }
  return out.toBytes();
}

Uint8List _u32s(List<int> values) {
  final data = ByteData(values.length * 4);
  for (var i = 0; i < values.length; i++) {
    data.setUint32(i * 4, values[i], Endian.little);
  }
  return data.buffer.asUint8List();
}
