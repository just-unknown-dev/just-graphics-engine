# just_graphics_engine example

just_graphics_engine on its own, with no game engine: glTF models in a `Render3DScene` with a sun, a lamp and a sky, drawn by `Scene3DView`. A crate spins and two mannequins walk and idle. Drag to orbit the camera; scroll to zoom.

- `lib/main.dart` makes the renderer with `Renderer3D.tryCreate`, loads `assets/models/*.glb` with `loadModelData`, places them (`Render3DScene.addModel`, `PosedModel` for the animated ones) and shows the scene in a `Scene3DView` with an orbiting `Render3DView`.
- `assets/models/*.glb` are made by `dart run tool/make_models.dart`.
- Every runner turns Flutter GPU on: `windows/runner/main.cpp`, `linux/runner/my_application.cc`, `android/app/src/main/AndroidManifest.xml` (Impeller on Vulkan, or OpenGL ES where there is none), `ios/Runner/Info.plist` and `macos/Runner/Info.plist`.

```sh
flutter run -d windows
flutter test                                # the scene loads (no GPU needed)
flutter test integration_test -d windows    # draws it; saves build/demo.png
flutter run -d chrome
```

On the web it draws with WebGL 2, with nothing to turn on: `flutter run -d chrome`. In a browser without it, or on Android devices with neither Vulkan nor OpenGL ES 3, `Renderer3D.tryCreate` gives null and the view says why there is no 3D.

To try OpenGL ES on an Android device that has Vulkan, ask for it in a debug or profile build (a release build picks for itself):

```sh
flutter build apk --profile -P impellerBackend=opengles
```

For 3D in a just_game_engine game, see `EngineConfig(services: [Graphics3D()])` in just_game_engine.
