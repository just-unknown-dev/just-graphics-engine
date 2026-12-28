A 3D renderer for Flutter, built on `package:flutter_gpu`, Flutter's low-level GPU API powered by Impeller: glTF 2.0 models, physically based materials, lights and shadows, skinned animation and image-based light, drawn into any Flutter app. Made for Flutter 3.47 to 3.50 (3.47.1 or newer): see [Flutter versions](#flutter-versions).

It stands alone, and it is also the 3D of [just_game_engine](https://pub.dev/packages/just_game_engine) (from its 2.0.0).

## Features

- `gpu.dart`: a GPU layer over Flutter GPU (`GpuDevice`), with a null device for tests and headless runs.
- `assets.dart`: glTF 2.0 loading (`.glb` and `.gltf`) into `ModelData`, a model's clip names read from its JSON alone (`modelClipNamesOf`), and meshes made in code (`MeshBuilder`).
- `renderer.dart`: `Renderer3D`, a forward renderer with physically based materials, up to 256 lights in view, sun shadows in up to four cascades, shadows of point and spot lights, skinned meshes, a sky, a skybox or the air's own sky with clouds, water, wind, rain and snow, image-based light, fog, bloom, HDR, MSAA or FXAA and instancing; `DynamicResolution`, which picks a render scale from frame times for the caller to apply.
- Model import: settings beside a model (scale, texture size, material changes) and a cooked copy (`.jmodel`) a game loads with no glTF parsing or image decoding. Its stamp covers the model, every file it refers to, the settings and the cooker's version, so a tool can tell when to cook it again.
- Packed textures: a cooked model's textures, or a picture of its own as KTX 2, kept in the blocks a GPU samples (ETC2 or BC7), a quarter to an eighth of the memory. A device that can't sample them unpacks them as they load.
- Animation: glTF skins and clips (linear, step and cubic-spline keys), sampled into a `PosedModel`'s pose and blended.
- `Scene3DView` (in `renderer.dart`): a widget that draws a `Render3DScene` from a camera every frame, or says why it can't.
- `testing.dart`: GPU test helpers. `fixtures.dart`: `GlbWriter` and ready-made skinned models (`skinnedBarGlb`, `mannequinGlb`), in pure Dart so a tool can `dart run` them.

See `example/` for models, walking characters, lights, shadows and a sky, drawn by a `Scene3DView` from an orbiting camera.

## Platform support

On native platforms the package draws with `flutter_gpu`, which needs the Impeller renderer and an opt-in switch on each of them. On the web it draws with WebGL 2, and there is nothing to switch on.

| Platform | Status |
|---|---|
| Windows | Supported (Impeller on OpenGL ES over ANGLE). Release builds and `flutter test` both render. |
| Linux | Expected to work the same way as Windows (Impeller on OpenGL ES); **untested**. |
| Android | Supported on **Vulkan**, and on **OpenGL ES 3** on the devices Impeller doesn't run Vulkan on (`renderer.device.caps.api` says which). OpenGL ES is verified on an emulator only, **not yet on a phone**. Not supported: devices with only OpenGL ES 2, and MediaTek MT6762 and MT6765 devices on Android 10 or older. |
| iOS | Expected to work (Impeller on Metal); **untested** (no Apple hardware). |
| macOS | Expected to work (Impeller on Metal); **untested** (no Apple hardware). |
| Web | Supported on **WebGL 2**, in JavaScript and WebAssembly builds, with the same shaders and the same picture. Verified in Chrome on Windows; **untested** in Firefox and Safari and on phones. A browser without WebGL 2 or `OffscreenCanvas` shows a short note where the 3D image would be. |

On unsupported platforms `Renderer3D.tryCreate` (and `createGpuDevice` beneath it) returns null and reports why, so the rest of the app runs as usual.

## Flutter versions

Flutter GPU is still a preview: its API can change from one Flutter minor release to the next. So each release of this package is made for the Flutter versions it is tested on — **0.3.x for Flutter 3.47 to 3.50** (3.47.1 or newer; tested on 3.47.9 and 3.50.4). The package's own API changes only as semantic versioning says; a Flutter that changes Flutter GPU gets a release of this package made for it.

A package can't stop pub from using it with a newer Flutter (pub ignores a dependency's Flutter upper bound), so pin Flutter in your app's own pubspec, where pub does enforce it (Dart 3.9 or newer):

```yaml
environment:
  sdk: ^3.12.2
  flutter: ">=3.47.1 <3.51.0"
```

