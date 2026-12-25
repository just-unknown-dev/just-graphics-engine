// The shader bundle read without Flutter GPU, as the web's WebGL 2 backend
// reads it: every shader the renderer uses is there as GLSL ES 3.00, with
// the inputs, uniform blocks and samplers its source declares.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/src/gpu/shader_bundle_file.dart';

void main() {
  final file = File('build/shaderbundles/core.shaderbundle');
  final skip = file.existsSync() ? null : 'The shader bundle is not built.';

  ShaderBundleFile read() =>
      ShaderBundleFile.parse(ByteData.sublistView(file.readAsBytesSync()));

  test('holds every shader of the manifest, as GLSL ES 3.00', () {
    final manifest =
        jsonDecode(File('core.shaderbundle.json').readAsStringSync())
            as Map<String, dynamic>;
    final shaders = read().shaders;
    expect(shaders.keys.toSet(), manifest.keys.toSet());
    for (final MapEntry(:key, :value) in manifest.entries) {
      final shader = shaders[key]!;
      expect(shader.isVertex, (value as Map)['type'] == 'vertex', reason: key);
      expect(shader.source, startsWith('#version 300 es'), reason: key);
    }
  }, skip: skip);

  test('what it says of a shader is what the source declares', () {
    for (final shader in read().shaders.values) {
      for (final input in shader.inputs) {
        expect(
          shader.source,
          matches(
            RegExp(
              'layout\\(location = ${input.location}\\) in \\w+ ${input.name};',
            ),
          ),
          reason: shader.name,
        );
      }
      for (final block in shader.blocks.values) {
        expect(
          shader.source,
          contains('layout(std140) uniform ${block.name}\n'),
          reason: shader.name,
        );
        expect(block.sizeInBytes % 16, 0, reason: block.name);
      }
      for (final name in shader.samplers) {
        expect(
          shader.source,
          matches(RegExp('uniform highp sampler(2D|Cube) $name;')),
          reason: shader.name,
        );
      }
      // The WebGL 2 backend turns the image over with it.
      if (shader.isVertex) {
        expect(shader.source, contains('uniform float _impeller_y_flip;'));
      }
    }
  }, skip: skip);

  test('a uniform block gives its members and size', () {
    final fxaa = read().shaders['FxaaFragment']!.blocks['Fxaa']!;
    expect(fxaa.sizeInBytes, 16);
    expect(fxaa.offsets, {'texel': 0});
  }, skip: skip);

  test('says no to a file that is no bundle, or of another format', () {
    expect(
      () => ShaderBundleFile.parse(ByteData(64)),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => ShaderBundleFile.parse(ByteData(2)),
      throwsA(isA<FormatException>()),
    );
  });
}
