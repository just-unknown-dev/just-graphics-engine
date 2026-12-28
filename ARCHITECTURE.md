# Architecture

How `just_graphics_engine` is put together, and what was learnt building it. For contributors; `README.md` is for users.

## Overview

`package:flutter_gpu` is Flutter's low-level GPU API: contexts, buffers, textures, shaders and render passes, with nothing on top, and only under Impeller. This package builds a renderer on it, in layers:

| Library | Layer | Depends on |
|---|---|---|
| `gpu.dart` | `GpuDevice`: the only code that touches flutter_gpu | flutter_gpu (native only), just_dart |
| `assets.dart` | glTF 2.0 into `ModelData`; image decoding and mips; cooked models | dart:ui, just_dart |
| `renderer.dart` | `Renderer3D`: forward PBR renderer of a `Render3DScene`; `Scene3DView`, a widget drawing a scene every frame | `gpu.dart`, `assets.dart`, Flutter widgets |
| `just_graphics_engine.dart` | the three above, re-exported | |
| `testing.dart` | GPU test helpers, and the fixtures below | flutter_gpu (native only) |
| `fixtures.dart` | `GlbWriter` and ready-made skinned models, for tests and tools | `dart:` libraries only (`dart run` loads it) |

The package depends on no game engine (a test checks): just_game_engine builds its 3D on it.

Every public library loads on the web: flutter_gpu is reached only through a conditional export, whose web branch is the WebGL 2 device. `test/import_boundary_test.dart` follows the web branch of each and fails if it reaches flutter_gpu, and the native branch and fails if it reaches the browser's libraries.

## Layout

`lib/src/` has one folder per layer, each with one barrel named after it (`src/gpu/gpu.dart`, …) that exports the folder, its subfolders included; the public libraries export the barrels. Only barrels and public libraries export, and a barrel only its own folder. A file no barrel exports marks its public declarations `@internal`.

| Folder | Holds | Internal |
|---|---|---|
| `gpu/` | `GpuDevice` and its resources, formats and caps, the pipeline set, the render-target pool, sort keys, the uniform writer, the clip fix-up; `backends/`: the Flutter GPU and null devices | `frame_arenas.dart`, `shader_bundle_loader.dart`, `FlutterGpuDevice` (only `createGpuDevice` is exported) |
| `assets/` | model data, glTF loading, import settings, cooking, animation clips and poses, environment maps, the Radiance HDR decoder, meshes in code, texture decoding; `gltf/`: the glTF reader | `gltf/` (all but `supportedGltfExtensions`), `halveImage` |
| `renderer/` | `Renderer3D` (its passes in parts of `renderer_3d.dart`), the scene, view and lights, models on the GPU and their uploader, batches and overlays, skinning and posed models, sun shadows, environment maps on the GPU, dynamic resolution, `Scene3DView` | `renderer_3d_pipelines.dart` (pipelines and vertex layouts) |
| `testing/` | the GPU test harness and the glTF fixtures | |

Layers, bottom to top: `assets`, `gpu` and `testing` (no imports between them: model data never needs a GPU), then `renderer`. No import loop crosses folders. `test/library_layout_test.dart` checks all of this from the files' directives, adapted from just_game_engine's.

## The GPU layer (`lib/gpu.dart`)

Everything above this layer talks to `GpuDevice` (`lib/src/gpu/gpu_device.dart`) and never to `flutter_gpu`. That keeps the renderer web-safe (importing flutter_gpu breaks a web build), absorbs flutter_gpu's API churn in one folder, and lets the web draw with WebGL 2 behind the same interface.

| File | What it is |
|---|---|
| `gpu_device.dart` | The interfaces: device, buffers, textures, shaders and uniform blocks, pipelines, commands, passes, surfaces. |
| `gpu_formats.dart`, `gpu_caps.dart` | Our own enums (formats, load/store, compare, cull, blend presets, samplers, vertex layouts) and the device's measured capabilities. |
| `gpu.dart` (the barrel), `create_gpu_device_stub.dart` | `createGpuDevice()`: the barrel exports WebGL 2's where `dart.library.js_interop` exists, Flutter GPU's where `dart.library.ffi` does, and the stub's null (with a reason) where neither does. On Android it also returns null on the few OpenGL ES devices 3D can't run on (see "Android: OpenGL ES" below). |
| `backends/flutter_gpu_device.dart` | The Flutter GPU device. Only it and `shader_bundle_loader.dart` (which it uses) import flutter_gpu, apart from `testing.dart`'s helpers; only it imports `dart:io`. It caches each shader bundle once per device. |
| `backends/webgl_gpu_device.dart`, `backends/webgl_bindings.dart` | The WebGL 2 device for the web, and the browser calls it makes (see "Web: WebGL 2" below). |
| `shader_bundle_file.dart` | Reads the shader bundle without Flutter GPU, for the WebGL 2 device: each shader's GLSL ES 3.00 source with its inputs, uniform blocks and samplers. Plain Dart, tested on the VM. |
| `backends/null_gpu_device.dart` | `NullGpuDevice`: records commands instead of drawing, for renderer unit tests; with `record: false` it keeps no log, for a headless session. |
| `frame_arenas.dart` | Where the devices keep frame data (see Frames). |
| `pipeline_set.dart` | Creates the renderer's fixed pipelines up front; pipeline creation is synchronous and can stall a frame. |
| `render_target_pool.dart` | Reuses depth, MSAA and post-processing targets frame to frame. |
| `sort_key.dart` | 52-bit draw keys, built with multiplication so they stay exact on the web. |
| `uniform_writer.dart` | Packs the engine's 64-bit math into 32-bit uniform bytes at reflected offsets. |
| `clip_fixup.dart` | The engine's clip space has y down, Flutter GPU's has y up: projections are flipped once here. Front faces are then counter-clockwise (`frontFaceIsClockwise` is false, measured). |

Rules the layer follows:

- **Frames.** Call `beginFrame()` once per frame, before recording. Per-frame data (uniforms, instance data) goes through `frameData()`, which copies it into the frame's arena (`FrameArenas`): blocks the frame writes front to back, written again only once every command list that may read them has finished on the GPU, however many frames are recorded before it gets to them. A command list that fails while it is recorded is `abandon()`ed: nothing is submitted and its hold on the arena is let go of.
- **Uniforms** are bound by the block's GLSL *type* name, to every stage that declares it (`setUniforms`). Textures bind to the fragment stage unless `vertexStage: true`.
- **Lifetime.** flutter_gpu objects are freed when unreachable; there is no destroy call to make or defer.
- **Readback.** `submit()` completes when the GPU has finished, so pixels read after it are valid.

### Testing the GPU layer

`test/gpu/` holds two kinds of tests. Unit tests (sort keys, the null device, the pool, the uniform writer, the clip fix-up) run in every `flutter test`. Tests tagged `gpu` render for real and skip themselves without Flutter GPU:

```sh
flutter test --enable-impeller --enable-flutter-gpu --tags gpu
```

Under `flutter test`, Impeller runs a **different backend** from a Windows app (it reports bgra8, d32fS8 depth and render-to-mip support, which points to Vulkan, not the app's OpenGL ES over ANGLE). And in a browser with `example/integration_test/web_gpu_tests.dart`, an app that runs every one of them (CONTRIBUTING, "Running the Tests"). So check on the real backend too: the example's `integration_test/demo_test.dart` draws in a Windows window (`flutter test integration_test -d windows`, with `set_enable_flutter_gpu(true)` in the runner).

## The shader build pipeline

Shaders are GLSL (`shaders/core/`). `hook/build.dart` runs at app build time and calls `flutter_gpu_shaders`' `buildShaderBundleJson` with `core.shaderbundle.json`, which maps shader names to files; `impellerc` compiles them into `build/shaderbundles/core.shaderbundle`, listed under `flutter: assets:` for every platform. On the web `shader_bundle_file.dart` reads it, so there is no second set of shaders. Editing a shader and rebuilding recompiles the bundle.

- **Shipped copy.** The published package carries a compiled bundle (`.pubignore` lets it through), so the asset exists before the hook first runs in an app and pub.dev's analysis finds it. The hook still rebuilds it with the app's own Flutter SDK, because a bundle only suits the `impellerc` that made it. Run `flutter test` before publishing so the copy is current.

- **One bundle.** Every shader the renderer and the editor use lives in the `core` bundle: a dev-dependency package's assets are not bundled into an app, so an editor package can't ship its own.
- **Asset key.** A dependent app sees the bundle under `packages/just_graphics_engine/build/shaderbundles/…`; this package's own tests run it as the root app, where the key has no `packages/` prefix. `lib/src/gpu/shader_bundle_loader.dart` tries both.
- **Stay WebGL2-expressible:** uniform blocks and samplers only (no storage buffers, no compute), at most 16 textures.
- **GLSL ES 3.00.** The hook passes `glesLanguageVersion: 300`. The default (ES 1.00) has no `texelFetch` or `textureSize`, and `impellerc` aborts on the skinning shaders without it. Windows runs OpenGL ES 3 through ANGLE and Linux through EGL, and WebGL2 is ES 3.00 too.

| Shader | Use |
|---|---|
| `lit.vert` / `lit.frag` | Meshes: metallic-roughness PBR, instanced, every light and its shadows |
| `lit_skinned.vert` | Skinned meshes, joint palettes from a float texture |
| `lit_skinned_uniform.vert` | Skinned meshes, palette in a uniform block (fallback) |
| `shadow.vert`, `shadow_skinned*.vert`, `shadow.frag` | Shadow maps, the sun's and the lights' |
| `far.frag` | A shadow map's square, or one light's, wiped before it is drawn again |
| `shadow_masked.vert`, `shadow_skinned*_masked.vert`, `shadow_masked.frag` | Alpha-masked casters, cut out by their base colour's alpha and cutoff |
| `fullscreen.vert` | One screen-covering triangle at the far plane |
| `sky.frag` | The sky behind everything: a gradient, a skybox, or the air's with clouds, sun, moon and stars |
| `sky_view.frag` | The air's light by direction, drawn into a small map the sky and the fog read |
| `water.vert`, `water.frag` | A water surface: waves, reflections, what is under it, foam |
| `rain.vert`, `rain.frag` | Rain and snow round the camera |
| `scene_depth.frag` | How far the opaque picture is, copied for the water to read |
| `contact_shade.frag`, `contact_blur.frag` | Soft shade where surfaces meet (GTAO), at half size, and its blur |
| `velocity.vert`, `velocity_skinned.vert`, `velocity.frag` | How far moving things moved on screen since the last frame |
| `temporal.frag` | Temporal anti-aliasing, and making a full picture up from a smaller one |
| `focus_down.frag`, `focus_blur.frag`, `focus_mix.frag` | Depth of field, at half size |
| `motion_blur.frag` | Motion blur |
| `luminance.frag`, `exposure.frag` | How bright the picture is, and the exposure following it |
| `tonemap.frag` | HDR → display (exposure, grade, ACES, lookup table, vignette, grain, sRGB encode) |
| `bloom_down.frag`, `bloom_up.frag` | Bloom's bright pass and its down/up chain |
| `fxaa.frag` | FXAA after tonemapping |
| `wire.vert`, `wire_skinned*.vert`, `color.frag` | Lines over the scene: a wireframe's edges and overlays, skinned ones posed |
| `particle.vert`, `particle.frag` | Particles: a quad per instance, facing the camera, stretched or flat, premultiplied; soft ones fade against the scene's depth |
| `ribbon.vert` | Particle trails: strips built on the CPU, drawn with `particle.frag` |

The lit shaders are put together from parts: `frame.glsl` (the `Frame` block every vertex and lit shader shares), `lights.glsl` (the point and spot lights and the grid that finds them), `shadows.glsl` (the filters, the sun's cascades and the lights' faces) and `lighting.glsl` (what a surface sends to the eye).

Every shader in the bundle is one the renderer draws with: the GPU layer's own tests draw with them too (`WireVertex` for flat colour, `FullscreenVertex` + `FxaaFragment` to read a texture back), so no test-only shader ships in an app.

## Assets (`lib/assets.dart`)

`loadModelData(bytes, name:, fetch:)` reads `.glb` or `.gltf`:

1. Find the files the model refers to (`modelFilesOf`: a GLB's JSON chunk on the calling isolate, a `.gltf`'s JSON in a background one) and fetch each once, all at once, with `fetch` (relative to the model).
2. In a background isolate (`compute`), the file is split or its JSON decoded, `data:` URIs decoded (base64 or percent-escaped bytes), and `gltfToModel` builds `ModelData`:
   - **Refuses** files whose `extensionsRequired` it can't honour (Draco, meshopt, KTX2/Basis) with a message naming them.
   - **Reads** accessors with every component type, `normalized`, `byteStride` and sparse substitution (`gltf/accessors.dart`), so `KHR_mesh_quantization` works (quantized positions are dequantized by the node scale, as the spec intends).
   - **Builds** one interleaved vertex layout for every primitive (16 floats: position, normal, tangent, uv, colour; see `VertexOffsets`). Strips and fans become lists. No normals → flat normals, one vertex per corner (the spec's rule). No tangents → zeros, and the shader derives a frame from screen-space derivatives.
   - **Materials:** metallic-roughness with every map, `KHR_materials_unlit`, `KHR_materials_emissive_strength`, `KHR_texture_transform` (one transform per material: the first map's that has one); **lights:** `KHR_lights_punctual`.
   - **Says what it drops** in `ModelData.warnings`: a texture on a second UV set (it reads the first), joint influences past the fourth, morph-target animation.
   - **Fails the load** with a `FormatException` for a malformed file: an accessor past its buffer view, an animation sampler with fewer values than its keys need.
3. Images stay encoded in `ModelData`, copied out of a GLB's buffer so the file can be let go of. `ModelUploader` decodes each once per colour space on the root isolate (`decodeImage`, keeping straight alpha as glTF authors it) and builds mips in a background isolate (`buildMips`): colour maps average in linear light. flutter_gpu has no mip generation, and allows at most `floor(log2(min(w, h)))` levels (`GpuDevice.maxMipLevels`; the null device answers the same). The uploaded `GpuModel` keeps its `ModelData` without the images' pixels (`ModelData.withoutImages`). Where nothing is drawn (a null device standing in for a missing GPU) `ModelUploader.decodeTextures` off skips decoding altogether.

`modelClipNamesOf(bytes)` reads only the JSON (a `.glb` may end after its JSON chunk) and names the clips with the loader's own rule (`gltf/gltf_to_model.dart`: an animation's name or `animation <index>`; none for one that moves no node's translation, rotation or scale), for a tool that lists a model's clips without loading it.

Axes are left as the file has them (glTF: +Y up). The renderer applies one correction when a model is placed (`gltfToEngine`, a 180° turn about X into the engine's +Y down, +Z forward); being a rotation, it keeps winding.

### Import settings and cooked models

A model may have settings beside it (`ModelImportSettings`, `<model>.import.json`: scale, the largest texture, mipmaps, material changes). `cookModel` applies them and writes a cooked copy (`<model>.jmodel`, `CookedModel`): a JSON header and 4-byte-aligned blobs — the vertex and index arrays as the uploader takes them, and every texture decoded, shrunk and mipped (`ImageData.levels`). A loader reads the cooked copy in place of the file when there is one (just_game_engine's `Graphics3DModels` does when the bundle lists it), so a game parses no glTF and decodes no image. Geometry and animations are copied out of the cooked file; texture levels are views into it, let go of once uploaded.

- **Stamp.** The cooked header carries a stamp (`cookStamp`): an FNV-1a hash, exact on the web too, of the model file, every file it refers to (`modelFilesOf`: a `.gltf`'s buffers and images), the settings and `cookerVersion`. The editor cooks a model again when any of them changes.
- **Formats.** Textures are stored with straight alpha (format 1 stored them premultiplied). Formats `CookedModel.oldestRead` (4) to `version` (5) are read: `CookedModel.isCooked` is false for any other, so a loader falls back to the model file, and the stamp (null for an old file) says to cook it again.
- **Packed textures.** Format 5 can hold its textures in blocks of 4 × 4 pixels (`PackedImage`, beside `RgbaImage`; both are a `LevelImage`). `ModelImportSettings.textureCompression` says how a model's are packed, and `auto`, the default, leaves it to whoever cooks: plain while editing, the platform's own for a release. The encoders (`BlockCompression`) are plain Dart in an isolate. A picture whose sides aren't multiples of 4 is drawn 1 to 3 pixels larger first; one under 64 pixels stays plain. `cookTexture` writes a picture as KTX 2 (`Ktx2`).
- **What a GPU samples** (`GpuCaps.compression`): Vulkan and OpenGL ES on Android sample ETC2, Windows' OpenGL ES (ANGLE) ETC2 only, WebGL 2 on a desktop BC only. The uploader unpacks what the device can't sample, so one file draws the same everywhere.
- **Vertices** go to the GPU packed (`VertexPacking`): 32 bytes, 48 with a skin, half of what a `ModelData` holds. Normals are two 15-bit numbers, tangents 12 and 11 bits, colours 8 bits a channel, weights 32767ths. The bits travel in float attributes, since Impeller's OpenGL ES takes no integer ones; `VertexPacking.carried` keeps every pattern a normal number, and `shaders/core/vertex.glsl` reads them back.

## The renderer (`lib/renderer.dart`)

`Renderer3D.render(scene, view, surface)` draws one frame:

1. **Cull** every visible `MeshInstance` against the frustum of the engine-convention view-projection. World bounds are cached per instance until it moves (`setWorld` / `markMoved`).
2. **Key and sort** (`SortKey`): opaque and alpha-tested draws by phase, pipeline, material, mesh, then front to back in coarse buckets; blended draws back to front by their exact distance (buckets would put two panes a metre apart in one, drawn in material order). A mirrored instance (a transform with a negative determinant) sorts apart: its triangles wind the other way, so its runs are drawn with the front face turned round (`setCull(frontClockwise:)`); a batch is mirrored or not as a whole (`InstanceBatch.mirrored`).
3. **Batch:** runs of one primitive, one material and one winding become one instanced draw. Per-instance data is a model matrix and a normal matrix (inverse transpose, so non-uniform scale lights correctly; `InstanceBatch.writeInstance`), 112 bytes, written into the frame's arena.
4. **Lights** (`light_pass.dart`): a sun, the point and spot lights whose reach is in view, and a hemisphere ambient ("up" is -Y). See *Many lights*.
5. **Passes:** opaque → decals (`Render3DScene.decals`, in their order, blended, depth tested and not written; meshes cut from surfaces' triangles by just_game_engine, drawn with the lit pipeline and the built-in decal atlas, `DecalAtlasData`; a decal on a skinned body skinned by its palette) → projected decals (`projected_decal_pass.dart`: `Render3DScene.projectedDecals`, one instanced call of unit-cube boxes, front faces culled and depth untested so a camera inside one still draws it; the fragment rebuilds the scene's point from the scene's depth — the r32f target `_sceneDepthPass` draws, at full size for them, round the boxes and the soft particles alike — and multiplies the decal's colour in, `GpuBlend.multiply`) → sky (far plane, depth `lessEqual`, only where nothing was drawn) → transparent → particles (`particle_pass.dart`: each `ParticleRibbonDraw3D` — trails, strips built on the CPU — one call, then each `ParticleDraw3D` one instanced call of six-vertex quads built in the vertex shader, premultiplied so added light and smoke share a call, depth tested and not written; the built-in sprites are one atlas made in code, `ParticleAtlasData`; mesh particles are `InstanceBatch`es in `Render3DScene.particleMeshes`, drawn with the other batches, their instances `streamed` into the frame's memory), into an rgba16f target with 4x MSAA resolved into a single-sample texture; then a tonemap pass into the surface frame. Without an HDR target the lit and sky shaders tonemap themselves and draw straight into the surface.

The renderer's bookkeeping lives on the renderer, not on what it draws: each material's uniform block (a persistent buffer, written once) and each batch's uploaded instances are kept in `Expando`s, so two renderers on two devices never share one. Intermediate targets come from `RenderTargetPool`; views drawn in one displayed frame pass its number (`render(frame:)`), so a target ages by displayed frames, not by views. Each uniform block has one `UniformWriter`, reused frame after frame.

- **Frames in flight.** `render` counts the frames submitted and not yet finished (`framesInFlight`); a caller drawing every vsync skips a frame while `isBusy` (`maxFramesInFlight`, 2), so a GPU that falls behind doesn't queue surfaces and arenas without end. `Scene3DView` does.
- **Failure.** A frame that throws while it is recorded gives back its surface frame unpresented, abandons its commands, frees its targets and rethrows.
- **Code.** `renderer_3d.dart` holds the class and the frame's orchestration; its passes are parts of the library: `draw_lists.dart` (collect, sort, batch, draw), `light_pass.dart`, `shadow_pass.dart`, `light_shadows.dart`, `joint_palettes.dart`, `frame_uniforms.dart`, `post_process_3d.dart` (bloom, tonemap, FXAA) and `editor_lines.dart`. The pipelines and vertex layouts are `renderer_3d_pipelines.dart` (internal).

Measured 2026-10-09: 2,000 moving instances cost 1.3 ms of CPU per frame on the null device (debug test build); 300 unbatched draws at 1280×720 with MSAA and HDR cost 3.3 ms CPU and 6.1 ms per frame including the GPU on Windows (OpenGL ES over ANGLE, debug build).

## Skinning and animation

- **Data.** The loader reads `JOINTS_0`/`WEIGHTS_0` into a second vertex stream (`PrimitiveData.skin`, 8 floats per vertex, weights scaled to sum to 1), skins (joint nodes, inverse bind matrices) and animations (channels and samplers). Nodes keep their translation, rotation and scale, so they can be animated. Morph-target channels are skipped with a warning.
- **Clips** (`AnimationClip`) sample STEP, LINEAR (slerp for rotations) and CUBICSPLINE keys into a `Pose`: flat arrays of every node's TRS. Each sampler remembers its last key, so playback moving forward never searches. `Pose.blend` crossfades two poses (rotations the short way).
- **Skeleton** turns a pose into model-space node matrices, parents first, with no allocation. It then turns those into each skin's palette: per joint, the top three rows of `joint · inverseBind`. A skinned mesh is placed by its joints, not its node, as glTF asks.
- **`PosedModel`** is one placed copy of a model in its own pose. It owns the palettes and each skin's bounds (joint positions grown by the furthest any vertex sits from its joint, so culling stays correct while it moves), and moves its instances on `place`.
- **On the GPU** (`SkinningMode.texture`): every palette drawn in a frame is packed into one `rgba32f` texture (256 joints per row, three texels per joint): one the GPU has finished with, from a few spares (up to 4 kept), given back once the frame is drawn, so the GPU never reads one being written. The per-instance data carries where its palette starts (the renderer keeps that offset itself). Characters sharing a mesh and material therefore stay one instanced draw. `SkinningMode.uniforms` is the fallback for devices without float textures: one palette (at most 64 joints) per draw in a uniform block. Both are tested to draw the same picture.
- **Lines** follow the pose too: a wireframe's skinned instances, and an overlay given the instance's palette (`OverlayDraw.skin`), draw through the skinned wire pipelines.
- **In a game**, just_game_engine's animation player and sockets drive `PosedModel`s from components; see its ARCHITECTURE.md.

## Many lights

- **Clustered forward.** The view is cut into 16 × 9 × 24 cells (`LightGrid`: slices of depth grow with the distance, out to the furthest light's reach). Each frame the CPU lists, for each cell, the lights whose reach meets it; a fragment finds its cell and goes through that list alone. So a light costs what it reaches of the picture, and a hundred lamps cost about as much as eight (`Renderer3D.lights`: at most 256, 32 to a cell; `phone()`: 64 and 12).
- **One texture.** Lights (four texels each), their shadow faces (five each), the grid and its lists go in one `rgba32f` texture of 256 texels a row, one the GPU has finished with, as the joint palettes. A cell is one number, `first * 64 + count`.
- **Lights without a range** reach every cell, so they stand in the uniform block that lights every fragment: the eight brightest. With eight lights or fewer in view, or no float textures, all of them do, and there is no grid.
- **Too many:** the brightest at the camera are kept, and one about to give way fades out first (`stats.lightsDropped` counts what full cells left out).

## Shadows

- Shadow maps: Flutter GPU can't sample depth textures, so the shadow passes write depth into an `r32f` colour target, with a depth buffer for testing. The lit shader reads them back with `texelFetch` and filters them itself (`ShadowFilter`: `quick`, 3×3 texels; `soft`, 4×4 weighted; `contact`, sharp where the caster is near and softer further off, for desktops).
- **The sun** (`renderer.shadows`): one to four cascades of 2048² in one atlas; two over the first 40 m by default, four for 200 m and more. A fragment's cascade goes by its depth in view, and the last tenth of one turns into the next.
- **Fit** (`ShadowFitter`, one per renderer with its own scratch): the bounding sphere of the camera's frustum, cut at each cascade's end. Its size only changes in 1/16 m steps and its centre moves in whole texels, so edges don't crawl as the camera moves or turns. The box reaches `casterReach` (60 m) further towards the sun, so casters out of view still count.
- **Far cascades take turns:** with three or four, those from the third on are drawn every `farFrames` frames, one a frame, a little wider than they need so they still cover the view meanwhile. Their atlas is kept, one for each surface.
- **Point and spot lights** (`renderer.lightShadows`, `Punctual3DLight.castShadows`): one square of the light shadow atlas for a spot light, six for a point light (`light_shadows.dart`), the brightest lights first. A square is drawn again only when what stands in it moved, came or went, or its light moved, and no more than `facesPerFrame` a frame. Lights an app makes anew each frame say who they are with `shadowKey`.
- **Acne:** receivers are moved off their surface by 1.5 texels before the lookup (2 for a light's), plus a small depth bias.
- **Casters** are culled against each map's box and batched by mesh (any material), skinned ones through their own pipeline; those too small to cover a texel are left out. Alpha-masked casters (and masked batches: grass, leaves) go through the masked pipelines, batched by material too, and are cut out by their base colour's alpha as they are when drawn. They cost extra draws: `stats.shadowDrawCalls`.
- **Kept textures.** Impeller's Vulkan backend starts every pass into a texture the way it did the first, whatever the others ask for. So a texture passes draw over is made for it (`GpuTextureDesc.kept`): each pass into it takes what it holds (`GpuLoad.load`) and wipes the part it draws again itself (`far.frag`). Bloom's chain is kept too.

## Look: depth, fog, contact shade, anti-aliasing, the finish, image-based light

- **Fog** (`Environment.fog*`): exponential past a start distance, in the lit shader; the sky's horizon fades into the same colour.
- **Bloom** (`Renderer3D.bloom`): a bright pass, then a chain of half-size rgba16f targets down and back up, added in the tonemap pass. A chain of separate targets, as Flutter GPU cannot render into a mip level on GLES.
- **Depth** is a reversed float: 1 at the near plane, 0 far away, in `depth32fStencil8` where the device draws into it. What two surfaces a kilometre off are told apart by goes from metres to millimetres on OpenGL ES and WebGL 2. The main view's passes clear to 0 and compare `greater`; shadow maps and the impostor atlas keep the plain way. `ClipFixup.reverseDepth` turns a projection round; a browser without `EXT_clip_control` keeps its own range and so less of the gain.
- **The scene's depth without a pass of its own.** An HDR picture's alpha holds how far each pixel is (`scene_depth.glsl`: the logarithm, 6 cm to 8 km, a hundredth of a percent a step), written by whatever is opaque, by the sky as far away, and left alone by everything blended (`GpuBlend` never touches the target's alpha). The passes below read it: no draw is repeated for them. First-person hands write that they are held, and are left out of shade, focus and motion blur. Soft particles and projected decals, drawn while the picture is, still need `_sceneDepthPass`.
- **Contact shade** (`Renderer3D.contactShade`, off): ground-truth ambient occlusion at half size, two slices a pixel in a 4 × 4 pattern that the blur takes out exactly. It is worked out from a finished frame and used by the next, found again through the last frame's camera, so it darkens ambient light alone and costs no depth prepass.
- **Temporal anti-aliasing** (`Renderer3D.temporal`, off) replaces MSAA: the scene moves a part of a pixel each frame, and `temporal.frag` gathers eight of them, clamped to what the neighbourhood holds now. The camera's movement comes from depth; `velocity_pass.dart` draws again only what itself moved (rigid, skinned and streamed instances). With `Render3DView.sceneScale` below 1 the scene is drawn smaller and the gathered picture is full size. What a view remembers lives in `view_past.dart`, one a surface; a jump of the camera (`Render3DView.cut`, more than 20 m or half a turn) starts afresh, and `Render3DScene.shiftOrigin` keeps it across a floating origin's shift.
- **The finish** (`Renderer3D.post`, or a view's own `Render3DView.post`: `PostSettings3D`), in this order: focus blur → motion blur → automatic exposure → bloom → exposure, white balance, vignette, lift/gamma/gain, contrast, saturation, ACES, a lookup table, grain. Everything starts neutral, and a pass runs only when something asks for it. `PostSettings3D.blend` mixes two, for volumes.
- These need an HDR target (`Renderer3D.hdr`); without one they are off, but for the exposure.
- **FXAA** (`Renderer3D.fxaa`): tonemapped into rgba8, then FXAA: cheaper than 4× MSAA on a phone.
- **Dynamic resolution** (`DynamicResolution`): told each frame's time, it lowers a render scale while frames run long, and raises it again. The caller applies the scale to the view's size (just_game_engine's scene renderer does); `Renderer3D` itself never reads it.
- **Image-based light** (`Environment.map`, `GpuEnvironmentMap`): a small half-float cube of the surroundings — the gradient sky, or an equirectangular `.hdr` skybox — built on another isolate (`EnvironmentMapData`). Its levels, down to 2×2 (as many as Flutter GPU takes for a cube, which leaves out 1×1), are GGX-prefiltered on the CPU, level m for roughness m / (levels - 1); `GpuEnvironmentMap.maxLod` keeps that spacing, so a surface reads the level blurred for its roughness. A large panorama is averaged down to about four pixels a texel before it is sampled, so a small bright sun keeps its light. Its diffuse light is nine spherical-harmonic coefficients. The lit shader takes diffuse ambient from the harmonics and reflections from the cube (`textureLod` by roughness, with Karis' analytic environment BRDF, so no lookup texture); without a map it keeps the hemisphere light. Faces follow the shared cube convention (`EnvironmentMapData.directionOf`) in the renderer's axes (+Y down); a GPU test checks each face lands where its axis points. `Environment.skybox` draws the map as the sky too.
- **Soft particles** read the scene's depth, which Flutter GPU can't sample from a depth texture and OpenGL ES can't write beside the colour (no multiple render targets). So a frame holding a soft particle (`ParticleDraw3D.soft`) first draws its opaque draws and batches again through the shadow casters' pipelines, from the camera, into an `r32f` target at `softParticleScale` of the pixels (`_sceneDepthPass`): each fragment's distance along the view, in metres. Where nothing is drawn it holds a far value. It costs about one draw call per opaque run or batch — the scene's opaque draw count again — so it is on only in such frames, and just_game_engine asks for it at high quality only.

## The world outdoors

Everything here is off until the scene's `Environment` asks for it, and works on Vulkan, OpenGL ES 3 and WebGL 2.

- **Air** (`Environment.atmosphere`, `AtmosphereSettings`): `AtmosphereTables` works out how air, haze and ozone scatter the light of a sun and a moon, on the CPU and another isolate (`Renderer3D.prepareWorld`; about a tenth of a second, again only when `haze` changes), as two small textures. `sky_view.frag` makes a map of the whole sky from them, drawn again only when what lights it moves; `sky.frag` and the fog read that map, so a sky costs no more than a skybox. `AtmosphereLight.lightOf` gives the sunlight that reaches the ground, and `AtmosphereTables.environment` an environment map of the sky to light the scene with. It needs an HDR target; without one the caller's gradient is drawn.
- **Clouds** (`Environment.clouds`, `CloudSettings3D`): a layer of noise stepped through on the sky, with high wisps over it. Their shadows on the land (`clouds.glsl`) read the same noise, so shadow and cloud agree.
- **Fog in height**: `fogThinning` and `fogBase` make it a layer (worked out exactly along the ray), and `fogSun` brightens it toward the sun. With the air on, far things take the colour of the sky behind them.
- **Wind** (`Environment.wind`, `WindSettings3D`): `sway.glsl` leans what has a `sway` (`MeshInstance.sway`, `InstanceBatch.sway`) in the lit, shadow, velocity and wireframe shaders alike. A mesh is rooted at its own origin; it bends more the higher it is, its size kept. Not for skinned meshes or impostors.
- **Wet ground** (`wetness`, `puddles`): darker and smoother where it faces up, with puddles on level ground. What is under a roof stays dry: a **cover map**, 256 × 256 over 110 m round the camera, holds the highest thing at each spot, drawn from above through the shadow casters' pipelines, a part at a time as the camera moves.
- **Rain on surfaces** (`Environment.surfaceRain`, `SurfaceRainSettings`): `surface_rain.glsl` lays drops over every lit material, after `wetten()`: beads on what is smooth, drops that run down what is steep and leave a trail (dark on what is rough, a low ridge of water on what is smooth), dark bands on rough walls that carry across a street, rings on puddles and wet ground. Each is worked out in a plane on the surface, at most one drop to a square or column, so nothing looks at its neighbours and there is no texture. The planes are kept by the instance (`instance_place`: its place, and its turn about the upright), so a car takes its drops along and a spinning wheel does not spin them. What is smaller than about two pixels is left out, so it does not glitter. Splashes are one instanced draw (`splash.vert`): each lands on the height the cover map holds, and none where that map has an edge.
- The cover map holds what casts shadows, and ground that does not (it lies flat and reaches below the eye), or splashes would find nowhere to land on it. What moved within the last 60 frames is left out, as the map is kept for up to 120: a passing car would leave a dry patch, and splashes in the air. A wall is as wet as the ground 1.3 m before it, since rain slants in under a ledge.
- **Rain and snow** (`Environment.precipitation`): one instanced draw of a box of drops that wraps round the camera, moved in the vertex shader. A raindrop nearer than 6 m is drawn no bigger than one that far off, and fainter. A drop under the cover map's height is not drawn, so none falls indoors.
- **Water** (`Render3DScene.waters`, `WaterSurface`): up to four long waves moved in the vertex shader over a grid round the camera, small ripples in the fragment shader. `WaterSurface.heightAt` gives the drawn height on the CPU, for boats. What is under it shows through a copy of the scene's picture and depth, darker with depth; it reflects the environment map and the sun, foams at shores and crests, and from below it shows the sky through Snell's window. Water is drawn after the opaque scene and before what is blended.
- `Material3DData.glowsAtNight` scales a material's glow by `Environment.night`: lit windows, with no change to a scene's materials at dusk.

## Draw cost on phones

Measured on a Pixel 8 (Vulkan, profile build) with a benchmark app run through `flutter drive --profile` (not part of the package):

- a bare `drawIndexed` costs about 40 us with one uniform block and two vertex buffers bound, and about 62 us with the lit pipeline's three blocks and five textures;
- each `bindTexture` costs about 4 us, a uniform bind about 25 us, and `setCull` + `setBlend` together about 25 us;
- the cost is paid when the draw is recorded; submit is about 2 us per draw.

300 unbatched draws take about 51 ms of CPU per frame on the phone, against 3.3 ms on Windows. So the renderer instances everything it can, and the Flutter GPU backend's pass skips any call that repeats what the pass already holds. That is safe because Flutter GPU keeps bindings and state on a pass until the pipeline changes, and the cache is forgotten then. Plan for about 100 draws per frame on a phone.

## The widget (`Scene3DView`)

`Scene3DView` is the whole renderer in one widget, for apps without a game engine. A `Ticker` bumps a notifier its `CustomPainter` repaints on; each paint calls `onFrame` (move the camera, animate), sizes the `Render3DView` at layout size x device pixel ratio x `renderScale` (and sets a perspective projection when given `fieldOfView`), renders into a `GpuSurface` of its own and draws `surface.image` over its box. `GpuImageSurface.currentImage` hands out a new `ui.Image` each call, so it disposes the image after drawing (the recorded picture holds its own reference). The frame is submitted without waiting; `onRendered` hands out the future that completes when the GPU is done. While the renderer `isBusy` it skips the frame (no `onFrame`, no render) and draws the last image again. The paint sits behind a `RepaintBoundary`, so widgets drawn over it repainting don't render the scene again. With no renderer (`Renderer3D.tryCreate` gave null) or after a failed frame, it shows the reason as plain widgets.

Under `flutter test`, a frame's GPU work submitted inside `testWidgets`' fake-async pump never reports back; the widget's GPU test runs on `LiveTestWidgetsFlutterBinding`, in real time.

just_game_engine's 3D (`package:just_game_engine/just_game_engine_3d.dart`) draws a world with the same renderer from a `SceneRenderer` of its own; its ARCHITECTURE.md covers the components, model loading and interpolation.

- **`example/`** is a Flutter app with the GPU switch on in every runner and no game engine: it loads the models `tool/make_models.dart` generates, places them in a `Render3DScene` and draws it with a `Scene3DView`. `integration_test/demo_test.dart` draws it in a real window (`flutter test integration_test -d windows`) and saves `build/demo.png`.

## flutter_gpu pitfalls (found the hard way)

- **Bindings outlive draws.** A render pass keeps buffers, uniforms and textures bound until `clearBindings()`. Binding another pipeline and drawing with the previous pipeline's bindings still attached makes Impeller build an invalid descriptor layout (a crash on Vulkan). `GpuPass.setPipeline` clears bindings whenever the pipeline changes.
- **One render pass per command buffer.** Two passes in one flutter_gpu command buffer, where the second samples what the first drew, crash on Vulkan. `GpuCommands` gives every pass a command buffer of its own and submits them in order (no waiting in between is needed).
- **Mip limit**, see Assets.
- **Binding what a shader doesn't have.** Binding a texture the shader doesn't declare — or that its compiler took out as unused — crashes natively, with no message. The passes ask the pipeline what it has.
- **Early returns on Windows.** Direct3D's compiler, under ANGLE, can fail or crash on a fragment shader that returns early from `main()` or samples with implicit gradients after a branch. Take the gradients first (`textureGrad`) or use `textureLod`, put the branch in a function, and keep `main()` to one end.
- **API churn.** 3.47 made `ShaderLibrary.fromAsset` asynchronous and moved draw counts onto `draw`/`drawIndexed`. flutter_gpu calls stay inside `lib/src/gpu/` (the backend and the shader bundle loader).
- **Crashes look like hangs in tests.** A native crash ends a `flutter test` run with "did not complete" and no message; run the same code under `flutter test` with stderr unfiltered to see SwiftShader's warnings.

## Shader uniform binding

- **Blocks are found by their GLSL type name**, not the instance name: for `uniform Frame { … } frame;` the slot is `Frame`. (The first version used the instance name, from reading Impeller's reflector source, and failed at runtime with "missing the uniform block"; verify reflection names by running them.) Plain samplers are found by their variable name.
- **A block declared in both stages is bound in both.** `bindUniform` targets one stage's slot; `GpuPass.setUniforms` binds the same buffer view to every stage of the current pipeline that declares the block.
- **Offsets come from reflection** (`GpuUniformBlock.offsetOf`), never from a hand-written std140 layout; `UniformWriter` writes at those offsets.

## Platform support and known issues

`flutter_gpu` requires Impeller, and Impeller's platform support is uneven. See `README.md` for the user-facing support table; the rest of this section is the *why*, for anyone debugging a new platform.

### Android: OpenGL ES, and when it may be drawn with

Impeller on Android prefers Vulkan and falls back to OpenGL ES on devices without it, or whose Vulkan it doesn't trust. In a release build it always picks for itself: the `ImpellerBackend` manifest entry counts in debug and profile builds only. Up to 0.2.0 this package refused OpenGL ES on Android, because the first `RenderPass.draw()` could hang the app for good.

**Why it hung** (found 2026-12-25 on Flutter 3.47.9, from the engine's source and an emulator). On OpenGL ES, Flutter GPU makes a pipeline when it is first drawn with: the UI thread posts the work to the raster thread and waits for it. The raster thread can only do it while its OpenGL ES context is current, and Android makes that context current with the app's window and takes it away with the window. So a first draw before the window is there (in `main`, or in the first post-frame callback, when that frame is not rasterized yet), or while the app is in the background, waits for ever. Shaders and timing have nothing to do with it, and Windows' and Linux's raster threads keep their context.

**What we do.** Drawing one pixel with `Picture.toImage` makes the context current on the raster thread, window or not, and leaves it so. `GlContextGate` (`gl_context_gate.dart`) does that once at the start and again each time the app comes back; between, while the app is hidden, it is closed. `FlutterGpuDevice.gate` is that gate on Android's OpenGL ES and null everywhere else. `Renderer3D.create` waits for it; `Renderer3D.render` draws nothing while it is closed, and `isBusy` is true. Code that draws with a `GpuDevice` itself must wait for the first render, or do the same.

**What is still refused** (`createGpuDevice`): OpenGL ES 2, as the shaders are GLSL ES 3.00 (told by ETC2, which every ES 3 device samples and no older one does), and MediaTek MT6762 and MT6765 on Android 10 or older (`android_gles.dart`), where Flutter gives the context up after every frame, so that every new pipeline would hang.

**What can't be asked.** Flutter GPU says every uncompressed format can be drawn into, whatever the driver can do. So on this backend `Renderer3D.create` draws grey through `rgba16f` and `r32f` targets and reads it back: without the first it draws straight to 8 bits, without the second it draws no shadows, soft particles or projected decals.

**Reading back.** `Image.toByteData()` on a texture's own image reads in another OpenGL ES context, which gave zeros on Android even once the GPU was done. `readBack` and `readImage` (`read_back.dart`) read a picture the image is drawn into.

**Verified** on an x86_64 emulator with OpenGL ES 3.1, in debug builds: every test tagged `gpu` passes, and the example draws the same colours as on Vulkan. Not verified on a phone: a driver that can't compile one of the shaders could still end the app there.

### Windows / Linux: Impeller on OpenGL ES (Flutter 3.47 and later; Linux untested)

Flutter 3.47 made Impeller the default renderer on Windows (OpenGL ES over ANGLE, which runs on Direct3D 11) and Linux (OpenGL ES over EGL), and 3.47.1 added a project-level Flutter GPU switch to both embedders ([flutter/flutter#190871](https://github.com/flutter/flutter/issues/190871)): `project.set_enable_flutter_gpu(true)` in `windows/runner/main.cpp`, and `fl_dart_project_set_enable_flutter_gpu` on Linux. Release builds need the switch; `flutter run --enable-flutter-gpu` only works in debug builds.

Verified on Windows 11 (Flutter 3.47.6): a release build renders skinned models, and `flutter test --enable-impeller --enable-flutter-gpu` renders headless, including this package's build-hook shader bundle.

### Web: WebGL 2

Flutter web renders through Skia (`canvaskit`/`skwasm`), not Impeller, and has no Flutter GPU (as of Flutter 3.50). `backends/webgl_gpu_device.dart` is the same `GpuDevice` over the browser's own WebGL 2:

- **One context.** Browsers allow a page few WebGL contexts, so every device shares one, on an `OffscreenCanvas` the page never shows.
- **The shaders are the bundle's.** `impellerc` writes GLSL ES 3.00 for OpenGL ES, which WebGL 2 takes as it is. Its vertex shaders multiply y by `_impeller_y_flip`; the device sets that to -1, so a texture's first row is the top of its picture, as in one uploaded. That turns every triangle's winding round, so front faces are named the other way.
- **Recorded, then made.** A pass keeps its calls and makes them in `submit`. The frame's data is then uploaded in one go, and commands given up cost nothing.
- **Index buffers apart.** WebGL refuses to use one buffer for indices and for anything else. A `GpuBuffer` makes a WebGL buffer for each use when a draw first needs it.
- **Showing a frame.** The surface's texture is copied to the canvas, taken out as an `ImageBitmap` (no copy) and handed to Flutter as a `ui.Image`, all before `submit` returns, so the surface's texture is free for the next frame at once.
- **When the GPU is done** is asked of a fence, once a millisecond; a page can't wait for one.
- **Reading back** is `readPixels`, exact and at once (`ReadableGpuTexture`), where a native backend draws the texture's image and reads that.
- **A lost context** stays lost: submissions complete with false, and nothing more is drawn. A new device makes a new context.

Verified in Chrome 156 on Windows (ANGLE on Direct3D 11), JavaScript and WebAssembly: every test tagged `gpu` but `clear_test.dart` (which calls Flutter GPU itself) passes, and the example draws as `flutter test` does on Windows but for a step or two at a few edges. Debug builds ask WebGL for errors after every submission.

**The import breaks the build.** Importing `package:flutter_gpu` anywhere in a web build's import graph fails both `flutter build web` and `flutter build web --wasm`, because it imports `dart:ffi` and `dart:nativewrappers`. So only the native device backend imports it, behind the gpu barrel's conditional export. The example builds with both `flutter build web` and `flutter build web --wasm`.

## Capabilities measured on 2026-10-09

| | Windows (OpenGL ES / ANGLE) | Android emulator (OpenGL ES) |
|---|---|---|
| Default colour / depth format | rgba8 / d24S8 | rgba8 / d24S8 |
| Offscreen 4x MSAA | yes | yes |
| Render into a mip level | **no** | **no** |
| Sample hand-uploaded mips | yes | yes |
| Anisotropic filtering | 16 | 1 |
| Uniform buffer alignment | 256 | 256 |
| Texture compression | ETC2 only | ETC2, ASTC |
| rgba16f render target | yes | yes |

Other findings:

- **No multiple render targets on OpenGL ES.** Impeller's OpenGL ES render pass binds only colour attachment 0, so the renderer shades forward.
- **Clip space:** +Y in clip space lands at the top of the rendered image (`test/gpu/device_test.dart` checks this).
- **Readback:** reading an image back straight after `submit()` returned all zeros on Windows. Waiting for `submit(completionCallback:)` first fixes it. On Android's OpenGL ES the image must also be read through a picture (`read_back.dart`).
- **Shader bundle keys:** an app that depends on this package sees its bundles under `packages/just_graphics_engine/build/shaderbundles/…`; the package's own tests run it as the root app, where the same asset has no `packages/` prefix. `loadShaderBundle` tries both.

## Debugging a hang or render failure

1. Check that Impeller and Flutter GPU are on: `createGpuDevice` returns null with a reason otherwise. On Android, logcat says which backend runs: `Using the Impeller rendering backend (Vulkan)` or `(OpenGLES)`. A hang in a first draw on OpenGL ES means something drew while `GlContextGate` was closed.
2. Reproduce under `flutter test --enable-impeller --enable-flutter-gpu` and read stderr unfiltered: SwiftShader prints what it rejects before a crash.
3. Bisect by turning renderer features off (sky, HDR, MSAA) one at a time, then reproduce the failing combination in a small test against `GpuDevice` directly. Remember that `bool.fromEnvironment` only sees `--dart-define` values when it is called as `const`.