Games made with [`just`](https://pub.dev/packages/just_core_cli) and just_game_engine get this, and the exact Flutter installed for them, without asking.

## Getting started

```sh
flutter pub add just_graphics_engine
```

Its build hook compiles the package's shaders with your Flutter SDK when the app builds. Then enable Flutter GPU on the platforms you target.

### Windows

In `windows/runner/main.cpp`, after the `DartProject` is created:

```cpp
project.set_enable_flutter_gpu(true);
```

`flutter run --enable-flutter-gpu` also works, but only in debug builds; release builds ignore command-line engine switches.

### Linux

In `linux/runner/my_application.cc`, on the `FlDartProject`:

```c
fl_dart_project_set_enable_flutter_gpu(project, TRUE);
```

### Android

Turn Impeller and Flutter GPU on, and prefer Vulkan. Add to your app's `android/app/src/main/AndroidManifest.xml`, inside `<application>`:

```xml
<meta-data
    android:name="io.flutter.embedding.android.EnableImpeller"
    android:value="true" />
<meta-data
    android:name="io.flutter.embedding.android.EnableFlutterGPU"
    android:value="true" />
<meta-data
    android:name="io.flutter.embedding.android.ImpellerBackend"
    android:value="vulkan" />
```

Devices (and emulators) without Vulkan fall back to OpenGL ES, and draw the same picture with it. There, `Renderer3D.tryCreate` waits until Flutter can draw, and `render` draws nothing while the app is in the background (`isBusy` is true then); `Scene3DView` takes care of both. Shadows, soft particles and projected decals are left out on a device that can't draw into float textures, and the scene is then lit in 8 bits.

To try OpenGL ES on a device that has Vulkan, set the backend to `opengles` in a debug or profile build. A release build ignores that entry and picks for itself.

### iOS / macOS

Set `FLTEnableFlutterGPU` to `true` in `Info.plist` (and `FLTEnableImpeller` on macOS).

## Testing

GPU tests are tagged `gpu` and skip themselves when Flutter GPU is not enabled, so `flutter test` stays green. To run them (Windows works headless):

```sh
flutter test --enable-impeller --enable-flutter-gpu --tags gpu
```

Wait for submitted work before reading pixels back: reading an image straight after a flutter_gpu `CommandBuffer.submit()` can return empty pixels on the OpenGL ES backend. `submitAndWait` in `testing.dart` waits for a raw command buffer; `GpuCommands.submit()` already completes only once the GPU is done. On Android's OpenGL ES that is not enough: `Image.toByteData()` on a texture's own image gives zeros there, so read it with `readPixels` (`testing.dart`), which goes through a picture.

## Usage

### Draw a scene

```dart
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. The renderer on this platform's GPU, or null (with a reason) where
  //    Flutter GPU can't draw. It loads the shaders and makes its pipelines.
  String? reason;
  final renderer = await Renderer3D.tryCreate(onUnsupported: (r) => reason = r);

  // 2. A scene, in the renderer's axes (+Y down, metres), with a model:
  //    glTF 2.0 (.glb, or .gltf with its files fetched by `fetch`).
  final scene = Render3DScene();
  if (renderer != null) {
    final asset = await rootBundle.load('assets/models/crate.glb');
    final bytes = asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes);
    final crate = await renderer.uploader.upload(await loadModelData(bytes, name: 'crate.glb'));
    scene.addModel(crate, Matrix4.identity());
    scene.lights.add(Punctual3DLight(kind: Light3DKind.point, position: Vector3(0, -2, -1)));
  }

  // 3. A camera, and a widget that draws the scene from it every frame.
  final camera = Render3DView()..lookAt(Vector3(0, -2, -6), Vector3.zero());
  runApp(MaterialApp(
    home: Scene3DView(
      renderer: renderer,
      scene: scene,
      camera: camera,
      fieldOfView: math.pi / 3,
      unsupportedReason: reason,
      // Before each frame: move the camera, animate the scene.
      onFrame: (elapsed, size) {},
    ),
  ));
}
```

`Scene3DView` fills the space it is given, sizes the camera's image from it (`renderScale: 0.75` renders fewer pixels) and, with `fieldOfView`, sets a perspective projection for its aspect ratio. While the GPU is behind (`renderer.isBusy`: `maxFramesInFlight` frames not yet drawn) it skips a frame and shows the last image again. Without a renderer it shows the reason; if drawing fails it stops and says why. `animate: false` draws only when the widget is rebuilt.

`Renderer3D.render` culls, batches identical meshes into instanced draws, lights with a sun, up to 256 point and spot lights in view and a hemisphere ambient, draws a gradient sky, and tonemaps HDR into the surface (4x MSAA where the device supports it). `renderer.stats` tells what the last frame did. To draw into a canvas yourself instead, render into a `GpuSurface` (`renderer.device.createSurface`) and paint its `image`: each read hands out a new `ui.Image`, so dispose it once drawn. Drawing several views a frame (an editor's panes), pass each `render` the frame's number (`frame:`), so the intermediate targets are kept by displayed frames, not by views.

The camera is a `Render3DView`; nothing here is called `RenderView`, so `package:flutter/rendering.dart` can be imported beside this package.

### Animated characters

A `PosedModel` is one placed copy of a model in a pose of its own. Sample a clip into its pose, update it, and place it each frame:

```dart
final posed = PosedModel(mannequin);
scene.addModel(mannequin, placement, posed: posed);
final walk = mannequin.clips['walk']!;

// Each frame:
walk.sample(seconds % walk.duration, posed.pose);
posed.update();
posed.place(placement.clone()..multiply(gltfToEngine));
```

Skinned meshes sharing a model draw as one instanced draw, their palettes in a float texture.

### Meshes made in code

`MeshBuilder` builds a `Shape3DMesh` a triangle, quad, box or lathe at a time; upload it and draw it with a material made in code:

```dart
final mesh = (MeshBuilder()..box(-0.5, -0.5, -0.5, 0.5, 0.5, 0.5)).build();
scene.instances.add(MeshInstance(
  renderer.uploader.uploadPrimitive(mesh.toPrimitive()),
  renderer.uploader.material(const Material3DData(baseColor: (1.0, 0.2, 0.2, 1.0), roughness: 0.6)),
  Matrix4.identity(),
));
```

### In a just_game_engine game

just_game_engine (2.0.0 and later) draws its 3D scenes with this package: give the engine `EngineConfig(services: [Graphics3D()])` (`package:just_game_engine/just_game_engine_3d.dart`) and its Model, Light, Environment and shape components are saved, loaded and drawn from the engine's camera. See just_game_engine's README.

## What works today, and what doesn't yet

- **Models:** static glTF 2.0 — meshes, node hierarchies, metallic-roughness materials with every map, alpha mask and blend, double-sided, vertex colours, `KHR_texture_transform`, `KHR_materials_unlit`, `KHR_materials_emissive_strength`, `KHR_mesh_quantization`, `KHR_lights_punctual`, sparse accessors. Textures keep straight alpha, as glTF authors them. Mirrored placements (a negative scale) draw the right way out.
- **Animation:** skins and glTF clips; poses blend for crossfades. Joint palettes go in one float texture (any joint count, and characters sharing a mesh are one draw); on devices without float textures they go in uniform blocks, up to 64 joints and one draw per character. Morph targets are not played yet.
- **Lights:** a sun, and up to 256 point and spot lights in view (`renderer.lights`; `renderer.lights.phone()` for 64). Give each a `range`: a light costs what it reaches of the picture, and only the eight brightest without one are used.
- **Shadows:** the sun casts two cascades of 2048² shadow maps over the first 40 m in front of the camera (`renderer.shadows`); four reach 200 m and more (`cascades`, `distance`). A point or spot light with `castShadows` casts them too, up to 8 point lights or 16 spot lights at once (`renderer.lightShadows`), its maps drawn again only when something in its reach moves. `ShadowFilter` picks quick, soft or contact-hardening edges. Alpha-masked casters (leaves, fences) are cut out in them as they are drawn.
- **Look:** image-based light from the gradient sky or an `.hdr` skybox (prefiltered reflections, spherical-harmonic ambient), fog, bloom, FXAA; `DynamicResolution` for the caller's render scale. Off until switched on: soft shade where surfaces meet (`renderer.contactShade`), temporal anti-aliasing that can also draw the scene smaller than the picture (`renderer.temporal`, `Render3DView.sceneScale`), and in `renderer.post` exposure that adapts, colour grading with a lookup table, depth of field, motion blur, vignette and grain. They are meant for a desktop's GPU.
- **Outdoors:** `scene.environment` holds the air (a sky worked out from where the sun is), clouds and their shadows, fog in height, wind for what has a `sway`, wet ground, puddles, rain or snow that stays out from under roofs, and drops that stand on, run down and splash on whatever the rain falls on; `scene.waters` holds seas, lakes and pools. All off until set. An impostor or a skinned mesh does not sway, clouds are a layer you cannot fly through, and water reflects the sky and the sun, not the things standing round it.
- **Not yet:** files that require Draco, meshopt or KTX2 textures (refused with a message saying so), morph targets, a second UV set and more than four joint influences per vertex (the last two load with a warning in `ModelData.warnings`).
- **Phones:** every draw call costs tens of microseconds on Android's Vulkan driver (about 40 us for a bare draw and 60 for a lit one on a Pixel 8), so keep a mobile scene to roughly 100 draws: instancing merges copies of one mesh and material, and `renderer.stats.drawCalls` counts them.
- **Web:** a browser may take the WebGL context away (a phone short of memory, a graphics driver restarted). Drawing stops there; it takes a new `Renderer3D`, and the models uploaded to it again, to go on.

## Credits

The shaders implement published techniques: the BRDF [Filament](https://google.github.io/filament/Filament.html) uses, Brian Karis' analytic fit of the environment BRDF, Krzysztof Narkowicz's [ACES filmic fit](https://knarkowicz.wordpress.com/2016/01/06/aces-filmic-tone-mapping-curve/), Christian Schüler's "Followup: Normal Mapping Without Precomputed Tangents", and Timothy Lottes' FXAA (NVIDIA).

## License

BSD 3-Clause; see [LICENSE](LICENSE).
