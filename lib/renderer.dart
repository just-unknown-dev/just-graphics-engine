/// just_graphics_engine's forward renderer: upload models
/// ([ModelUploader]), place them in a [Render3DScene] with lights and an
/// environment, and draw it from a [Render3DView] into a `GpuSurface` with
/// [Renderer3D] ([Renderer3D.tryCreate] picks this platform's GPU).
/// [DynamicResolution] trades pixels for frame time; [Scene3DView] draws a
/// scene every frame in a widget.
///
/// Loads on every platform; drawing needs a `GpuDevice` (see `gpu.dart`).
library;

export 'src/renderer/renderer.dart';
