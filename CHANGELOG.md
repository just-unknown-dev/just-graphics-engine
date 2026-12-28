## 0.3.0

3D on the web, and on Android's OpenGL ES for the devices Impeller doesn't run Vulkan on. The world outdoors: a sky, clouds, fog, water, wind, rain and snow. Up to 256 lights, with shadows from lamps; a sharper, steadier picture; and textures and vertices in much less memory.

### Added

* The web draws 3D, with WebGL 2: `createGpuDevice` gives a WebGL 2 device there, in JavaScript and WebAssembly builds, and everything above it (`Renderer3D`, `Scene3DView`) draws as it does natively, with the same shaders. There is nothing to turn on. Verified in Chrome on Windows; not yet in Firefox, Safari or on a phone. Until now a web build showed a note instead.
* Android's OpenGL ES 3 draws 3D, with the same shaders and the same picture as Vulkan. Until now `createGpuDevice` refused it, because the first draw could hang the app: the renderer now waits until Flutter's raster thread holds its OpenGL ES context, and draws nothing while the app is in the background. Verified on an emulator, not yet on a phone. Still refused, with the reason: devices with only OpenGL ES 2, and MediaTek MT6762 and MT6765 devices on Android 10 or older.
* `GpuCaps.api` (`GpuApi`: `vulkan`, `openGles`, `metal`, `webGl2` or `none`): what a device draws with.
* `Render3DScene.stills` (`StillInstances`): instances that stay as they are, beside `instances`. They are kept in a spatial index that is brought up to date only when one is added, moved (`changed`) or removed, so a frame goes through those in view, not all there are. `addModel(still: true)` puts a model's there.
* `MeshInstance.tint`: an sRGB colour an instance's material is multiplied by, so things that differ only in colour share a material and are drawn in one call.
* `MeshInstance.uvInMetres`: a box's or a plane's texture laid out by the metre at the size it is drawn, so boxes of every size share a mesh.
* `ModelUploader.withIndices`: a mesh with other indices over the same vertices, sharing them on the GPU.
* `Renderer3D.sees`: whether any of a `LodGroup` was in view in the last frame drawn.
* `measureGpuCost`: what each part of a picture costs the GPU (shadows, lamps, sky, water, each effect), found by drawing it without each in turn, since Flutter GPU has no timers of its own. `Renderer3D.trace` (`RenderTrace`) is told what recording a frame spends its time on.
* Many lights: up to 256 point and spot lights in view, where the 8 brightest were used. The view is cut into 16 × 9 × 24 cells, and a surface goes through its own cell's lights alone. `Renderer3D.lights` (`LightSettings3D`) sets how many, and `phone()` what a phone can afford (64). Give lights a `range`: only the 8 brightest without one are used. `stats.lightsDropped` counts what a full cell left out.
* Point and spot lights cast shadows: `Punctual3DLight.castShadows`. The 16 brightest do, over 48 squares of one texture: a spot light takes one, a point light six. A square is drawn again only when something in it moves. `Renderer3D.lightShadows` (`LightShadowSettings`), `Punctual3DLight.shadowKey` and `shadowNear`, `stats.shadowedLights` and `shadowFaces`.
* Sun shadows reach 200 m and more: `ShadowSettings.cascades` goes up to 4, and with 3 or 4 the far ones take turns (`farFrames`), so six times the distance costs about a millisecond more in a city.
* `ShadowSettings.filter` (`ShadowFilter`): `quick` as before, `soft`, or `contact`, sharp where a shadow starts and softer further off.
* Soft shade where surfaces meet: `Renderer3D.contactShade` (`ContactShadeSettings`), off by default.
* Temporal anti-aliasing: `Renderer3D.temporal` (`TemporalSettings`), off by default. With `Render3DView.sceneScale` below 1 it draws the scene smaller and makes a full-size picture up. Set `Render3DView.cut` when the camera jumps, and call `Render3DScene.shiftOrigin` when you move a scene's origin.
* `Renderer3D.post` and `Render3DView.post` (`PostSettings3D`): exposure that adapts, white balance, lift, gamma and gain, contrast, saturation, a lookup table, depth of field, motion blur, vignette and grain. All neutral by default. `PostSettings3D.blend` mixes two.
* The world outdoors, all off by default and on Vulkan, OpenGL ES and WebGL 2 alike:
  * `Environment.atmosphere` (`AtmosphereSettings`): the sky as air makes it of a sun's and a moon's light, with stars. `Renderer3D.prepareWorld` works its tables out ahead; `AtmosphereTables` gives the sunlight at the ground and an environment map.
  * `Environment.clouds` (`CloudSettings3D`): clouds, rounded and shaded underneath, darker where they are thicker; high wisps; and their shadows on the land.
  * `Environment.fogThinning`, `fogBase` and `fogSun`: fog that lies low, and glows toward the sun.
  * `Environment.wind` (`WindSettings3D`), with `MeshInstance.sway` and `InstanceBatch.sway`: grass and trees lean, and so do their shadows.
  * `Environment.precipitation` (`PrecipitationSettings`): rain and snow, not under roofs. `wetness` and `puddles`: wet ground, dry under them.
  * `Environment.surfaceRain` (`SurfaceRainSettings`): rain on what it falls on, over whatever materials a scene has, with no change to them. Drops stand on what is smooth (a car's paint, glass, metal) and run down walls, windows and the sides of cars; rings show on puddles and wet ground; splashes jump up where rain hits. What moves takes its drops along. On wherever it is wet, out to `reach` metres from the camera (25; 0 turns it off, 10 suits a phone); `drops`, `runs`, `splashes` and `size` set how much and how big. `stats.splashes`.
  * `Render3DScene.waters` (`WaterSurface`, `WaterWave`): water with waves, reflections, foam, a view under it, and `heightAt` for what floats.
  * `Material3DData.glowsAtNight` and `Environment.night`: windows and lamps lit by night. A glTF material asks for it with the custom property `glowsAtNight`.
  * `InstanceBatch.thinFrom`: fewer of a batch's copies the further it is.
* Packed textures: `cookModel(compression:)` and `TextureCompression` (`auto`, `none`, `etc2`, `bc7`) keep a cooked model's textures as the GPU samples them, a quarter to an eighth of the memory. A device that can't sample them unpacks them as they load. `cookTexture` cooks one picture into a KTX 2 file (`Ktx2`), which `ModelUploader.uploadImage` takes as it takes a PNG; `repackModel` packs a model cooked already. The encoders (`BlockCompression`) are plain Dart.
* `TextureImportSettings`: a picture's largest side and how it is packed when it is cooked, kept beside it as `<picture>.import.json`.
* `LevelImage`: one level of a texture, `RgbaImage` (pixels) or `PackedImage` (blocks). `unpacked()` gives the pixels of either.
* `GpuCaps.compression` and `GpuDevice.createTexture` for ETC2, BC and ASTC blocks.
* `CookedModel.read(toUpload: true)`: a model made ready for the GPU in the isolate that reads it.
* `TextureStreaming.release` and `GpuModel.memoryBytes`: memory given back when a game is short of it, and how much a model holds.
* `Renderer3D.hdr`: whether the scene is drawn in high dynamic range, which the three above need. `stats.velocityDrawCalls`.
* `GpuTextureDesc.kept`: a texture passes draw over, and `GpuPass.setRegion`: the part of the targets a pass draws in.
* `GpuBufferView.part`: a piece of a view.
* The example takes `-P impellerBackend=opengles`, to try OpenGL ES on a device that has Vulkan.
* `testing.dart` loads on the web, without `submitAndWait`; the example's `integration_test/web_gpu_tests.dart` runs the package's GPU tests in a browser.

### Changed

* `Render3DView.viewmodelDepth` is 0.1, from 0.001: with the depth kept reversed, a thinner slice drew first-person hands in patches of what lies under them.
* **Breaking**: `ImageData.levels` and what `buildMips` gives are `LevelImage`s: call `unpacked()` for pixels.
* Cooked models are written in format 5. Those in format 4 are still read and need no cooking again.
* A mesh's vertices take half the memory on the GPU: 32 bytes each in place of 64, and 16 for the joints and weights in place of 32. Positions and texture coordinates are exact, normals within a fiftieth of a degree. `ModelData` holds them as before.
* Far surfaces close to each other no longer flicker: the scene's depth is a reversed 32-bit float where the device has one. A game's own passes over the scene must compare `greater` and clear depth to 0.
* A blended draw leaves its target's alpha as it was (`GpuBlend`): the HDR picture's alpha now holds the scene's depth.
* Tested on Flutter 3.50.4 as well as 3.47.9.
* A draw costs the CPU less: a list's per-instance data is written once and handed out a draw's share at a time, and the lists are sorted by small numbers.
* Web builds carry the shader bundle (700 KB before compression).
* On Android's OpenGL ES, `Renderer3D.create` tries the float formats it draws into. Without `rgba16f` the scene is drawn straight to 8 bits; without `r32f` there are no shadows, soft particles or projected decals.
* On Android's OpenGL ES, `Renderer3D.isBusy` is also true, and `render` completes with false, while Flutter can't draw.

### Fixed

* On Vulkan, a pass that asked to keep what its texture held (`GpuLoad.load`) got the first pass's start instead, so bloom's glow could lose its wider levels, or pick up garbage, on phones.
* On Vulkan and Metal, texture data is sent to the GPU together, not in a submission for every mip level. A level's models could send hundreds at once, and on a Pixel 8 some of those loads hung the GPU.
* `readPixels` (`testing.dart`), an impostor's smaller levels and the start-up check of sRGB decoding read a texture back as zeros on Android's OpenGL ES.
* Raindrops near the camera were long, bright white lines. Nearer than 6 m a drop is now drawn no bigger than one that far off, and fainter the nearer it is. Rain farther off, and snow, are as they were.
* Loading a big model with `ModelUploader.keepEdges` on (an editor, or a debug build of a game) could take minutes: `GpuPrimitive.edgesOf` is over a thousand times faster on models of 100,000 triangles, and gives the same edges in the same order.

## 0.2.0

Skeletons for just_game_engine's rigs, retargeting, bone masks and IK: a model's node tree as arrays, clips a model can take from elsewhere, and poses worked out from a node down. And morph targets — face shapes — loaded, played and drawn.

### Added

* `SkeletonTopology.of(model)`: a model's node tree as flat arrays — each node's parent, a parents-first order in which every subtree is one run (`orderIndex`, `subtreeSizes`, `subtreeOf`), depths, children, names (`indexOf`, `nameOf`), `pathBetween`, `isAncestor`, which nodes are joints and the top one (`rootJoint`), and the rest pose in model space (`restModelSpace`). Built once per model. `evaluate(pose, out)` and `evaluateSubtree(pose, out, node)` work out model-space matrices — of the whole tree, or of what is below one changed node.
* `ModelClipSet`: `GpuModel.clips` is one now. It reads a model's own clips by name as before, and holds clips added for it under keys of their own (`add`); a key it has no clip for is handed to its `resolver` once (`isPending`), and `invalidate` forgets added ones.
* `Skeleton.topology` and `Skeleton.evaluateSubtree`.
* `writeAnimationGlb(model, animations)`: a model's node tree and clips as a `.glb` with no meshes — a file of clips other models take from.
* **Morph targets** (face shapes, blend shapes):
  * The glTF loader reads each primitive's `targets` (POSITION and NORMAL offsets, sparse accessors included) into `PrimitiveData.targets` (`MorphTargetData`), and each mesh's `weights` and `extras.targetNames` (`MeshData.weights`, `targetNames`, `targetCount`, `targetName`). A mesh without normals (flat-shaded) keeps its targets' moves.
  * Animation channels on `weights` play: `Pose.weights` holds every mesh node's weights in a run (`ModelData.morphs`, a `MorphLayout`: `offsets`, `counts`, `defaults`, `names`); `Pose.setRest`, `setFrom` and `blend` carry them.
  * `PosedModel.update` draws each instance with targets in its weights' shape: `morphVertices` moves only the vertices a target moves, on the CPU, and a `MorphedPrimitive` writes them round three host buffers only when the weights change (all 0 draws the primitive itself); skinning stays on the GPU. `GpuModel.device`; `GpuPrimitive.withVertices`.
  * Cooked models are format 3 (`CookedModel.version`, `cookerVersion` 3): they keep targets, weights and names. Models cooked before are cooked again.
* `morphFaceGlb()` in `testing`: a face with four morph targets and a clip of their weights.
* Texture mip streaming: `Renderer3D.textureStreaming` (`TextureStreaming`, off until switched on): a model's maps bigger than `startSize` (128) are uploaded from that size down (`StreamedTexture.small`); while one is drawn covering more pixels than it holds (`texelsPerPixel`, measured to the near side of its instance's bounds), its bigger levels are read again through the model's loader (`ModelUploader.upload`'s `reload`) — `loadsAtOnce` at a time — and swapped into its materials (`GpuMaterial.streamed`); after `dropAfterFrames` frames not needed, or past `budgetBytes` (needed longest ago going first; a texture with no room is not read), it goes back to the small one. `removeModel` stops streaming a model's. `ModelUploader.textureOf` makes a texture of levels.
* `GpuModel.memoryBytes`: about what a model holds (its geometry on the GPU and the CPU, its levels' indices, its textures).
* HLOD: `Render3DScene.hlodClusters`, a list of `HlodCluster` — proxy instances standing for member instances (a cell of a level's still things merged and simplified) once the cluster looks smaller than its `screenSize` (its bounds' sphere's share of the view's height). Each frame: near, its members are drawn; far, its proxy alone; while it switches, both, screen-door dithered the two ways over `fadeSeconds` (with `lod.crossFade`; popping without). A cluster's `parent` (a region's) stands for it once that is far enough too: the region's proxy hides the cell's proxy and its members. Hidden members cast no shadow, a shown proxy does. `HlodCluster.enabled` switches one off; `Render3DStats.hlodProxies` and `hlodHidden` count the proxies drawn and what they stand for; the LOD debug view colours proxies by their level.
* `AabbTree`: a 3-D spatial index — a bounding volume hierarchy of boxes, kept as things come, move (only when they leave the slightly larger box kept for them) and go, rebalanced along each change; queries by box, frustum (whole branches inside taken untested), sphere, ray (nearest box first) and nearest.
* The renderer culls through a spatial index of each scene it draws: its instances and batches each in an `AabbTree`, kept in step with the scene's lists by a walk each frame (each thing stamped, put in when new, moved when its bounds changed, swept out when gone — `MeshInstance.boundsRevision`), so a view and each shadow cascade visit what may be in them rather than everything. `MeshInstance.localBounds` is now a setter that marks the bounds stale.
* Occlusion culling: `Renderer3D.occlusion` (`OcclusionCuller`, on the CPU: just_occlusion's `NativeOcclusionCuller`) and `occlusionSettings` (`OcclusionSettings3D`: on, the smallest blocker on screen, budgets of blockers and triangles, `showHidden` to draw what it hides in red). Each frame the biggest blockers in view (`MeshInstance.occluder`, an `OccluderMesh` — a box, or a primitive's own triangles at a level, `OccluderMesh.ofPrimitive` — placed by `occluderWorld`, `occluderCullBack`; `occludesWhileHidden` for a shape a batch draws) are drawn nearest first, then what the frustum holds is tested: a model once by its group's bounds, instances, decals, batches whole in one test, and a batch drawn a copy at a time copy by copy (split for it only when a quarter or more of its copies are hidden). `occludable` keeps a thing from being hidden. Shadows are untouched. `Render3DStats.occluders`, `occluderTriangles`, `occluded`, `occlusionMicros`, `occluderMicros`, `occludedNotSplit`.
* Levels of detail in instance batches: `InstanceBatch.lod` (`BatchLod`) draws each copy at the level its own size on screen picks (its primitive's `lods`; a model's parts share its sphere, `centre` and `radius`, so they switch together), a draw a level; a copy near a line drawn at both, screen-door dithered by how far across it is (stateless: no pop, no flicker), and faded out before the batch's `maxDistance` and its cull size instead of popping; its shadow `shadowLevelOffset` coarser. A batch all of whose copies are at one level is drawn whole from its own buffer; one that is not is split a copy at a time into the frame's memory (culled a copy at a time too). `InstanceBatch.localBounds` (a copy's bounds when not its primitive's). `Render3DStats.lodBatchesSplit`, `impostors`.
* Impostors: `Renderer3D.impostorOf(key, parts)` takes a model's pictures — an octahedral grid of directions over the hemisphere above it (`ImpostorSettings`: 8 × 8 pictures of 128 pixels, `phone` 64; `Renderer3D.impostorSettings`) — on the GPU at the start of the next frame, each mip level drawn as itself (nothing read back): colour (premultiplied by coverage) and the model's own-space normals and roughness. `GpuImpostor`, `ImpostorSlot`. A `BatchLod` with an `impostor` draws copies smaller than `impostorScreenSize` as one card each (a batch of its own, `impostorBatch`): the three pictures nearest the way it is seen, each found by following the view ray to its plane, blended, cut out at half coverage, and lit as lit meshes are (sun and shadows, lights, sky, fog); cross-fading from the coarsest mesh, and casting that mesh's shadow. Where a texture's smaller mip levels can't be drawn into (OpenGL ES: Windows, Android), the pictures are drawn full size and their smaller levels made from them read back, a moment later. Shaders `ImpostorVertex`/`ImpostorFragment`, `ImpostorBakeVertex`/`ImpostorBakeFragment`.
* `LodGroup` fades a model out at its cull size or draw distance (and back in) over its cross-fade's time, screen-door dithered, rather than popping: `presence`, `fadingAway`, `drawnFade`; a margin before it comes back (as for levels).
* Levels of detail. `PrimitiveData.lods` (`PrimitiveLod`: a primitive's triangles at each level, indexing its own vertices, empty where the part is dropped) and `ModelData.lods` (`ModelLodInfo`: below what screen size each level is drawn, the cull size, the transition, what each level made); kept by the cooked format (now 4: older cooked models are cooked again). `ModelImportSettings.lods` (`ModelLodSettings`, `LodLevelSettings`; presets `character` and `prop`; import settings format 2) names the levels cooking builds, with the `ModelLodBuilder` given to `cookModel` (`lodBuilder`, also in `cookStamp`) or installed for tools (`ModelLodBuilder.installed`). `GpuPrimitive.lods` and `atLevel`: each level an index buffer of its own over the primitive's vertex (and skin) buffer.
* `LodGroup`: a model's instances (`Render3DScene.addModel`'s `lod`, `MeshInstance.lod`) switch level together, picked once a frame by how big the model looks (its bounding sphere's share of the view's height), with a margin before going back to a finer level; culled below a size or beyond a distance; a cross-fade (both levels drawn a moment, screen-door dithered in the lit shaders through the instance's spare `normal_0.w`) or a pop; its shadow drawn a level coarser (`shadowLevelOffset`), none beyond `shadowDistance` or below `LodSettings3D.shadowScreenSize`. `Renderer3D.lod` (`LodSettings3D`: bias, coarsest level, a level forced, the margin, cross-fades, cull and shadow sizes, the debug view drawn with `Renderer3D.lodDebugMaterials`). `Render3DStats.lodLevels`, `lodCulled`, `lodFading`, `lodPartsDropped`, `lodShadowsDropped`.
* Decals: `Render3DScene.decals`, meshes drawn after the opaque meshes and batches, in their order, blended without writing depth, before the sky and anything transparent, never in the shadow pass (`Render3DStats.decals`). `DecalAtlasData`: the built-in decals (`DecalSprite`, by name `DecalSprites`) made in code as three 512² images with their mips — colour, tangent-space normals and metal-rough (`Renderer3D.decalAtlas`, `decalTextures`, `warmDecals`). `GpuPrimitive.data`: a primitive keeps its vertices and indices on the CPU for decals to be cut from (a model's are its `ModelData`'s own), unless `ModelUploader.keepGeometry` is off. A decal mesh with a `skin` and its body's `SkinPalette` is skinned as the body is (its palette shared, packed once).
* Projected decals: `Render3DScene.projectedDecals` (`ProjectedDecal3D`: a box, a rectangle of the built-in decals' colour atlas, a tint and opacity, an angle fade and a depth fade), drawn after the cut decals in one instanced call — each box's far side, the point the scene drew there rebuilt from the scene's depth (drawn for them at full size, only behind them, sharing the soft particles' pass) and the decal's colour multiplied in where it lies in the box and faces it (`GpuBlend.multiply`). `Renderer3D.projectedDecals` (on), `Render3DStats.projectedDecals`.
* Particles: `Render3DScene.particles`, a list of `ParticleDraw3D` — quads built in the vertex shader from 20 floats each (`kParticleFloats`: centre, size, an axis, premultiplied colour, a texture rectangle, a turn and a facing: at the camera, stretched along the axis, or flat), drawn after the transparent meshes in one instanced call per draw, blended premultiplied (light added and smoke laid over together), tested against the depth but not writing it, fogged, into the HDR target. `ParticleAtlasData`: the built-in sprites (`ParticleSprite`, by name `ParticleSprites`) made in code, one 512² texture with its mips (`Renderer3D.particleAtlas`, `warmParticles`). `Render3DStats.particles`. Shaders `ParticleVertex` and `ParticleFragment`.
* Particle trails: `Render3DScene.ribbons`, a list of `ParticleRibbonDraw3D` — strips built on the CPU, 9 floats a vertex (`kRibbonVertexFloats`: position, u across and v along, premultiplied colour), three a triangle — each one call before the particles (shader `RibbonVertex`, with `ParticleFragment`), blended and fogged as particles are. `Render3DStats.ribbonTriangles`.
* Mesh particles: `Render3DScene.particleMeshes`, batches drawn with `Render3DScene.batches` (culled, lit and shadowed as they are) but kept apart so whoever fills the scene's batches never clears them. `InstanceBatch.streamed`: instances written anew every frame are copied into the frame's own memory once each frame, never into a buffer of the batch's own; `InstanceBatch.reserve` and `setWritten` write them in place. `ParticleMesh`: built-in meshes made in code (`cube`, `chunk`, `shard`, `casing`, `ball`), each 1 across at its largest.
* Soft particles: a particle's softness (float 18 of `kParticleFloats`, `ParticleDraw3D.soft`) fades it out before what is behind it. Flutter GPU can't sample a depth texture and OpenGL ES has no multiple render targets, so for a frame holding a soft particle the renderer draws the frame's opaque draws and batches once more — through the shadow casters' pipelines, from the camera, at `Renderer3D.softParticleScale` (half) of the pixels — into an `r32f` target the particle shader reads. On by default (`Renderer3D.softParticles`) and only in such frames; `Render3DStats.depthDrawCalls` counts its draws.
* `MeshInstance.layer` (`MeshLayer.world`, `MeshLayer.viewmodel`): viewmodel instances — first-person hands — are drawn after the world's opaque and transparent draws, through `Render3DView.viewmodelProjection` (or the view's own), their depth squeezed into the nearest `Render3DView.viewmodelDepth` of the range so the world never covers them. Never culled by the world's frustum; they cast no shadows but are shadowed.
* `MeshInstance.shadowOnly`: drawn into the shadow maps alone.

