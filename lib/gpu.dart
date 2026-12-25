/// The GPU layer under just_graphics_engine's renderer.
///
/// Nothing here exposes a `flutter_gpu` type, so this library loads on every
/// platform; [createGpuDevice] gives WebGL 2 on the web and Flutter GPU
/// elsewhere, or null where neither can run (a browser without WebGL 2,
/// Impeller off, an Android device with neither Vulkan nor OpenGL ES 3).
/// [NullGpuDevice] records commands instead of drawing, for tests and
/// headless runs.
library;

export 'src/gpu/gpu.dart';
