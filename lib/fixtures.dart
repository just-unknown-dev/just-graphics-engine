/// glTF fixtures made in code, in pure Dart: [GlbWriter] writes small
/// `.glb`/`.gltf` files, [skinnedBarGlb] and [mannequinGlb] are ready-made
/// skinned and animated models (CC0).
///
/// Unlike `testing.dart`, nothing here imports Flutter, so a tool run with
/// `dart run` can use it (an example's or a template's model generator).
library;

export 'src/testing/glb_writer.dart';
export 'src/testing/mannequin.dart';
export 'src/testing/skinned_fixtures.dart';