### Changed

* `PosedModel.nodeNamed` looks the name up in a map instead of walking every node.
* The lit fragment shader's lighting (BRDF, sun and its shadow cascades, lights, ambient and environment, fog, tonemapping, the screen-door fade) is in `shaders/core/lighting.glsl`, included by it and by the impostors' (the bundle's include path is the package root). Nothing drawn changes.

### Fixed

* `AnimationClip` treated any sampler four values wide as a rotation — slerped and made unit — and held at most four values: a weights sampler of four (or more) targets came out wrong.
* **Colour maps washed out on Windows.** Impeller's OpenGL ES backend (the Windows app's, through ANGLE) samples a texture made in an sRGB format as plain bytes: every colour and emissive map, a layered material's layers, the built-in decals' colours and a particle's own texture were drawn too light and grey (sRGB 128 came out as 206 rather than 154). `Renderer3D.create` now draws such a texture and reads it back; where sampling did not decode it, it sets the new `GpuDevice.srgbDecode` false, sRGB textures are made in their plain format (`GpuFormat.plain`; their `desc` still says sRGB) and the shaders decode them (`shaders/core/srgb.glsl`: the `Material` block's `uv_rotation.yzw` flag the colour map, emissive map and layers, `Particles.options.z` a particle's texture, the new `ProjectedDecals.options.x` the decals' atlas). Where the GPU decodes as it samples (Vulkan, Metal) nothing changes. Impostors baked from textured models take the right colours too.

