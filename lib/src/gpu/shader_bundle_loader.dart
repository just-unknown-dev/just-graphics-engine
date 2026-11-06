import 'package:flutter_gpu/gpu.dart' as gpu;
import 'package:meta/meta.dart';

/// Where `hook/build.dart` writes compiled shader bundles, relative to the
/// package root.
@internal
const String kShaderBundleDir = 'build/shaderbundles';

/// Loads this package's shader bundle [fileName] (for example
/// `core.shaderbundle`). It keeps nothing: the device that asks caches the
/// library (`GpuDevice.loadShaderLibrary`).
///
/// An app that depends on this package sees the bundle under
/// `packages/just_graphics_engine/…`; the package's own tests and tools run
/// it as the root app, where the same asset has no `packages/` prefix. Both
/// keys are tried, the dependency key first.
@internal
Future<gpu.ShaderLibrary> loadShaderBundle(String fileName) async {
  final keys = [
    'packages/just_graphics_engine/$kShaderBundleDir/$fileName',
    '$kShaderBundleDir/$fileName',
  ];
  final failures = <String>[];
  for (final key in keys) {
    try {
      final library = await gpu.ShaderLibrary.fromAsset(key);
      if (library != null) return library;
      failures.add('$key: no library');
    } on Exception catch (e) {
      failures.add('$key: $e');
    }
  }
  throw StateError(
    'Could not load the shader bundle "$fileName". Tried:\n'
    '${failures.map((f) => '  $f').join('\n')}',
  );
}
