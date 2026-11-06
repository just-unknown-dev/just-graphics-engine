/// The GPU layer: a [GpuDevice] the renderer draws with, its formats and
/// capabilities, render-target reuse and draw sort keys; the Flutter GPU
/// backend and a null backend that records commands.
///
/// Internal to the folder: `frame_arenas.dart` and
/// `shader_bundle_loader.dart` (the Flutter GPU backend's helpers).
library;

export 'backends/null_gpu_device.dart';
export 'clip_fixup.dart';
// The device for this platform: Flutter GPU on native platforms, nothing on
// the web (importing flutter_gpu breaks a web build, so the backend is only
// reachable where dart:ffi exists).
export 'create_gpu_device_stub.dart'
    if (dart.library.ffi) 'backends/flutter_gpu_device.dart'
    show createGpuDevice;
export 'gpu_caps.dart';
export 'gpu_device.dart';
export 'gpu_formats.dart';
export 'pipeline_set.dart';
export 'render_target_pool.dart';
export 'sort_key.dart';
export 'uniform_writer.dart';
