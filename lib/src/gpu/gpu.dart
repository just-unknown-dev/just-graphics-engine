/// The GPU layer: a [GpuDevice] the renderer draws with, its formats and
/// capabilities, render-target reuse and draw sort keys; the Flutter GPU
/// backend, the WebGL 2 one for the web, and a null backend that records
/// commands.
///
/// Internal to the folder: `frame_arenas.dart`, `shader_bundle_loader.dart`
/// (the Flutter GPU backend's helper) and `shader_bundle_file.dart` (the
/// WebGL 2 one's).
library;

export 'backends/null_gpu_device.dart';
export 'clip_fixup.dart';
// The device for this platform: WebGL 2 on the web, Flutter GPU on native
// platforms (importing flutter_gpu breaks a web build, so that backend is
// only reachable where dart:ffi exists).
export 'create_gpu_device_stub.dart'
    if (dart.library.js_interop) 'backends/webgl_gpu_device.dart'
    if (dart.library.ffi) 'backends/flutter_gpu_device.dart'
    show createGpuDevice;
export 'gpu_caps.dart';
export 'gpu_device.dart';
export 'gpu_formats.dart';
export 'pipeline_set.dart';
export 'render_target_pool.dart';
export 'sort_key.dart';
export 'uniform_writer.dart';
