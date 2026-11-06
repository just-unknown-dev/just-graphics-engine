/// Model loading for just_graphics_engine: glTF 2.0 (`.gltf` and `.glb`)
/// into [ModelData], ready to upload, with its animation clips; import
/// settings and cooked `.jmodel` copies; environment maps from a gradient
/// sky or a Radiance `.hdr`; meshes built in code ([MeshBuilder]). Pure
/// data, no GPU; heavy work runs in a background isolate.
library;

export 'src/assets/assets.dart';