## 0.1.0

The first release that isn't a dev release: from here its API follows semantic versioning (in 0.x, a breaking change moves the minor version). It is made for Flutter 3.47 — Flutter GPU is a preview, so each release targets one Flutter minor series (see the README's "Flutter versions"). Verified on Windows, Android (Vulkan) and the web; Linux, iOS and macOS are untested.

The package laid out by feature with one barrel per folder, its 3-D names tagged, `Renderer3D` split into parts, and a round of fixes: textures keep straight alpha, cooked models know when they are stale, alpha-masked casters cut their shadows out, mirrored models draw the right way out. Requires just_dart ^0.3.0.

### Breaking

* Renamed, so 3-D names say so beside just_game_engine's 2-D ones (and `Render3DView` no longer clashes with Flutter's `RenderView`):

  | Old | New |
  |---|---|
  | `RenderScene` | `Render3DScene` |
  | `RenderView` | `Render3DView` |
  | `RenderStats` | `Render3DStats` |
  | `RenderViewMode` | `Render3DViewMode` |
  | `LightType` | `Light3DKind` (the one enum for a 3-D light's kind; just_game_engine's `Light3DComponent` uses it too) |
  | `LightData` | `Light3DData` |
  | `LightData.type`, `PunctualLight.type` | `Light3DData.kind`, `Punctual3DLight.kind` |
  | `DirectionalLight` | `Directional3DLight` |
  | `PunctualLight` | `Punctual3DLight` |
  | `MaterialData` | `Material3DData` |
  | `MaterialOverride` | `Material3DOverride` |
  | `ShapeMesh` | `Shape3DMesh` |
  | `ShapeUv` | `Shape3DUv` |
  | `fitSunShadow(view, …)` | `ShadowFitter().fit(view, …)` (its scratch is the fitter's own) |

  Saved data is unchanged: `.import.json` and the cooked header store values and keys, not type names, and a cooked light keeps its `'type'` key.
* Requires just_dart ^0.3.0, and re-exports its new names: `Ray3` → `Ray3D`, `JustMatrix4` → `Matrix4Transforms` (the extension's methods are unchanged).
* Renderer bookkeeping left the objects drawn, for the renderer to keep (two renderers on two devices no longer share it): `InstanceBatch.buffer`, `InstanceBatch.uploaded`, `GpuMaterial.uniforms`, `SkinPalette.texel` and `SkinPalette.frame` are gone.
* Internal now (`@internal`, exported by no library): `RendererPipelines` (now `Renderer3DPipelines`), `litLayout`, `litSkinnedLayout`, `halve` (now `halveImage`), and `FlutterGpuDevice` (`createGpuDevice` makes it). `FrameArenas`, `loadShaderBundle`, the glTF reader (`AccessorReader`, `parseGlb`, `gltfToModel`, `decodeDataUri`, `externalUris`, …) were reachable only through `src/` imports and are marked internal.
* `GpuCommands` has `abandon()`: a `GpuDevice` of your own implements it.
* Cooked models are format 2, and only format 2 is read. `CookedModel.isCooked` is false for a format-1 file (whose textures were stored premultiplied), so a loader falls back to the model file; `CookedModel.read` refuses it; `stampOf` gives null. Every model is cooked again: `cookStamp` now covers `cookerVersion` and the files a model refers to (`files:`).
* `EnvironmentMapData.build` (and `fromGradient`, `fromEquirect`) makes levels down to 2×2, not 1×1: one level fewer, as many as Flutter GPU takes. `NullGpuDevice.maxMipLevels` answers as Flutter GPU does (no 1×1 level).
* The shader bundle no longer holds `UnlitVertex`, `UnlitFragment` and `InstancedVertex`, which only the package's tests used.
* Files moved (for `src/` imports, which nothing outside should make): `gpu/device.dart` → `gpu/gpu_device.dart`, `gpu/caps.dart` → `gpu/gpu_caps.dart`, `gpu/formats.dart` → `gpu/gpu_formats.dart`, `gpu/create_device.dart` → the barrel `gpu/gpu.dart`, `gpu/backend_null/null_device.dart` → `gpu/backends/null_gpu_device.dart`, `gpu/backend_flutter_gpu/` → `gpu/backends/`; `assets/environment_map.dart` → `environment_map_data.dart` and `radiance_hdr.dart`, `assets/model_import.dart` → `model_import_settings.dart`, `assets/shape_mesh.dart` → `shape_3d_mesh.dart` and `mesh_builder.dart`, `Pose` → `assets/pose.dart`; `renderer/renderer3d.dart` → `renderer_3d.dart` (and its parts), `renderer/render_scene.dart` → `render_3d_scene.dart`, `render_3d_view.dart` and `lighting_3d.dart`, `renderer/environment_map.dart` → `gpu_environment_map.dart`, `renderer/shadows.dart` → `sun_shadows.dart`, `ModelUploader` → `renderer/model_uploader.dart`, `OverlayDraw` → `overlay_draw.dart`, `widgets/scene_3d_view.dart` → `renderer/scene_3d_view.dart`. Tools import `package:just_graphics_engine/fixtures.dart` instead of `src/testing/`.

### Added

* `fixtures.dart`: `GlbWriter`, `skinnedBarGlb`, `jointChainGlb` and `mannequinGlb` in pure Dart, for tools run with `dart run` (`testing.dart` exports them too).
* `modelClipNamesOf(bytes)`: the names of a model's clips, as `loadModelData` names them (an animation's own name, or `animation <index>`; none for an animation that moves no node), read from the JSON alone on the calling isolate; a `.glb` may be cut after its JSON chunk. The loader and it share one rule, so a tool (the sprite editor's animator) lists the clips a game has.
* `modelFilesOf(bytes)`: the files a model refers to, as its fetch is asked for them. `cookStamp(…, files:)` and `cookerVersion`. `CookedModel.versionOf`.
* `Renderer3D.framesInFlight`, `maxFramesInFlight` (2) and `isBusy`: skip a frame while the GPU is behind. `Scene3DView` does.
* `Renderer3D.render(…, frame:)` and `RenderTargetPool.endFrame(frame:)`: views drawn in one displayed frame share its number, so targets age by displayed frames.
* `InstanceBatch.mirrored` and `InstanceBatch.isMirrored`. `OverlayDraw(skin:)`: a skinned primitive's highlight follows its pose.
* `ModelUploader.decodeTextures`: off where nothing is drawn (a null device standing in for a GPU), no image is decoded.
* `NullGpuDevice(record: false)`: no log, for a whole headless session.
* `GpuEnvironmentMap.maxLod`; `EnvironmentMapData.build(levels:)`; `buildMips(maxSize:)`.
* `Material3DData.copyWith`; `ModelData.withoutImages`.
* Shaders: alpha-masked shadow casters (`ShadowMaskedVertex`, `ShadowSkinnedMaskedVertex`, `ShadowSkinnedUniformMaskedVertex`, `ShadowMaskedFragment`) and posed lines (`WireSkinnedVertex`, `WireSkinnedUniformVertex`), with their entries in `rendererNullShaders`.
* Dartdoc on every value of `GpuCompare`, `GpuCull`, `GpuTopology`, `GpuIndexType`, `GpuFilter`, `GpuAddress`, `GpuVertexFormat` and `Light3DKind`; the `public_member_api_docs` lint keeps every public member documented.
* `test/library_layout_test.dart`, adapted from just_game_engine's: every file exported or internal, one barrel per folder, only the gpu barrel exporting conditionally, no import loops, layers in order.

### Changed

* `lib/src/` is laid out by feature (`gpu/`, `assets/`, `renderer/`, `testing/`), each folder with one barrel the public libraries export; `Scene3DView` lives in `renderer/` (still exported by `just_graphics_engine.dart`, and now by `renderer.dart` too). Layers: `assets`, `gpu`, `testing`, then `renderer`.
* `Renderer3D` is split: the class and the frame in `renderer_3d.dart`, its passes in parts (`draw_lists.dart`, `shadow_pass.dart`, `joint_palettes.dart`, `frame_uniforms.dart`, `post_process_3d.dart`, `editor_lines.dart`), its pipelines in the internal `renderer_3d_pipelines.dart`.
* `loadModelData` fetches each file a model refers to once, all at once, and reads a `.gltf`'s JSON (and its `data:` URIs) in the background isolate.
* `GpuModel.data` keeps no image's pixels once they are on the GPU; images are copied out of a GLB's buffer, and a cooked model's geometry and animations out of the file, so the file can be let go of.
* The renderer reuses one `UniformWriter` per uniform block, ranks lights without allocating, and fits shadows with a `ShadowFitter`'s own scratch; `Skeleton` and `AnimationClip` keep their scratch per object, not per process.
* Cooking shrinks an oversized texture in the mip isolate, and averages sRGB levels through a table rather than a `pow` per channel; an environment map's half floats are converted with no allocation per value.
* One shader-library cache, the device's (the loader keeps none); a failed load is tried again.
* `Scene3DView` paints behind a `RepaintBoundary`.

### Fixed

* Textures were decoded premultiplied and blended as straight alpha: every texel that wasn't opaque drew darker than authored (glass, foliage fringes). `decodeImage` now keeps straight alpha.
* A cooked model stayed "fresh" when a texture or buffer beside a `.gltf` changed, or when the cooker did; the stamp was also not the same on the web.
* Image-based light read levels spaced for one more level than Flutter GPU uploads: reflections were sharper than their roughness.
* A mirrored instance (a negative scale) drew inside out: the front face now follows the transform's determinant, for instances and batches.
* Alpha-masked casters and batches cast solid shadows: they are cut out in the shadow map now.
* An equirectangular `.hdr` took one pixel per cube texel: a small sun usually vanished from reflections and ambient. The panorama is averaged first.
* Transparent draws closer than 4 m apart (or past 1 km) drew in material order, not back to front.
* A second UV set and joint influences past the fourth were dropped silently: the loader says so in `ModelData.warnings`.
* A frame that threw while recording kept its arena and left its surface frame acquired (the next resize threw): it gives them back now.
* Copies of a material (import settings, cooking) lost its UV mode and layers.
* Malformed input threw `RangeError` (an accessor past its buffer view, a cut-short cooked file, an HDR run past its line or of length 0, which looped forever) or failed every frame (an animation sampler shorter than its keys): each is a `FormatException` at load now. A sampler with no keys no longer writes another channel's value. `decodeDataUri` reads percent-escaped bytes that aren't UTF-8.
* A wireframe or overlay of a skinned mesh showed its bind pose at the model root.
* Render targets of four or more views of different sizes were made again every frame.
* Where 3-D is off (the web), every model texture was still decoded and mipped, and the null device's log grew for the session.

## 0.1.0-dev.2

* Instance batches: `InstanceBatch` in `RenderScene.batches`, each in a persistent instance buffer, culled whole and beyond its reach, casting shadows; `RenderStats.batches`.
* Overlays and wireframes: `OverlayDraw` in `RenderScene.overlays`, drawn last with line topology; `GpuPrimitive.edges` (`ModelUploader.keepEdges`).
* View modes (`RenderViewMode`: lit, unlit, wireframe), a clip plane, and the editor's unlit view in the lit shader.
* Layered materials (`MaterialData.layered`: four colour layers weighed by vertex colour) and texture coordinates in metres or from the world (`MaterialData.uvMode`); `ModelUploader.material(maps:)` takes every map.
* Frames drawn before the GPU runs them keep their own data. `GpuDevice.frameData` came from Flutter GPU's `HostBuffer`, which hands a frame's memory out again four frames later whether or not the GPU has read it: an app drawing five or more views a frame (an editor's split view and its game preview) drew views with another's camera, sky and lights, flickering. Each frame now writes into memory of its own, reused once the GPU has finished with it, and so does each frame's joint texture.

## 0.1.0-dev.1

First release, a dev release: a 3D renderer for Flutter on Flutter GPU, standing alone (no game engine) and drawing the 3D of just_game_engine. Requires Flutter 3.47.1 or newer.

* `gpu.dart`: `GpuDevice` over Flutter GPU (`createGpuDevice`, null with a reason where it can't run: the web, Impeller off, Android's OpenGL ES fallback), a `NullGpuDevice` that records commands, `PipelineSet`, `RenderTargetPool`, `SortKey`, `UniformWriter` and `ClipFixup`. The backend skips calls that repeat what a pass already holds, since draw calls cost tens of microseconds on Android.
* `assets.dart`: glTF 2.0 loading (`loadModelData`): `.glb` and `.gltf`, node hierarchies, every material map, sparse accessors, `KHR_texture_transform`, `KHR_materials_unlit`, `KHR_materials_emissive_strength`, `KHR_mesh_quantization` and `KHR_lights_punctual`. Files that require Draco, meshopt or KTX2 are refused by name. Images decode once and get sRGB-correct CPU mips.
* Meshes made in code: `MeshBuilder` (triangles, quads, faces, boxes, lathes, discs) builds a `ShapeMesh`; `ShapeMesh.toPrimitive` and `ModelUploader.uploadPrimitive` put it on the GPU, `ModelUploader.material` gives it a material made in code.
* `renderer.dart`: `Renderer3D` with frustum culling, sorted and instanced draws, metallic-roughness PBR lit by a sun, 8 point/spot lights and a hemisphere ambient, a gradient sky, and HDR with 4x MSAA and ACES tonemapping. `Renderer3D.tryCreate` makes one on this platform's GPU, or gives null and says why. `RenderStats` counts draws, shadow draws, casters, skinned instances and joints.
* `Scene3DView`: a widget that draws a `RenderScene` from a `RenderView` every frame (or when rebuilt), sizes the image from its layout, sets a perspective projection for its aspect ratio, and shows the reason when there is no GPU or drawing fails.
* Sun shadows: two cascades of `r32f` shadow maps fitted to the view with texel snapping, 3×3 PCF and normal-offset bias (`Renderer3D.shadows`, `ShadowSettings.cascades`, `cascadeSplit`, `fitSunShadow`).
* Image-based light: `EnvironmentMapData` (a gradient sky or an equirectangular Radiance `.hdr`, `decodeRadianceHdr`; GGX-prefiltered cube levels and SH9 diffuse light, built on another isolate) and `GpuEnvironmentMap`. Lit surfaces take ambient light and reflections from `Environment.map`; `Environment.skybox` draws it as the sky.
* Fog, over the sky's horizon too; bloom (`Renderer3D.bloom`, `BloomSettings`) through a chain of half-size targets; FXAA (`Renderer3D.fxaa`) for when MSAA is too dear; `DynamicResolution`, which lowers a render scale while frames run long.
* Skinned animation: skins and animations from glTF; `AnimationClip` (step, linear and cubic-spline keys), `Pose` (and blending), `Skeleton`, `PosedModel`; joint palettes in one float texture (instanced skinned draws) or, as a fallback, uniform blocks.
* Model import: `ModelImportSettings` (saved beside a model as `<model>.import.json`: scale, largest texture, mipmaps, material changes) and `cookModel`, which writes a cooked copy (`<model>.jmodel`, `CookedModel`) with every texture decoded, shrunk and mipped: no glTF parsing, no image decoding where it is loaded. ETC2/ASTC compression is accepted in the settings but not made yet (cooked uncompressed, with a warning).
* For editors and tools: `GpuModel.withMaterialValues` (previews change materials without uploading), `ImageData.levels`, `ModelUploader.uploadImage`.
* `testing.dart`: GPU test helpers (`gpuUnavailableReason`, `submitAndWait`, `readPixels`, `compareImages`), `GlbWriter` for generated fixtures, and `skinnedBarGlb`, `jointChainGlb` and `mannequinGlb` (a walking character made in code).
* Shaders compile into one bundle with the app's Flutter SDK (`hook/build.dart`, GLSL ES 3.00 on OpenGL ES). Web builds, JavaScript or WebAssembly, compile and leave the bundle out.
* `example/`: models, walking characters, lights and a sky drawn by a `Scene3DView` from an orbiting camera, with no game engine, and the Flutter GPU switch in every runner.
* GPU tests (tag `gpu`) run headless on Windows with `flutter test --enable-impeller --enable-flutter-gpu --tags gpu`.
