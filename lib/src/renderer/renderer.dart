/// The forward renderer: [Renderer3D] draws a [Render3DScene] from a
/// [Render3DView]; [ModelUploader] uploads models; [PosedModel] and
/// [Skeleton] pose them; [Scene3DView] draws every frame in a widget.
///
/// Internal to the folder: `renderer_3d_pipelines.dart` (the pipelines and
/// vertex layouts) and the parts of `renderer_3d.dart`.
library;

export 'dynamic_resolution.dart';
export 'gpu_environment_map.dart';
export 'gpu_model.dart';
export 'instance_batch.dart';
export 'lighting_3d.dart';
export 'morph_deformer.dart';
export 'null_shaders.dart';
export 'overlay_draw.dart';
export 'particle_draw.dart';
export 'posed_model.dart';
export 'projected_decal.dart';
export 'render_3d_scene.dart';
export 'render_3d_view.dart';
export 'renderer_3d.dart';
export 'scene_3d_view.dart';
export 'skinning.dart';
export 'sun_shadows.dart';
