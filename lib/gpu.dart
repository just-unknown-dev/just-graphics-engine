/// The GPU layer under just_graphics_engine's renderer.
///
/// Nothing here exposes a `flutter_gpu` type, so this library loads on every
/// platform; [createGpuDevice] returns null where Flutter GPU can't run
/// (the web, Impeller off, Android without Vulkan). [NullGpuDevice] records
/// commands instead of drawing, for tests and headless runs.
library;

export 'src/gpu/gpu.dart';
