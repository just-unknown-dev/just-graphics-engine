/// A 3D renderer for Flutter on Flutter GPU: glTF 2.0 models,
/// physically based materials, lights and shadows, skinned animation and
/// image-based light, drawn into any Flutter app.
///
/// Spread over libraries by layer, all re-exported here:
/// - `gpu.dart`: the GPU layer (`GpuDevice` over flutter_gpu, a null
///   device for tests).
/// - `assets.dart`: glTF 2.0 loading into `ModelData`, cooked models,
///   environment maps and meshes built in code (`MeshBuilder`).
/// - `renderer.dart`: the forward renderer ([Renderer3D], [Render3DScene],
///   [Render3DView]) and [Scene3DView], a widget that draws a
///   [Render3DScene] every frame.
///
/// Not re-exported: `testing.dart` (GPU test helpers) and `fixtures.dart`
/// (a glTF writer and ready-made models, in pure Dart for tools).
///
/// ```dart
/// String? reason;
/// final renderer = await Renderer3D.tryCreate(onUnsupported: (r) => reason = r);
/// ```
///
/// [Renderer3D.tryCreate] gives null where there is nothing to draw with (a
/// browser without WebGL 2, Impeller off, an Android device with neither
/// Vulkan nor OpenGL ES 3);
/// [Scene3DView] then shows the reason.
///
/// just_game_engine draws its 3D scenes with this package:
/// `EngineConfig(services: [Graphics3D()])` there.
library;

export 'assets.dart';
export 'gpu.dart';
export 'renderer.dart';

// The math types the renderer's signatures use, from just_dart.
export 'package:just_dart/just_dart.dart'
    show
        Aabb3,
        Frustum,
        Matrix4,
        Matrix4Transforms,
        Plane,
        Quaternion,
        Ray3D,
        Vector2,
        Vector3;
